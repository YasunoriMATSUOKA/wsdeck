# shellcheck shell=bash
# wsdeck: 秘密情報のバックエンド (bin/ws から source される)
#
#   secrets.backend (wsdeck.yaml)
#     local … 従来方式: gh の保存トークン (gh auth login) + この端末の age 鍵ファイル + sops 暗号化した .env
#     op    … 1Password: GitHub トークン・SSH 鍵・R2 鍵・restic パスワード・age 鍵は 1Password にだけ置き、
#             ローカルのディスクには生の値を置かない。必要な瞬間に op.exe (ws-op) で取り出し、
#             プロセスの環境変数か RAM 上 (tmpfs) の短期キャッシュにだけ載せる
#
#   .env の扱い (case.yaml の repos.<alias>.env[]):
#     from:    op (1Password を参照するテンプレ) | sops (暗号文を案件側に保管)
#     deliver: run (ws run で環境変数として注入。ファイルを書かない) | fifo (名前付きパイプ) | file (平文ファイル)
#     exception: { reason, approved, expires }   … ローカルに生の値を置く / 1Password に置かない場合の例外申告
#   詳細と制約: docs/secrets.md

secrets_backend() { local b; b=$(pget '.secrets.backend'); echo "${b:-local}"; }
is_op()           { [ "$(secrets_backend)" = op ]; }

# ---------- 1Password の参照先 ----------
op_acct_personal() { pget '.secrets.op.account'; }
op_acct_case()     { local a=""; [ -f "$CASE_YAML" ] && a=$(cq '.secrets.op_account // empty'); [ -n "$a" ] && echo "$a" || op_acct_personal; }
case_op_vault()    { local v=""; [ -f "$CASE_YAML" ] && v=$(cq '.secrets.op_vault // empty'); echo "${v:-wsdeck-case-$(cat "$WS_ROOT/.case-name" 2>/dev/null || case_name)}"; }
ref_personal_token(){ local r; r=$(pget '.secrets.refs.github_personal'); echo "${r:-op://wsdeck/github-personal/token}"; }
ref_admin_token()  { pget '.secrets.refs.github_personal_admin'; }   # delete_repo 付き。案件終了時だけ使う (任意)
ref_case_token()   { local r=""; [ -f "$CASE_YAML" ] && r=$(cq '.github_account.token_ref // empty'); echo "${r:-op://$(case_op_vault)/github-case/token}"; }
ref_r2_id()        { local r; r=$(pget '.secrets.refs.r2_access_key_id');     echo "${r:-op://wsdeck/r2-backup/username}"; }
ref_r2_secret()    { local r; r=$(pget '.secrets.refs.r2_secret_access_key'); echo "${r:-op://wsdeck/r2-backup/credential}"; }
ref_restic()       { local r=""; [ -f "$CASE_YAML" ] && r=$(cq '.secrets.restic_password_ref // empty'); echo "${r:-op://$(case_op_vault)/restic/password}"; }
ref_age()          { local r=""; [ -f "$CASE_YAML" ] && r=$(cq '.secrets.age_key_ref // empty'); echo "${r:-op://$(case_op_vault)/age-key/password}"; }

op_ttl() { local t; t=$(pget '.secrets.op.cache_ttl'); echo "${t:-600}"; }
op_call() { # op_call <account|""> <op args...>   stdin は渡さない (/dev/null)
  # op は stdin が端末でないと「パイプで渡された JSON」を読みに行く (item create 等)。
  # エージェント・herdr・スクリプトから呼ばれて stdin が開いたままだと、承認前に固まる (実機で確認)
  op_call_stdin "$@" </dev/null; }
op_call_stdin() { # op_call_stdin <account|""> <op args...>   stdin をそのまま op に渡す (inject / JSON での item create)
  local a="$1"; shift
  WSDECK_OP_TIMEOUT="${WSDECK_OP_TIMEOUT:-$(pget '.secrets.op.timeout' || true)}" ws-op "$@" ${a:+--account "$a"}; }

# ---------- RAM 上の短期キャッシュ ----------
# 並行するエージェントや git fetch のたびに Windows Hello の承認が出るのを防ぐ。
# tmpfs ($XDG_RUNTIME_DIR = /run/user/<uid>) のときだけ使い、ディスクには書かない。WSL の停止で消える。
sec_cache_dir() {
  [ "$(op_ttl)" -gt 0 ] 2>/dev/null || return 1
  local b="${XDG_RUNTIME_DIR:-}"; [ -n "$b" ] && [ -d "$b" ] && [ -O "$b" ] || return 1
  [ "$(stat -f -c %T "$b" 2>/dev/null)" = tmpfs ] || [ -n "${WSDECK_CACHE_ALLOW_NONTMPFS:-}" ] || return 1
  local d="$b/wsdeck-secrets"; (umask 077; mkdir -p "$d"); chmod 700 "$d"; echo "$d"; }
sec_cache_key() { printf '%s' "$*" | sha256sum | cut -c1-40; }
sec_cached() { # sec_cached <key> <cmd...>   キャッシュに有効な値があれば返し、無ければ cmd の出力を保存して返す
  local k="$1"; shift; local d f v
  if d=$(sec_cache_dir); then f="$d/$k"
    if [ -f "$f" ] && [ $(( $(date +%s) - $(stat -c %Y "$f") )) -lt "$(op_ttl)" ]; then cat "$f"; return 0; fi; fi
  v=$("$@") || return 1
  [ -n "${f:-}" ] && (umask 077; printf '%s' "$v" > "$f.tmp" && mv "$f.tmp" "$f")
  printf '%s' "$v"; }
secret_read() { # secret_read <op://ref> [account]
  local ref="$1" a="${2-$(op_acct_personal)}"
  [[ "$ref" == op://* ]] || die "1Password の参照ではありません: $ref"
  sec_cached "$(sec_cache_key read "$a" "$ref")" op_call "$a" read --no-newline "$ref"; }
secret_inject() { # secret_inject <template-file> [account]   op:// 参照を値に置き換えた内容を stdout へ (ファイルは書かない)
  local tpl="$1" a="${2-$(op_acct_case)}"; [ -f "$tpl" ] || die "テンプレートがありません: $tpl"
  sec_cached "$(sec_cache_key inject "$a" "$(sha "$tpl")")" _op_inject "$a" "$tpl"; }
_op_inject() { op_call_stdin "$1" inject < "$2"; }   # op.exe は WSL のパスを読めないので stdin で渡す
secrets_lock() { local d; d="${XDG_RUNTIME_DIR:-/nonexistent}/wsdeck-secrets"; [ -d "$d" ] && find "$d" -type f -delete; info "1Password キャッシュを消去"; }

# ---------- GitHub トークン ----------
gh_token() { # gh_token <personal|case|admin>
  local role="$1" login
  if is_op; then case "$role" in
      personal) secret_read "$(ref_personal_token)" "$(op_acct_personal)";;
      admin)    local r; r=$(ref_admin_token); if [ -n "$r" ]; then secret_read "$r" "$(op_acct_personal)"; else gh_token personal; fi;;
      case)     secret_read "$(ref_case_token)" "$(op_acct_case)";;
      *) die "unknown role: $role";; esac
  else
    [ "$role" = admin ] && role=personal
    login=$(role_login "$role"); gh auth token --hostname "$(gh_host)" --user "$login" 2>/dev/null
  fi; }

# ---------- age 鍵 (sops 用) ----------
# op: 案件ごとに 1 本の age 鍵を 1Password に置き、SOPS_AGE_KEY (環境変数) で sops に渡す。
#     全端末が同じ鍵を使う (1Password が同期する) ので、端末参加時のマスター鍵の貼り付けが要らない。
age_env() {
  is_op || return 0; [ -n "${SOPS_AGE_KEY:-}" ] && return 0
  [ -f "$CASE_YAML" ] || [ -f "$WS_ROOT/.case-name" ] || return 0
  local k; k=$(secret_read "$(ref_age)" "$(op_acct_case)" 2>/dev/null) || return 0
  export SOPS_AGE_KEY="$k"; }
age_pub_from_env() { [ -n "${SOPS_AGE_KEY:-}" ] && age-keygen -y <<<"$SOPS_AGE_KEY" 2>/dev/null | head -1; }

# ---------- 案件の 1Password vault ----------
secrets_case_init() { # ws case init (backend=op) から: vault と restic / age の項目を作る。生の値は端末に残さない
  local v a; v=$(case_op_vault); a=$(op_acct_case)
  op_call "$a" vault get "$v" >/dev/null 2>&1 || op_call "$a" vault create "$v" --description "wsdeck case $(cat "$WS_ROOT/.case-name")" >/dev/null \
    || die "1Password に vault $v を作れません (権限が無い場合は case.yaml の secrets.op_vault に既存 vault を指定)"
  # 項目は JSON を stdin で渡して作る。--title / --generate-password 形式は、stdin が端末でないと
  # op が「invalid JSON in piped input」で失敗する (stdin が開いたままなら固まる) ため使わない (実機で確認)
  local t; t="case=$(cat "$WS_ROOT/.case-name")"
  if ! op_call "$a" item get restic --vault "$v" >/dev/null 2>&1; then
    local p; p=$(head -c 48 /dev/urandom | base64 -w0 | tr -d '+/=' | cut -c1-32)   # 英数字 32 文字
    _op_password_item restic "$p" "$t" | op_call_stdin "$a" item create --vault "$v" >/dev/null \
      || die "1Password に restic の項目を作れません (vault $v)"; unset p
  fi
  if ! op_call "$a" item get age-key --vault "$v" >/dev/null 2>&1; then
    local k; k=$(age-keygen 2>/dev/null | grep '^AGE-SECRET-KEY')
    _op_password_item age-key "$k" "$t" | op_call_stdin "$a" item create --vault "$v" >/dev/null \
      || die "1Password に age-key の項目を作れません (vault $v)"; unset k
  fi
  info "1Password vault $v: restic / age-key を用意。案件アカウントの PAT を項目 github-case (フィールド token) として追加してください"; }

_op_password_item() { # _op_password_item <title> <value> <tag>   op item create に stdin で渡す JSON
  # 値は引数 (/proc/<pid>/cmdline は誰でも読める) でなく環境変数で jq に渡し、パイプにだけ載せる
  WSDECK_ITEM_VALUE="$2" jq -n --arg n "$1" --arg t "$3" \
    '{title:$n, category:"PASSWORD", tags:["wsdeck",$t], fields:[{id:"password",type:"CONCEALED",purpose:"PASSWORD",label:"password",value:env.WSDECK_ITEM_VALUE}]}'; }

secrets_case_purge() { # 案件終了時: 案件の vault (または共有 vault 内の案件タグ付き項目) を削除
  local name="$1" v a; v=$(case_op_vault); a=$(op_acct_case)
  if [ "$( [ -f "$CASE_YAML" ] && cq '.secrets.op_vault_shared // false' || echo false)" = true ]; then
    local ids; ids=$(op_call "$a" item list --vault "$v" --tags "case=$name" --format json | jq -r '.[].id')
    local i; for i in $ids; do op_call "$a" item delete "$i" --vault "$v" >/dev/null || return 1; done
    [ -z "$(op_call "$a" item list --vault "$v" --tags "case=$name" --format json | jq -r '.[].id')" ]
  else
    op_call "$a" vault delete "$v" >/dev/null || return 1
    ! op_call "$a" vault get "$v" >/dev/null 2>&1
  fi; }

# ---------- .env エントリ ----------
ef() { cq --arg a "$1" --argjson i "$2" --arg d "${4:-}" "(.repos[\$a].env[\$i].$3 // \$d) | tostring"; }   # ef <alias> <i> <field> [default]
env_from()    { local f; f=$(ef "$1" "$2" from); [ -n "$f" ] && { echo "$f"; return; }; [ -n "$(ef "$1" "$2" src)" ] && echo sops || echo op; }
env_deliver() { local d; d=$(ef "$1" "$2" deliver); [ -n "$d" ] && { echo "$d"; return; }
  [ "$(env_from "$1" "$2")" = sops ] && [ -n "$(ef "$1" "$2" src)" ] && echo file || echo run; }   # 旧形式 {src,dst} は file
env_needs_exception() { # 生の値をローカルに置く / 1Password に置かない → 例外申告が必要
  is_op || return 1; [ "$(env_deliver "$1" "$2")" = file ] || [ "$(env_from "$1" "$2")" = sops ]; }
env_exception_state() { # → ok | none | noreason | expired:<date>
  local r e; r=$(ef "$1" "$2" exception.reason); e=$(ef "$1" "$2" exception.expires)
  [ -n "$(ef "$1" "$2" exception)" ] || { echo none; return; }
  [ -n "$r" ] || { echo noreason; return; }
  [ -z "$e" ] || [[ ! "$e" < "$(today)" ]] || { echo "expired:$e"; return; }
  echo ok; }
env_render() { # env_render <alias> <i>  → dotenv の中身を stdout へ
  local repo="$1" i="$2" from out; from=$(env_from "$repo" "$i")
  if [ "$from" = op ]; then
    local tpl; tpl=$(ef "$repo" "$i" template); [ -n "$tpl" ] || die "$repo env[$i]: from: op には template (vault 内の op:// 参照テンプレ) が必要"
    out=$(secret_inject "$VAULT/$tpl" "$(op_acct_case)") || return 1
  else
    command -v sops >/dev/null || die "sops 未導入"; age_env
    local src; src=$(ef "$repo" "$i" src); [ -f "$SECRETS/$repo/$src.enc" ] || { warn "なし: secrets/$repo/$src.enc"; return 1; }
    out=$(sops -d --input-type dotenv --output-type dotenv "$SECRETS/$repo/$src.enc") || return 1
  fi
  [ -f "$VAULT/env.common" ] && cat "$VAULT/env.common"
  printf '%s\n' "$out"; }
env_src_sha() { local repo="$1" i="$2"
  if [ "$(env_from "$repo" "$i")" = op ]; then sha "$VAULT/$(ef "$repo" "$i" template)" 2>/dev/null || echo none
  else sha "$SECRETS/$repo/$(ef "$repo" "$i" src).enc" 2>/dev/null || echo none; fi; }

dotenv_export() { # 1 行の dotenv を export (eval しない = 値に $ や ` があっても実行されない)
  local l="$1" k v; l="${l#"${l%%[![:space:]]*}"}"; [ -z "$l" ] || [ "${l:0:1}" = "#" ] && return 0
  l="${l#export }"; k="${l%%=*}"; v="${l#*=}"; [ "$k" != "$l" ] || return 0
  [[ "$k" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] || return 0
  if [[ "$v" == \"*\" ]] || [[ "$v" == \'*\' ]]; then v="${v:1:${#v}-2}"; fi
  export "$k=$v"; }

cmd_run() { # ws run [-- ] <cmd...>   worktree の env (deliver: run) を環境変数で注入して実行。ファイルは書かない
  [ "${1:-}" = -- ] && shift; [ $# -gt 0 ] || die "usage: ws run -- <cmd...>"
  local top repo n i body line; top=$(git rev-parse --show-toplevel 2>/dev/null) || die "worktree の中で実行してください"
  repo=$(wt_repo "$top"); repo_exists "$repo" || die "case.yaml にない worktree: $top"
  n=$(repo_env_n "$repo")
  for ((i=0; i<n; i++)); do [ "$(env_deliver "$repo" "$i")" = run ] || continue
    body=$(env_render "$repo" "$i") || die "env を取得できません ($repo env[$i])"
    while IFS= read -r line; do dotenv_export "$line"; done <<<"$body"
  done; unset body
  trap - EXIT; exec "$@"; }

# ---------- deliver: fifo (名前付きパイプ。読まれるたびに中身を渡す) ----------
envd_dir() { local d="${XDG_RUNTIME_DIR:-$STATE}/wsdeck-envd"; (umask 077; mkdir -p "$d"); echo "$d"; }
fifo_start() { # fifo_start <worktree> <alias> <i>
  local p="$1" repo="$2" i="$3" dst f pidf; dst=$(ef "$repo" "$i" dst); f="$p/$dst"
  pidf="$(envd_dir)/$(sec_cache_key "$f").pid"
  [ -f "$pidf" ] && kill -0 "$(cut -d' ' -f1 "$pidf")" 2>/dev/null && [ -p "$f" ] && return 0
  [ -e "$f" ] && [ ! -p "$f" ] && { warn "平文の $f を名前付きパイプに置き換えます"; rm -f -- "$f"; }
  mkdir -p "$(dirname "$f")"; [ -p "$f" ] || (umask 077; mkfifo "$f")
  # 書き込み側で開く → 読み手が来るまで待つ → 来たら render して渡す、を繰り返す。パイプが消えたら終わる
  setsid bash -c 'echo "$$ $0" > "$3"; while [ -p "$0" ]; do ws _env-render "$1" "$2" > "$0" 2>/dev/null || sleep 1; done; rm -f -- "$3"' "$f" "$repo" "$i" "$pidf" </dev/null >/dev/null 2>&1 &
  local _; for _ in 1 2 3 4 5 6 7 8 9 10; do [ -s "$pidf" ] && break; sleep 0.1; done; }
fifo_stop_all() { # 配り手を止め、パイプも消す (配り手のいないパイプを開くと読み手が永久に待つため)
  local pf pid f; for pf in "$(envd_dir)"/*.pid; do [ -f "$pf" ] || continue; read -r pid f < "$pf"
    kill -- "-$pid" 2>/dev/null || kill "$pid" 2>/dev/null || true; [ -n "$f" ] && [ -p "$f" ] && rm -f -- "$f"; rm -f -- "$pf"; done; }

# ---------- ws secrets ----------
secrets_refs() { # この案件で使う参照の一覧: <用途> <account|-> <ref>   (_secrets_refs の空 account を - に)
  _secrets_refs | while read -r u a r; do [ -n "$r" ] || { r="$a"; a=""; }; echo "$u ${a:--} $r"; done; }
_secrets_refs() {
  if is_op; then
    echo "github(personal) $(op_acct_personal) $(ref_personal_token)"
    [ -n "$(ref_admin_token)" ] && echo "github(admin) $(op_acct_personal) $(ref_admin_token)"
    [ -f "$CASE_YAML" ] && echo "github(case) $(op_acct_case) $(ref_case_token)"
    echo "r2(id) $(op_acct_personal) $(ref_r2_id)"; echo "r2(secret) $(op_acct_personal) $(ref_r2_secret)"
    [ -f "$CASE_YAML" ] && { echo "restic $(op_acct_case) $(ref_restic)"; echo "age $(op_acct_case) $(ref_age)"; }
  fi; return 0; }

secrets_audit() { # ローカルに生の秘密が残っていないか / 例外が有効かを点検。NG があれば 1 を返す
  local bad=0 brief="${1:-}" f
  _ng() { echo "  NG    $*"; bad=1; }
  _wn() { [ -n "$brief" ] || echo "  WARN  $*"; }
  _ok() { [ -n "$brief" ] || echo "  ok    $*"; }
  echo "secrets audit (backend: $(secrets_backend))"
  if is_op; then
    local hy="${GH_CONFIG_DIR:-$HOME/.config/gh}/hosts.yml"
    if [ -f "$hy" ] && grep -q 'oauth_token' "$hy"; then _ng "gh の平文トークン: $hy (gh auth logout --hostname <host> --user <login> で全て削除)"; else _ok "gh の保存トークンなし"; fi
    [ -f "$HOME/.git-credentials" ] && _ng "$HOME/.git-credentials (git credential-store の平文)" || _ok ".git-credentials なし"
    for f in "$HOME"/.ssh/id_* "$HOME"/.ssh/*.pem; do [ -f "$f" ] || continue; [[ "$f" == *.pub ]] && continue
      grep -q 'PRIVATE KEY' "$f" 2>/dev/null && _ng "SSH 秘密鍵: $f (1Password に取り込んで削除)"; done
    local kf="${SOPS_AGE_KEY_FILE:-$HOME/.config/sops/age/keys.txt}"
    if [ -s "$kf" ]; then
      if [ "$(pget '.secrets.exceptions.age_key_file.reason')" ]; then _wn "age 鍵ファイル (例外: $(pget '.secrets.exceptions.age_key_file.reason'))"; else _ng "age 秘密鍵ファイル: $kf (op では 1Password の age-key を使う)"; fi; fi
    [ -f "$SECRETS/_backup.env.enc" ] && _wn "secrets/_backup.env.enc (暗号文。op では不要: ws secrets migrate で削除可)"
    [ -n "${OP_SERVICE_ACCOUNT_TOKEN:-}" ] && _wn "OP_SERVICE_ACCOUNT_TOKEN が環境変数にあります (無人実行用。出どころを確認)"
  fi
  # 1Password に寄せられない (= 各ツールの仕様で平文ファイルになる) もの
  for f in "$HOME/.docker/config.json:\"auth\"" "$HOME/.npmrc:_authToken" "$HOME/.config/composer/auth.json:\"token\"\|\"password\"" \
           "$HOME/.m2/settings.xml:<password>" "$HOME/.gradle/gradle.properties:[Pp]assword" "$HOME/.pypirc:password" "$HOME/.netrc:password" "$HOME/.bundle/config:BUNDLE_"; do
    local p="${f%%:*}" pat="${f#*:}"; [ -f "$p" ] && grep -q "$pat" "$p" 2>/dev/null && _wn "平文の資格情報: $p (可能なら資格情報ヘルパー / op 参照に)"; done
  [ -f "$HOME/.claude/.credentials.json" ] && _wn "Claude Code のログイン情報 ~/.claude/.credentials.json (CLI の仕様で 1Password に置けない。案件終了時にディストリごと削除)"
  [ -f "$HOME/.codex/auth.json" ] && _wn "Codex のログイン情報 ~/.codex/auth.json (同上)"
  # .env の例外
  if [ -f "$CASE_YAML" ]; then local a n i st id p dst
    for a in $(repo_names); do n=$(repo_env_n "$a"); for ((i=0; i<n; i++)); do
      dst=$(ef "$a" "$i" dst "(run)")
      if env_needs_exception "$a" "$i"; then st=$(env_exception_state "$a" "$i")
        case "$st" in ok) echo "  EXC   $a:$dst from=$(env_from "$a" "$i") deliver=$(env_deliver "$a" "$i") 理由: $(ef "$a" "$i" exception.reason) (期限 $(ef "$a" "$i" exception.expires "なし"))";;
          none) _ng "$a:$dst は from=$(env_from "$a" "$i") deliver=$(env_deliver "$a" "$i") だが exception がありません";;
          noreason) _ng "$a:$dst の exception に reason がありません";;
          expired:*) _ng "$a:$dst の例外は ${st#expired:} で期限切れ (延長するか 1Password へ移行)";; esac
      else _ok "$a:$dst from=$(env_from "$a" "$i") deliver=$(env_deliver "$a" "$i")"; fi
    done; done
    for id in $(active_ids 2>/dev/null); do for p in $(task_worktrees "$id"); do
      [ -f "$p/bootstrap/cache/config.php" ] && _wn "Laravel の設定キャッシュに値が展開されています: $p/bootstrap/cache/config.php (php artisan config:clear)"
      [ -f "$p/.ws-env.sha" ] && while read -r dst _; do [ -f "$p/$dst" ] && [ ! -p "$p/$dst" ] && echo "  FILE  $p/$dst (平文)"; done < "$p/.ws-env.sha"
    done; done
  fi
  return $bad; }

cmd_secrets() { local sub="${1:-status}"; shift || true
  case "$sub" in
    status)
      echo "backend: $(secrets_backend)"
      if is_op; then
        local opx; opx=$(ws-op --which 2>/dev/null) && echo "op: $opx" || echo "op: (見つかりません)"
        # 複数アカウントにサインインしていると、--account なしの呼び出しは全て失敗する (実機で確認)
        local na; na=$(ws-op account list --format json </dev/null 2>/dev/null | jq 'length' 2>/dev/null || echo "?")
        if [ -z "$(op_acct_personal)" ] && [ -z "${OP_ACCOUNT:-}" ] && [ "${na:-0}" != "?" ] && [ "$na" -gt 1 ]; then
          echo "  NG   1Password に $na アカウントがサインイン済みで、使うアカウントが未指定です → wsdeck.yaml の secrets.op.account に URL (例: my.1password.com) を"
        else echo "accounts: ${na} (使用: $(op_acct_personal || true)${OP_ACCOUNT:+ / OP_ACCOUNT=$OP_ACCOUNT})"; fi
        is_wsl && { [ -e /proc/sys/fs/binfmt_misc/WSLInterop ] || ls /proc/sys/fs/binfmt_misc/WSLInterop* >/dev/null 2>&1; } && echo "WSL interop: ok" || { is_wsl && echo "WSL interop: NG (Windows の exe を起動できません。wsl --shutdown で再起動)"; }
        echo "cache: $(sec_cache_dir >/dev/null && echo "RAM (tmpfs), ttl $(op_ttl)s" || echo 'なし (毎回 1Password に問い合わせ)')"
        local u a r; while read -r u a r; do [ "$a" = - ] && a=""
          if op_call "$a" item get "$(cut -d/ -f4 <<<"$r")" --vault "$(cut -d/ -f3 <<<"$r")" --format json >/dev/null 2>&1; then echo "  ok   $u  $r"; else echo "  NG   $u  $r"; fi
        done < <(secrets_refs)
      fi;;
    unlock) # 作業開始時に 1 回承認して、当日使う値を RAM キャッシュに載せる
      is_op || { info "backend=local: 何もしません"; return 0; }
      sec_cache_dir >/dev/null || warn "キャッシュ不可 (XDG_RUNTIME_DIR が tmpfs でない / cache_ttl=0): 呼び出しごとに承認が出ます"
      local u a r bad=0; while read -r u a r; do [ "$a" = - ] && a=""; secret_read "$r" "$a" >/dev/null && echo "  ok   $u" || { echo "  NG   $u  $r"; bad=1; }; done < <(secrets_refs)
      return $bad;;
    lock) secrets_lock; fifo_stop_all;;
    refresh) # 1Password の値を人が更新した直後に使う。キャッシュ (cache_ttl 秒) だけ消し、fifo の配り手は止めない
      secrets_lock;;
    audit) secrets_audit "${1:-}";;
    init) is_op || die "secrets.backend が op ではありません"; secrets_case_init;;
    migrate) # local → op への移行補助: ローカルの生の値を消す (1Password 側へ登録済みであることを確認してから)
      is_op || die "先に wsdeck.yaml の secrets.backend を op に"; WS_YES="${WS_YES:-}"; [ "${1:-}" = --yes ] && WS_YES=1
      cmd_secrets unlock || die "1Password から全ての値を読めることを先に確認してください (ws secrets status)"
      confirm "migrate" "gh の保存トークン・~/.git-credentials・age 鍵ファイル・secrets/_backup.env.enc を削除します"
      local l; for l in $(jq -r '.personal, .case' "$ACCOUNTS" 2>/dev/null | sort -u); do gh auth logout --hostname "$(gh_host)" --user "$l" >/dev/null 2>&1 || true; done
      rm -f -- "$HOME/.git-credentials" "${SOPS_AGE_KEY_FILE:-$HOME/.config/sops/age/keys.txt}" "$SECRETS/_backup.env.enc" "$HO_DIR/backup.env.enc"
      secrets_audit;;
    *) die "usage: ws secrets {status|unlock|lock|refresh|audit [--brief]|init|migrate}";;
  esac; }

# ---------- SSH (1Password SSH エージェント経由。秘密鍵はローカルに置かない) ----------
ssh_exe()  { local s; s=$(pget '.secrets.ssh.exe'); [ -n "$s" ] && { echo "$s"; return; }; [ -n "${WSDECK_SSH_EXE:-}" ] && { echo "$WSDECK_SSH_EXE"; return; }
  if is_wsl; then [ -x /mnt/c/Windows/System32/OpenSSH/ssh.exe ] && echo /mnt/c/Windows/System32/OpenSSH/ssh.exe
  else command -v ssh; fi; }   # Linux / macOS: 標準の ssh + 1Password の SSH エージェント (IdentityAgent)
sign_exe() { local s; s=$(pget '.secrets.ssh.sign_program'); [ -n "$s" ] && { echo "$s"; return; }; [ -n "${WSDECK_SSH_SIGN:-}" ] && { echo "$WSDECK_SSH_SIGN"; return; }
  is_wsl || { ws_op_ssh_sign; return; }
  local c; for c in /mnt/c/Users/*/AppData/Local/1Password/app/8/op-ssh-sign-wsl.exe /mnt/c/Users/*/AppData/Local/Microsoft/WindowsApps/op-ssh-sign-wsl.exe; do [ -x "$c" ] && { echo "$c"; return; }; done; }
win_home() { [ -n "${WSDECK_WIN_HOME:-}" ] && { echo "$WSDECK_WIN_HOME"; return; }
  local u; u=$(/mnt/c/Windows/System32/cmd.exe /c 'echo %USERPROFILE%' </dev/null 2>/dev/null | tr -d '\r'); [ -n "$u" ] && wslpath "$u"; }   # exe には </dev/null (shell/ws.sh 参照)
ssh_pubkey() { # ssh_pubkey <personal|case>  公開鍵 (秘密ではない) を 1Password から
  if [ "$1" = personal ]; then local r; r=$(pget '.secrets.refs.ssh_personal'); secret_read "${r:-op://wsdeck/github-personal-ssh/public key}" "$(op_acct_personal)"
  else local r=""; [ -f "$CASE_YAML" ] && r=$(cq '.github_account.ssh_ref // empty'); secret_read "${r:-op://$(case_op_vault)/github-case-ssh/public key}" "$(op_acct_case)"; fi; }
ssh_apply() { # ssh_apply <git-dir> <personal|case>   リポ単位で鍵 (と署名) を固定。ident_apply から呼ぶ
  is_op || return 0
  local d="$1" role="$2" transport signing; transport=$(pget '.secrets.ssh.transport'); signing=$(pget '.secrets.ssh.signing')
  [ "${transport:-https}" = ssh ] || [ "$signing" = true ] || return 0
  local pub; pub=$(ssh_pubkey "$role" 2>/dev/null) || { warn "$role の SSH 公開鍵を 1Password から取れません ($d)"; return 0; }
  if [ "${transport:-https}" = ssh ]; then
    local exe wh pf; exe=$(ssh_exe); [ -n "$exe" ] || { warn "ssh が見つかりません"; return 0; }
    if is_wsl; then wh=$(win_home) || true; [ -n "$wh" ] || { warn "Windows のホームが分かりません (WSDECK_WIN_HOME)"; return 0; }
    else wh="$HOME"; fi
    pf="$wh/.ssh/wsdeck/$(role_login "$role").pub"; mkdir -p "$(dirname "$pf")"; printf '%s\n' "$pub" > "$pf"
    # 鍵を 1 本に絞る (GitHub は先に通った鍵のアカウントとして扱う + サーバー側の試行回数上限)
    if is_wsl; then git -C "$d" config core.sshCommand "$(sq "$exe") -o IdentitiesOnly=yes -i $(sq "$(wslpath -w "$pf" 2>/dev/null || echo "$pf")")"
    else local sock; sock=$(pget '.secrets.ssh.agent_sock'); sock="${sock:-$(ws_op_ssh_sock)}"
      git -C "$d" config core.sshCommand "$(sq "$exe") -o IdentitiesOnly=yes -o IdentityAgent=$(sq "$sock") -i $(sq "$pf")"; fi
  fi
  if [ "$signing" = true ]; then
    local se; se=$(sign_exe); [ -n "$se" ] || { warn "1Password の op-ssh-sign が見つかりません (署名なし)"; return 0; }
    git -C "$d" config gpg.format ssh; git -C "$d" config user.signingkey "key::$pub"
    git -C "$d" config gpg.ssh.program "$se"; git -C "$d" config commit.gpgsign true
  fi; }
