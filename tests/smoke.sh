#!/usr/bin/env bash
# wsdeck smoke test: 外部サービスを偽物 (gh / restic / sops / herdr) に差し替え、ローカル git だけで一連の流れを検証する。
#   tests/smoke.sh            (kaizen PR の前に必ず通す / CI でも実行)
#   WSDECK_TEST_BACKEND=op tests/smoke.sh   同じ流れを 1Password バックエンド (偽 op) で
set -euo pipefail
BACKEND="${WSDECK_TEST_BACKEND:-local}"
unset GH_TOKEN GITHUB_TOKEN AGMSG_STORAGE_PATH AGMSG_TEAM AGMSG_DIR WS_TASK WS_AGENT HERDR_SESSION HERDR_ENV HERDR_SOCKET_PATH   # 実環境 (ws.sh・wsdeck-host open・ws pane) の保存先・チーム・席を持ち込まない
FW="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=../lib/platform.sh
. "$FW/lib/platform.sh"   # macOS (CI の macos ジョブ): Homebrew の GNU コマンドを PATH の先頭に
T="$(mktemp -d)"; trap 'rm -rf -- "${T:?}"' EXIT
export HOME="$T/home" WS_ROOT="$T/home/work" WSDECK_HOME="$FW" WSDECK_CONFIG="$T/wsdeck.yaml"
export FAKE="$T/fake" PATH="$T/bin:$FW/bin:$PATH" SOPS_AGE_KEY_FILE="$T/keys.txt"
mkdir -p "$HOME" "$T/bin" "$FAKE/restic" "$FAKE/gh" "$FAKE/op" "$T/run-a" "$T/run-b"
export XDG_RUNTIME_DIR="$T/run-a" WSDECK_CACHE_ALLOW_NONTMPFS=1 WSDECK_OP="$T/bin/op"
if [ "$BACKEND" = op ]; then TOK_P=optok-me TOK_C=optok-acme TOK_DEL=optok-admin; export FAKE_GH_NOAUTH=1; else TOK_P=tok-me TOK_C=tok-acme-me TOK_DEL=tok-me; fi
pass=0; fail=0
ok()  { echo "ok   $1"; pass=$((pass+1)); }
ng()  { echo "FAIL $1"; fail=$((fail+1)); }
chk() { local name="$1"; shift; if "$@" >/dev/null 2>&1; then ok "$name"; else ng "$name"; fi; }

git_globals() { git config --global init.defaultBranch main; git config --global user.useConfigOnly true; git config --global protocol.file.allow always; }
git_globals   # 作者はリポ単位でしか決まらない
git config --global protocol.file.allow always

# ---- fakes ----
cat > "$T/bin/sops" <<'EOF'
#!/usr/bin/env bash
# 暗号化しない偽 sops: -e/-d とも中身をそのまま出す。edit は非対応
f=""; for a; do f="$a"; done; cat "$f"
EOF
cat > "$T/bin/age-keygen" <<'EOF'
#!/usr/bin/env bash
[ "${1:-}" = -y ] && { echo "age1fromkey$(cksum | cut -d' ' -f1)"; exit 0; }
out=""; [ "${1:-}" = -o ] && out="$2"
k="# public key: age1fake$RANDOM"$'\n'"AGE-SECRET-KEY-FAKE"
if [ -n "$out" ]; then echo "$k" > "$out"; else echo "$k"; fi
EOF
cat > "$T/bin/herdr" <<'EOF'
#!/usr/bin/env bash
echo "herdr $*" >> "$FAKE/herdr.log"
case "$1 $2" in
  "workspace create") echo '{"workspace_id":"w1","pane_id":"w1:p1"}';;
  "workspace list")   echo '{"workspaces":[{"workspace_id":"w1"}]}';;
  "pane list")        [ -f "$FAKE/herdr-live" ] && sed 's/.*/{"pane_id":"&"}/' "$FAKE/herdr-live" || echo '{}';;
  "pane split")       n=$(( $(grep -c 'pane split' "$FAKE/herdr.log") + 1 )); echo "{\"pane_id\":\"w1:p$n\"}";;
  # セッションは $FAKE/herdr-sessions に「名前 running|stopped」で持つ。herdr 0.9.5 の実機の動きに合わせる:
  # stop は動いていなければ 1、delete は動いていれば 1 (無いセッションの delete は 0)。kill は無いので usage エラー
  "session list")     echo "{\"sessions\":[$(awk '{printf "%s{\"name\":\"%s\",\"running\":%s}", (NR>1 ? "," : ""), $1, ($2=="running" ? "true" : "false")}' "$FAKE/herdr-sessions" 2>/dev/null)]}";;
  "session stop")     if [ -f "$FAKE/herdr-stop-fails" ] || ! grep -qx "$3 running" "$FAKE/herdr-sessions" 2>/dev/null; then
                        echo '{"error":{"code":"session_stop_failed"}}' >&2; exit 1; fi
                      sed -i "s/^$3 running\$/$3 stopped/" "$FAKE/herdr-sessions"; echo "stopped session $3";;
  "session delete")   if grep -qx "$3 running" "$FAKE/herdr-sessions" 2>/dev/null; then
                        echo '{"error":{"code":"session_delete_failed","message":"session is running; stop it before deleting"}}' >&2; exit 1; fi
                      sed -i "/^$3 /d" "$FAKE/herdr-sessions" 2>/dev/null; echo "deleted session $3";;
  "session "*)        echo "error: unrecognized subcommand '$2'" >&2; exit 2;;
  *) echo '{}';;
esac
EOF
cat > "$T/bin/gh" <<'EOF'
#!/usr/bin/env bash
# 偽 gh: repo create --template は file:// の bare リポを作る。issue view は固定値
R="$FAKE/gh"; echo "gh $*" >> "$FAKE/gh.log"
case "$1 $2" in
  "repo create") echo "GH_TOKEN=${GH_TOKEN:-} repo create $3" >> "$FAKE/gh-token.log"; repo="$3"; shift 3; tmpl=""
     while [ $# -gt 0 ]; do [ "$1" = --template ] && tmpl="$2"; shift; done
     mkdir -p "$R/$(dirname "$repo")"; git init -q --bare "$R/$repo.git"
     # 実機の GitHub と同じく、テンプレートの中身は非同期で入る: 作成直後は空で、contents API を 2 回問い合わせた後に届く
     if [ -n "$tmpl" ]; then echo 2 > "$R/$repo.git/PENDING_TEMPLATE"; fi;;
  "api repos/"*)
     p="${2#repos/}"; repo="${p%%/contents/*}"
     if [ -f "$R/$repo.git/PENDING_TEMPLATE" ]; then n=$(cat "$R/$repo.git/PENDING_TEMPLATE")
       if [ "$n" -gt 0 ]; then echo $((n-1)) > "$R/$repo.git/PENDING_TEMPLATE"; exit 1; fi
       w=$(mktemp -d); cp -a "$TEMPLATE_SRC/." "$w/"; git -C "$w" init -q; git -C "$w" config user.email t@x; git -C "$w" config user.name t; git -C "$w" add -A; git -C "$w" commit -qm init
       git -C "$w" push -q "$R/$repo.git" HEAD:main; rm -rf -- "${w:?}" "$R/$repo.git/PENDING_TEMPLATE"; fi
     [[ "$p" == */contents/* ]] && { git --git-dir="$R/$repo.git" cat-file -e "HEAD:${p#*/contents/}" 2>/dev/null || exit 1; }; exit 0;;
  "repo view")   [ -d "$R/$3.git" ];;
  "repo list")   o="$3"; noarch=0; for a in "$@"; do [ "$a" = --no-archived ] && noarch=1; done   # <owner>/<name>.git/ARCHIVED = アーカイブ済み
     for d in "$R/$o"/*.git; do [ -d "$d" ] || continue; [ $noarch -eq 1 ] && [ -f "$d/ARCHIVED" ] && continue; basename "$d" .git; done \
       | jq -R '{name:., defaultBranchRef:{name:"main"}}' | jq -s .;;
  "repo delete") echo "GH_TOKEN=${GH_TOKEN:-} repo delete $3" >> "$FAKE/gh-token.log"; rm -rf -- "${R:?}/${3:?}.git";;
  "issue view")  echo "GH_TOKEN=${GH_TOKEN:-} issue view" >> "$FAKE/gh-token.log"; echo '{"title":"Fix the thing","url":"https://github.com/acme/api/issues/'"$3"'"}';;
  "auth token")  [ -n "${FAKE_GH_NOAUTH:-}" ] && { echo "auth token は使われないはず" >> "$FAKE/gh-noauth.log"; exit 1; }; u=""; while [ $# -gt 0 ]; do [ "$1" = --user ] && u="$2"; shift; done; [ -n "$u" ] && echo "tok-$u";;
  "search prs")  echo "";;
  "pr list")     echo "0";;
  "api user")    echo me;;
  *) exit 0;;
esac
EOF
cat > "$T/bin/restic" <<'EOF'
#!/usr/bin/env bash
# 偽 restic: スナップショット = tar + meta.json
D="$FAKE/restic"; cmd="$1"; shift
case "$cmd" in
  init) touch "$D/config";;
  cat)  [ -f "$D/config" ];;
  check) echo ok;;
  forget) t=""; while [ $# -gt 0 ]; do [ "$1" = --tag ] && t="$2"; shift; done
     if [ -n "$t" ]; then for j in "$D"/*.json; do [ -f "$j" ] || continue
       jq -e --arg t "$t" '.tags | index($t)' "$j" >/dev/null && rm -f -- "$j" "${j%.json}.tar"; done; fi;;
  backup) path="$1"; shift; tags=(); while [ $# -gt 0 ]; do [ "$1" = --tag ] && tags+=("$2"); shift; done
     id=$(printf '%08x' $(( $(ls "$D" | grep -c json) + 1 ))); tar -cf "$D/$id.tar" -C / "${path#/}"
     jq -n --arg id "$id" --arg p "$path" --arg t "$(date -Iseconds)" --args '{short_id:$id,id:$id,time:$t,paths:[$p],tags:$ARGS.positional}' "${tags[@]}" > "$D/$id.json";;
  snapshots) want=""; one=""; while [ $# -gt 0 ]; do case "$1" in --tag) want="$2"; shift;; --json|--compact|--latest) [ "$1" = --latest ] && shift;; *) one="$1";; esac; shift; done
     if [ -n "$one" ]; then jq -s '.' "$D/$one.json"; else
       jq -s --arg w "$want" '[.[] | select(($w=="") or (($w|split(",")) - .tags | length==0))]' "$D"/*.json 2>/dev/null || echo '[]'; fi;;
  restore) id="$1"; shift; tgt=""; while [ $# -gt 0 ]; do [ "$1" = --target ] && tgt="$2"; shift; done; mkdir -p "$tgt"; tar -xf "$D/$id.tar" -C "$tgt";;
esac
EOF
cat > "$T/bin/op" <<'OPF'
#!/usr/bin/env bash
# 偽 1Password CLI: $FAKE/op/<vault>/<item>/<field> に値を置く (= 1Password のクラウド。端末間で共有される)
# 実機 (op 2.42 / Windows) に合わせた挙動:
#   - FAKE_OP_ACCOUNTS (既定 2) 個のアカウントにサインイン済み。--account も OP_ACCOUNT も無いと失敗する
#   - item create は stdin が端末でなければ JSON を読む (--title 形式でも)。JSON でなければ失敗、閉じないパイプなら待ち続ける
D="$FAKE/op"; echo "op $*" >> "$FAKE/op.log"
args=(); vault=""; title=""; tags=""; fmt=""; gen=0; acct="${OP_ACCOUNT:-}"
while [ $# -gt 0 ]; do case "$1" in --account) acct="$2"; shift;; --vault) vault="$2"; shift;; --title) title="$2"; shift;; --tags) tags="$2"; shift;;
  --format) fmt="$2"; shift;; --generate-password*) gen=1;; --no-newline|--category|--description) [ "$1" = --category ] || [ "$1" = --description ] && shift;; *) args+=("$1");; esac; shift; done
set -- "${args[@]}"
val() { local r="${1#op://}"; cat "$D/$r" 2>/dev/null; }
na="${FAKE_OP_ACCOUNTS:-2}"
[ "$1 ${2:-}" = "account list" ] && { for i in $(seq 1 "$na"); do echo "{\"url\":\"acct$i.1password.com\"}"; done | jq -s .; exit 0; }
[ -n "$acct" ] || [ "$na" -le 1 ] || { echo "[ERROR] multiple accounts found. Use the --account flag or set the OP_ACCOUNT environment variable to select an account." >&2; exit 1; }
case "$1 ${2:-}" in
  "read "*) r="${2#op://}"; [ -f "$D/$r" ] || { echo "[ERROR] not found: $2" >&2; exit 1; }; printf '%s' "$(cat "$D/$r")";;
  "inject "*|"inject") while IFS= read -r l || [ -n "$l" ]; do
      while [[ "$l" =~ \{\{\ *(op://[^\ \}]+)\ *\}\} ]]; do v=$(val "${BASH_REMATCH[1]}") || exit 1; l="${l/"${BASH_REMATCH[0]}"/$v}"; done; echo "$l"; done;;
  "vault get") [ -d "$D/$3" ];;
  "vault create") mkdir -p "$D/$3";;
  "vault delete") rm -rf -- "${D:?}/${3:?}";;
  "item get") [ -d "$D/$vault/$3" ];;
  "item create") if [ -t 0 ] && [ -n "$title" ]; then mkdir -p "$D/$vault/$title"; [ $gen -eq 1 ] && head -c 12 /dev/urandom | od -An -tx1 | tr -d ' \n' > "$D/$vault/$title/password"; echo "$tags" > "$D/$vault/$title/.tags"
     else j=$(cat); jq -e 'type=="object"' <<<"$j" >/dev/null 2>&1 || { echo "[ERROR] invalid JSON in piped input" >&2; exit 1; }
       t=$(jq -r .title <<<"$j"); mkdir -p "$D/$vault/$t"; jq -r '.tags|join(",")' <<<"$j" > "$D/$vault/$t/.tags"
       jq -r '.fields[] | "\(.label)\t\(.value)"' <<<"$j" | while IFS=$'\t' read -r k v; do printf '%s' "$v" > "$D/$vault/$t/$k"; done; fi;;
  "item list") for i in "$D/$vault"/*/; do grep -q "${tags}" "$i/.tags" 2>/dev/null && basename "$i"; done | jq -R . | jq -s 'map({id:.})';;
  "item delete") rm -rf -- "${D:?}/${vault:?}/${3:?}";;
  "whoami ") echo me;;
  *) echo "fake op: unsupported $*" >&2; exit 1;;
esac
OPF
cat > "$T/bin/rclone" <<'RCL'
#!/usr/bin/env bash
# 偽 rclone: r2:<bucket>/<prefix>/<case> を偽 restic の保存先として扱う
D="$FAKE/restic"; cmd="$1"; shift
case "$cmd" in
  lsf)   find "$D" -type f 2>/dev/null | sed "s#^$D/##";;
  purge) rm -rf -- "${D:?}"/*;;
esac
RCL
chmod +x "$T"/bin/*
export TEMPLATE_SRC="$FW/case-template"

# ---- 偽の GitHub org/repo (file:// で clone される) ----
for r in acme/api acme/ml-pipeline labs/api labs/extra labs/old me/mytool; do
  w="$T/src/$r"; mkdir -p "$w"; git -C "$w" init -q; git -C "$w" config user.email up@example.com; git -C "$w" config user.name up
  echo "# $r" > "$w/README.md"; git -C "$w" add -A; git -C "$w" commit -qm init
  mkdir -p "$FAKE/gh/$(dirname "$r")"; git clone -q --bare "$w" "$FAKE/gh/$r.git"
done
cat > "$WSDECK_CONFIG" <<EOF
identity: { name: Me Personal, email: me@personal.example }
github: { host: "$FAKE/gh", protocol: https, personal_login: me, case_repo_owner: me, case_repo_prefix: case-, case_template: me/tmpl, worklog_repo: me/worklog, framework_repo: me/wsdeck-private }
r2: { account_id: acct, bucket: b, prefix: cases }
age: { master_recipient: age1master }
kaizen: { allow_paths: [bin/] }
EOF
if [ "$BACKEND" = op ]; then
  cat >> "$WSDECK_CONFIG" <<'EOF'
secrets:
  backend: op
  op: { cache_ttl: 600, account: acct1.1password.com }
  refs: { github_personal_admin: "op://wsdeck/github-personal-admin/token" }
EOF
  for kv in github-personal/token=optok-me github-personal-admin/token=optok-admin r2-backup/username=k r2-backup/credential=s; do
    mkdir -p "$FAKE/op/wsdeck/$(dirname "${kv%%=*}")"; printf '%s' "${kv#*=}" > "$FAKE/op/wsdeck/${kv%%=*}"; done
fi
# file:// で解決させるため https://<host>/x を <host>/x に読み替える
git config --global url."$FAKE/gh/".insteadOf "https://$FAKE/gh/"
export WSDECK_DEVICE=dev-a

"$FW/install.sh" >/dev/null
ws() { "$FW/bin/ws" "$@"; }

# agmsgd (systemd のユーザーサービス) はシェルの環境変数を引き継がない → environment.d で同じ保存先を渡す (実機で確認)
# agmsg の保存先: WSL は作業ルート配下 (ディストリ = 案件)。Linux / macOS は agmsg の既定の DB を案件間で共有し、チームで分ける
if [ "$WS_OS" = wsl ]; then AGS="$WS_ROOT/state/agmsg"
  chk "agmsgd にも agmsg の保存先を渡す (environment.d)" grep -qx "AGMSG_STORAGE_PATH=$AGS" "$HOME/.config/environment.d/60-wsdeck-agmsg.conf"
else AGS=""
  chk "Linux / macOS: agmsg の保存先を固定しない (environment.d を書かない)" test ! -e "$HOME/.config/environment.d/60-wsdeck-agmsg.conf"; fi
chk "保存先は shell/ws.sh・ws と同じ" bash -c "grep -q 'AGMSG_STORAGE_PATH=\"\$WS_ROOT/state/agmsg\"' '$FW/shell/ws.sh' && grep -q 'AGMSG_STORAGE_PATH:-\$STATE/agmsg' '$FW/bin/ws'"

# WSL から起動した Windows の exe は、端末に溜まった入力を読んで捨てる。シェル起動中 (.bashrc → shell/ws.sh) に
# herdr が打ち込んだコマンドが消えて Claude Code が起動しなかった (実機で確認)。入力の要らない exe 呼び出しには </dev/null が必要
# (op.exe は inject / item create で stdin を使い、ssh.exe・op-ssh-sign は git が stdin でやり取りするので対象外)
bad_exe=$(grep -nE '(cmd|explorer|powershell)\.exe' "$FW"/shell/*.sh "$FW"/bin/* "$FW"/lib/*.sh | grep -vE '^\S+:[0-9]+:\s*#' | grep -vE '\[ -x |command -v ' | grep -v '</dev/null' || true)
chk "Windows の exe 呼び出しは全て </dev/null (端末の入力を食べない)" test -z "$bad_exe"
[ -z "$bad_exe" ] || echo "$bad_exe"
# 実際の振る舞い: shell/ws.sh を読み込む間に溜まっていた入力が残ること (WSL では本物の cmd.exe を通る)
chk "shell/ws.sh の読み込みで、溜まっていた入力が消えない" test "$(printf 'PENDING-INPUT\n' | bash -c "source '$FW/shell/ws.sh' >/dev/null 2>&1; cat")" = PENDING-INPUT

# Windows PowerShell 5.1 (Windows 11 標準) は BOM の無い .ps1 を CP932 で読み、日本語で構文が壊れて全く動かない (実機で確認)
for f in "$FW"/windows/*.ps1; do chk "$(basename "$f") は UTF-8 (BOM 付き)" test "$(head -c3 "$f" | od -An -tx1 | tr -d ' \n')" = efbbbf; done

# ---- case init / sync ----
export R2_ACCESS_KEY_ID=k R2_SECRET_ACCESS_KEY=s
if [ "$BACKEND" = op ]; then
  # 複数アカウントにサインイン済みで、アカウント未指定なら失敗し、設定箇所を案内する
  chk "ws-op: 複数アカウントで未指定なら設定を案内" bash -c "ws-op vault list 2>&1 </dev/null | grep -q 'secrets.op.account'"
  cp "$WSDECK_CONFIG" "$T/cfg0.bak"; sed -i 's/, account: acct1.1password.com//' "$WSDECK_CONFIG"
  chk "secrets status: アカウント未指定を NG" bash -c "ws secrets status 2>&1 | grep -q 'NG   1Password に 2 アカウント'"
  cp "$T/cfg0.bak" "$WSDECK_CONFIG"
  # エージェント・herdr から呼ばれると stdin が開いたままのことがある。op はそれを JSON として読みに行くため固まり得る
  timeout 60 "$FW/bin/ws" case init demo < <(sleep 90) >/dev/null 2>&1 && ok "case init (stdin が開いたままでも固まらない)" || ng "case init (stdin が開いたままでも固まらない)"
else
ws case init demo > "$T/init.log" 2>&1 && ok "case init (テンプレから private リポ作成)" || { ng "case init (テンプレから private リポ作成)"; tail -5 "$T/init.log"; }
fi
chk "case.yaml の name 置換" grep -q '^name: demo' "$WS_ROOT/case/case.yaml"
chk ".sops.yaml に master 宛先" grep -q age1master "$WS_ROOT/secrets/.sops.yaml"
if [ "$BACKEND" = op ]; then
  chk "1Password に案件 vault (restic / age-key)" bash -c "test -s '$FAKE/op/wsdeck-case-demo/restic/password' && test -s '$FAKE/op/wsdeck-case-demo/age-key/password'"
  chk "age 鍵ファイルを作らない" test ! -e "$SOPS_AGE_KEY_FILE"
  chk ".sops.yaml の宛先は 1Password の案件鍵" grep -q age1fromkey "$WS_ROOT/secrets/.sops.yaml"
  chk "バックアップ鍵の暗号文も作らない" test ! -e "$WS_ROOT/secrets/_backup.env.enc"
  # 利用者が 1Password アプリで案件アカウントの PAT を登録した、とする
  mkdir -p "$FAKE/op/wsdeck-case-demo/github-case"; printf optok-acme > "$FAKE/op/wsdeck-case-demo/github-case/token"
fi
cat > "$WS_ROOT/case/case.yaml" <<'EOF'
name: demo
github_account: { login: acme-me, name: Me Acme, email: me@acme.example }
orgs:
  acme:
    repos:
      api:
        env:
          - { src: .env, dst: .env, exception: { reason: "契約で 1Password への保管が不可", approved: "2026-11-29 me", expires: "2099-12-31" } }
          - { dst: .env.op, from: op, template: env/api.env.tpl, deliver: run }
      ml-pipeline: { data: [data/raw, models] }
  labs:
    repos:
      api: {}
people: { tanaka: { github: tanaka-gh } }
toolchain: { node: "24", php: "8.3" }
EOF
if ws case sync >/dev/null 2>&1; then ng "org 間の重複名を検出"; else ok "org 間の重複名を検出"; fi
sed -i 's/      api: {}/      api: { alias: labs-api }/' "$WS_ROOT/case/case.yaml"
chk "case sync (複数 org のミラー)" ws case sync
chk "mirror acme/api" test -d "$WS_ROOT/mirrors/acme/api.git"
chk "mirror labs/api (alias)" test -d "$WS_ROOT/mirrors/labs/api.git"

# ---- ツールチェーン / docker ----
chk "case.yaml toolchain → ~/work/mise.toml" bash -c "grep -qx '\"node\" = \"24\"' '$WS_ROOT/mise.toml' && grep -qx '\"php\" = \"8.3\"' '$WS_ROOT/mise.toml'"
chk "既定ツールチェーンは node=lts / ruby 4.0" bash -c "grep -q '^node   = \"lts\"' '$FW/toolchain/mise.toml' && grep -q '^ruby   = \"4.0\"' '$FW/toolchain/mise.toml'"
chk "mise 既定設定は framework へのリンク" test "$(readlink "$HOME/.config/mise/config.toml")" = "$FW/toolchain/mise.toml"
export WSDECK_DOCKER_LOCK="$T/docker.lock"; echo "case-other 2026-11-29" > "$WSDECK_DOCKER_LOCK"
if [ "$WS_OS" = mac ]; then   # macOS の Docker は VM の中。rootless / rootful の切替は行わず案内だけ
  chk "macOS: ws docker rootful は切り替えず案内する" bash -c "ws docker rootful 2>&1 | grep -q 'Docker Desktop'"
elif WSL_DISTRO_NAME=case-demo ws docker rootful >/dev/null 2>&1; then ng "rootful docker は他ディストリ使用中なら拒否"; else ok "rootful docker は他ディストリ使用中なら拒否"; fi
rm -f -- "$WSDECK_DOCKER_LOCK"

# ---- アカウント分離 ----
chk "案件 vault は個人アカウントで作成" grep -q "GH_TOKEN=$TOK_P repo create me/case-demo" "$FAKE/gh-token.log"
chk "owner 対応表: acme→case" test "$(jq -r '.owners.acme' "$WS_ROOT/state/accounts.json")" = case
chk "owner 対応表: me→personal" test "$(jq -r '.owners.me' "$WS_ROOT/state/accounts.json")" = personal
chk "credential: acme/api → 案件アカウント" bash -c "printf 'protocol=https\nhost=%s\npath=acme/api.git\n\n' '$FAKE/gh' | '$FW/bin/ws-git-credential' get | grep -qx 'username=acme-me'"
chk "credential: me/worklog → 個人アカウント" bash -c "printf 'protocol=https\nhost=%s\npath=me/worklog.git\n\n' '$FAKE/gh' | '$FW/bin/ws-git-credential' get | grep -qx 'password=$TOK_P'"
chk "credential: 未知の owner には認証情報を返さない (quit=1 だけ)" bash -c "test \"\$(printf 'protocol=https\nhost=%s\npath=evil/x.git\n\n' '$FAKE/gh' | '$FW/bin/ws-git-credential' get 2>/dev/null)\" = quit=1"
chk "ミラーの作者 = 案件 email" test "$(git -C "$WS_ROOT/mirrors/acme/api.git" config user.email)" = me@acme.example
chk "vault の作者 = 個人 email" test "$(git -C "$WS_ROOT/case" config user.email)" = me@personal.example
if ws gh auto pr list -R evil/x >/dev/null 2>&1; then ng "ws gh auto は未知 owner を拒否"; else ok "ws gh auto は未知 owner を拒否"; fi

# ---- owner の重複 (ツール側と案件側) は止める ----
cp "$WS_ROOT/case/case.yaml" "$T/case.bak"; sed -i '/^orgs:/a\  me:\n    repos:\n      x: {}' "$WS_ROOT/case/case.yaml"
chk "(前提) 重複テスト用 YAML が正しい" bash -c "yq '.orgs.me' '$WS_ROOT/case/case.yaml' | grep -q repos"
if ws accounts sync > "$T/dup.log" 2>&1; then ng "owner の二重割り当てを検出"; elif grep -q "両方にあります: me" "$T/dup.log"; then ok "owner の二重割り当てを検出"; else ng "owner の二重割り当て (別の理由で失敗)"; cat "$T/dup.log"; fi
cp "$T/case.bak" "$WS_ROOT/case/case.yaml"; ws accounts sync >/dev/null

# ---- org の全リポ (all: true): ws case sync の時点の一覧に追従 ----
touch "$FAKE/gh/labs/old.git/ARCHIVED"
cp "$WS_ROOT/case/case.yaml" "$T/case.bak"; sed -i 's/^  labs:$/  labs:\n    all: true/' "$WS_ROOT/case/case.yaml"
chk "all: true: case sync" ws case sync
ws case status > "$T/status-all.log" 2>&1
chk "all: true: org の全リポが入る" grep -q $'\tlabs/extra\t' "$T/status-all.log"
chk "all: true: アーカイブ済みは入らない" bash -c "! grep -q 'labs/old' '$T/status-all.log'"
chk "all: true: 列挙したリポは設定 (alias) ごと優先し、二重に入らない" bash -c "grep -q '^  labs-api' '$T/status-all.log' && test \"\$(grep -c 'labs/api' '$T/status-all.log')\" = 1"
chk "all: true: ミラーは使うまで作らない" test ! -d "$WS_ROOT/mirrors/labs/extra.git"
id_all=$(ws q allrepos --type chore --repos extra 2>/dev/null)
chk "all: true: ws add で初めてミラーを作る" bash -c "test -d '$WS_ROOT/mirrors/labs/extra.git' && test -e '$WS_ROOT/tasks/$id_all/extra/.git'"
ws delete "$id_all" --force --yes >/dev/null 2>&1 || true
sed -i 's/^    all: true$/    all: true\n    exclude: [extra]/' "$WS_ROOT/case/case.yaml"; ws case sync >/dev/null 2>&1
chk "all: true: exclude で除外" bash -c "! ws case status 2>/dev/null | grep -q 'labs/extra'"
cp "$T/case.bak" "$WS_ROOT/case/case.yaml"; ws case sync >/dev/null 2>&1

# ---- 個人アカウントのリポを案件にする (案件のアカウント = 個人アカウント) ----
sed -i 's/login: acme-me/login: me/; /^orgs:/a\  me:\n    all: true' "$WS_ROOT/case/case.yaml"
chk "個人の案件: 個人の owner を案件に書ける" ws accounts sync
chk "個人の案件: その owner は personal のまま" test "$(jq -r '.owners.me' "$WS_ROOT/state/accounts.json")" = personal
chk "個人の案件: 案件 org は case のまま" test "$(jq -r '.owners.acme' "$WS_ROOT/state/accounts.json")" = case
ws case sync >/dev/null 2>&1; ws case status > "$T/status-me.log" 2>&1
chk "個人の案件: 自分のリポが入る" grep -q $'\tme/mytool\t' "$T/status-me.log"
chk "個人の案件: ツール用リポ・案件 vault は入らない" bash -c "! grep -qE \$'\tme/(worklog|case-demo|wsdeck-private)\t' '$T/status-me.log'"
cp "$T/case.bak" "$WS_ROOT/case/case.yaml"; ws accounts sync >/dev/null; ws case sync >/dev/null 2>&1

# ---- tasks ----
mkdir -p "$WS_ROOT/secrets/api"; echo "SECRET=1" > "$WS_ROOT/secrets/api/.env.enc"
if ws q notype >/dev/null 2>&1; then ng "q: --type が無ければ止める"; else ok "q: --type が無ければ止める"; fi
if ws q badtype --type feature >/dev/null 2>&1; then ng "q: 知らない type は止める"; else ok "q: 知らない type は止める"; fi
id=$(ws q smoke --type feat --repos api,ml-pipeline 2>/dev/null)
chk "q: ブランチは <type>/<タスクID>" test "$(git -C "$WS_ROOT/tasks/$id/api" branch --show-current)" = "feat/$id"
chk "q: ワーカー向け CLAUDE.md にブランチ名" grep -q "feat/$id" "$WS_ROOT/tasks/$id/CLAUDE.md"
chk "quick タスク作成" test -f "$WS_ROOT/case/tasks/$id/task.json"
chk ".env 配布 (600)" test "$(stat -c %a "$WS_ROOT/tasks/$id/api/.env")" = 600
chk "データはリンク" test -L "$WS_ROOT/tasks/$id/ml-pipeline/data/raw"
chk "データは git に出ない" test -z "$(git -C "$WS_ROOT/tasks/$id/ml-pipeline" status --porcelain)"
chk "レーン追加 (同一リポ並行)" ws add "$id" api@b
chk "Issue タスク (org/repo#N)" ws new acme/api#7 --type fix
chk "Issue 参照は案件アカウント" grep -q "GH_TOKEN=$TOK_C issue view" "$FAKE/gh-token.log"
# 素の gh (シム) と git の credential helper も owner でアカウントを選ぶ
(cd "$WS_ROOT/tasks/$id/api" && "$FW/bin/gh" issue view 3 >/dev/null 2>&1); chk "gh シム: 案件リポでは案件アカウント" bash -c "tail -1 '$FAKE/gh-token.log' | grep -q 'GH_TOKEN=$TOK_C issue view'"
(cd "$WS_ROOT/case" && "$FW/bin/gh" issue view 4 >/dev/null 2>&1); chk "gh シム: 案件 vault では個人アカウント" bash -c "tail -1 '$FAKE/gh-token.log' | grep -q 'GH_TOKEN=$TOK_P issue view'"
if "$FW/bin/gh" issue view 1 -R evil/x >/dev/null 2>&1; then ng "gh シム: 未知 owner を拒否"; else ok "gh シム: 未知 owner を拒否"; fi
chk "credential helper: acme → 案件トークン" bash -c "printf 'protocol=https\nhost=%s\npath=acme/api.git\n\n' '$FAKE/gh' | ws-git-credential get | grep -qx 'password=$TOK_C'"
# git が IDE・cron・エージェントから呼ぶ credential helper は mise を有効にしていない PATH で動く。yq は mise の shims にだけある想定
mkdir -p "$HOME/.local/share/mise/shims"; ln -sf "$(command -v yq)" "$HOME/.local/share/mise/shims/yq"
# yq だけを除いた PATH を作る (GitHub の Ubuntu ランナーは /usr/bin/yq が入っているので、ディレクトリごと外すと jq なども消える)
# (/bin は /usr/bin へのリンクで同じ名前が 2 度来る。ランナーにはリンク先の無いリンクもあり、-e だけだと ln が失敗して set -e で止まる)
mkdir -p "$T/noyq"; for f in /usr/bin/* /bin/*; do n=$(basename "$f"); [ "$n" = yq ] && continue
  [ -e "$T/noyq/$n" ] || [ -L "$T/noyq/$n" ] || ln -s "$f" "$T/noyq/$n" 2>/dev/null || true; done
nopath="$FW/bin:$T/bin:$T/noyq"
chk "credential helper: mise を有効にしていない PATH でも動く" bash -c "printf 'protocol=https\nhost=%s\npath=acme/api.git\n\n' '$FAKE/gh' | PATH='$nopath' '$FW/bin/ws-git-credential' get | grep -qx 'password=$TOK_C'"
chk "credential helper: 未知 owner はプロンプトを出させずに止める (quit=1)" bash -c "printf 'protocol=https\nhost=%s\npath=evil/x.git\n\n' '$FAKE/gh' | ws-git-credential get 2>/dev/null | grep -qx 'quit=1'"
chk "credential helper: トークンを取れなければ止める (quit=1)" bash -c "printf 'protocol=https\nhost=%s\npath=acme/api.git\n\n' '$FAKE/gh' | PATH='$T/noyq:$T/bin' WS_ROOT='$WS_ROOT' '$FW/bin/ws-git-credential' get 2>/dev/null | grep -qx 'quit=1'"
chk "credential helper: 未知 owner には返さない" bash -c "! printf 'protocol=https\nhost=%s\npath=evil/x.git\n\n' '$FAKE/gh' | ws-git-credential get 2>/dev/null | grep -q password"
if [ "$BACKEND" = op ]; then
  chk "gh の保存トークンを一度も使っていない" test ! -e "$FAKE/gh-noauth.log"
  n1=$(grep -c '^op read' "$FAKE/op.log"); ws _token case >/dev/null; ws _token case >/dev/null; n2=$(grep -c '^op read' "$FAKE/op.log")
  chk "RAM キャッシュで 1Password への問い合わせを抑える" test "$n1" = "$n2"
  ws secrets lock >/dev/null 2>&1; ws _token case >/dev/null; chk "lock でキャッシュを破棄" test "$(grep -c '^op read' "$FAKE/op.log")" -gt "$n2"
  n3=$(grep -c '^op read' "$FAKE/op.log"); ws secrets refresh >/dev/null 2>&1; ws _token case >/dev/null; chk "refresh でキャッシュを破棄" test "$(grep -c '^op read' "$FAKE/op.log")" -gt "$n3"
  # .env: 1Password 参照のテンプレ → ws run で環境変数に注入 (ファイルは書かない)
  mkdir -p "$FAKE/op/wsdeck-case-demo/api-env" "$WS_ROOT/case/env"; printf 'p@ss$word`x`' > "$FAKE/op/wsdeck-case-demo/api-env/DB_PASSWORD"
  printf 'DB_HOST=localhost\nDB_PASSWORD={{ op://wsdeck-case-demo/api-env/DB_PASSWORD }}\n' > "$WS_ROOT/case/env/api.env.tpl"
  out=$(cd "$WS_ROOT/tasks/$id/api" && ws run -- bash -c 'printf %s "$DB_PASSWORD"')
  chk "ws run: 1Password の値を注入 (展開・実行しない)" test "$out" = 'p@ss$word`x`'
  chk "ws run: 平文ファイルを作らない" test ! -e "$WS_ROOT/tasks/$id/api/.env.op"
  chk "例外申告つきの sops は平文で配布" test -f "$WS_ROOT/tasks/$id/api/.env"
  chk "audit: 例外を列挙" bash -c "ws secrets audit | grep -q 'EXC   api:.env'"
  # 期限切れの例外は配布をやめ、配布済みの平文を消す
  sed -i 's/expires: "2099-12-31"/expires: "2020-01-01"/' "$WS_ROOT/case/case.yaml"
  ws env sync >/dev/null 2>&1
  chk "期限切れの例外: 平文を削除" test ! -e "$WS_ROOT/tasks/$id/api/.env"
  if ws secrets audit >/dev/null 2>&1; then ng "audit: 期限切れを NG"; else ok "audit: 期限切れを NG"; fi
  # 名前付きパイプ: 読むたびに 1Password から (ディスクには書かない)
  sed -i 's/expires: "2020-01-01"/expires: "2099-12-31"/; s/deliver: run }/deliver: fifo }/' "$WS_ROOT/case/case.yaml"
  ws env sync >/dev/null 2>&1
  chk "fifo: .env.op は名前付きパイプ" test -p "$WS_ROOT/tasks/$id/api/.env.op"
  chk "fifo: 読むと値が出る" bash -c "timeout 10 cat '$WS_ROOT/tasks/$id/api/.env.op' | grep -q 'DB_HOST=localhost'"
  chk "fifo: 2 回目も読める" bash -c "timeout 10 cat '$WS_ROOT/tasks/$id/api/.env.op' | grep -q 'DB_PASSWORD='"
  ws env serve stop >/dev/null 2>&1; sleep 0.5
  chk "fifo: stop で配り手が残らない" bash -c "! pgrep -f '[_]env-render .*$T' >/dev/null"
  chk "fifo: stop でパイプも消す" test ! -e "$WS_ROOT/tasks/$id/api/.env.op"
  sed -i 's/deliver: fifo }/deliver: run }/' "$WS_ROOT/case/case.yaml"; rm -f "$WS_ROOT/tasks/$id/api/.env.op"
  mkdir -p "$HOME/.ssh"; printf -- '-----BEGIN OPENSSH PRIVATE KEY-----\nx\n' > "$HOME/.ssh/id_ed25519"
  if ws secrets audit >/dev/null 2>&1; then ng "audit: ローカルの SSH 秘密鍵を NG"; else ok "audit: ローカルの SSH 秘密鍵を NG"; fi
  rm -f "$HOME/.ssh/id_ed25519"
  chk "audit: 問題なければ ok" ws secrets audit
  # SSH 署名: 公開鍵だけを 1Password から取り、署名は 1Password (op-ssh-sign) に任せる
  mkdir -p "$FAKE/op/wsdeck-case-demo/github-case-ssh"; printf 'ssh-ed25519 AAAAfake acme' > "$FAKE/op/wsdeck-case-demo/github-case-ssh/public key"
  cp "$WSDECK_CONFIG" "$T/cfg.bak"; printf '  ssh: { signing: true, sign_program: /fake/op-ssh-sign-wsl.exe }\n' >> "$WSDECK_CONFIG"
  ws mirror api >/dev/null 2>&1
  chk "署名: 案件リポは案件の SSH 鍵 (公開鍵のみ) で署名" bash -c "test \"\$(git -C '$WS_ROOT/mirrors/acme/api.git' config user.signingkey)\" = 'key::ssh-ed25519 AAAAfake acme' && test \"\$(git -C '$WS_ROOT/mirrors/acme/api.git' config gpg.ssh.program)\" = /fake/op-ssh-sign-wsl.exe"
  for k in gpg.format user.signingkey gpg.ssh.program commit.gpgsign; do git -C "$WS_ROOT/mirrors/acme/api.git" config --unset "$k" || true; done
  cp "$T/cfg.bak" "$WSDECK_CONFIG"
fi
# 偽 agmsg (v1.9.2 に合わせる): team.sh はチームが無いと --json でも素のテキストを stdout に出して 1 で終わる。
# join.sh <team> <agent> <type> <project> は呼ばれた引数を記録する。agmsg 自身は AGMSG_TEAM を読まない
AG="$HOME/.agents/skills/agmsg/scripts"; mkdir -p "$AG"
printf '#!/usr/bin/env bash\nf="$FAKE/agmsg-team-$1.json"; [ -f "$f" ] || { echo "Team not found: $1"; exit 1; }; cat "$f"\n' > "$AG/team.sh"
printf '#!/usr/bin/env bash\necho "messages of $2"\n' > "$AG/history.sh"
printf '#!/usr/bin/env bash\necho "$1 $2 $3 $4 storage=${AGMSG_STORAGE_PATH:-}" >> "$FAKE/agmsg-join.log"\n' > "$AG/join.sh"; chmod +x "$AG"/*.sh
mkdir -p "$AG/internal"; printf '#!/usr/bin/env bash\nd="${AGMSG_STORAGE_PATH:-$(dirname "$0")/../../db}"; mkdir -p "$d" && : > "$d/messages.db"\n' > "$AG/internal/init-db.sh"
chk "herdr ペイン起動" ws pane "$id" labs-api
chk "pane: 起動前にエージェントをチーム work に登録 (claude-code)" grep -qx "work $id-labs-api claude-code $WS_ROOT/tasks/$id/labs-api storage=$AGS" "$FAKE/agmsg-join.log"
chk "pane: Claude Code には登録済みの名前で actas を渡す" grep -q "actas $id-labs-api" "$FAKE/herdr.log"
chk "pane: herdr の workspace 名に案件名を前置きする (spaces 一覧で案件を見分ける)" grep -q "workspace create --cwd $WS_ROOT/tasks/$id --label demo-$id\$" "$FAKE/herdr.log"
n_split=$(grep -c 'pane split' "$FAKE/herdr.log" || true)
chk "pane: 空の --prompt は起動せずに止まる" bash -c "! ws pane '$id' labs-api@empty --prompt '  '"
chk "pane: 空の --prompt ではペインを開かない" test "$(grep -c 'pane split' "$FAKE/herdr.log" || true)" = "$n_split"
# 閉じたペインの行が .herdr に残っていても、生きているペインから分割する (pane_not_found にならない)
echo "w1:p9 gone" >> "$WS_ROOT/tasks/$id/.herdr"; echo w1:p1 > "$FAKE/herdr-live"
chk "pane: 閉じたペインが記録に残っていても起動できる" ws pane "$id" labs-api@x
chk "pane: 生きているペインから分割" bash -c "grep 'pane split' '$FAKE/herdr.log' | tail -1 | grep -q 'split w1:p1 '"
chk "pane: 閉じたペインの行を記録から消す" bash -c "! grep -q '^w1:p9' '$WS_ROOT/tasks/$id/.herdr'"
rm -f "$FAKE/herdr-live"
chk "hq ペイン起動" ws hq
chk "hq: 起動前に agmsg の保存ファイルを用意" test -f "${AGS:-$AG/../db}/messages.db"
chk "hq: 起動前に hq をチーム work に登録" grep -qx "work hq claude-code $WS_ROOT/hq storage=$AGS" "$FAKE/agmsg-join.log"
chk "hq: herdr の workspace 名は <案件名>-hq" grep -q "workspace create --cwd $WS_ROOT/hq --label demo-hq\$" "$FAKE/herdr.log"
: > "$FAKE/herdr.log"; ws hq >/dev/null
chk "hq: 既存の workspace も案件名つきの名前に付け直す" grep -qx "herdr workspace rename w1 demo-hq" "$FAKE/herdr.log"
chk "hq: WS_CASE が無ければ前置きしない (agmsg spawn の端末テンプレートとして直接呼ぶ場合)" bash -c "rm -f '$WS_ROOT/hq/.herdr'; : > '$FAKE/herdr.log'; env -u WS_CASE ws-herdr-pane hq -- true >/dev/null && grep -q 'workspace create --cwd $WS_ROOT/hq --label hq\$' '$FAKE/herdr.log' && ! grep -q 'workspace rename' '$FAKE/herdr.log'"
# ws reseat: agmsgd が届けられない席 (messaging_socket_missing) にだけ actas を打ち込む。自分の席と終了した席は除く
printf '#!/usr/bin/env bash\ncat <<X\nagmsgd is running (gen 1, version v1.9.5)\nClaude Code work/hq: last daemon observation: unaddressable (messaging_socket_missing)\nClaude Code work/w-a: last daemon observation: unaddressable (messaging_socket_missing)\nClaude Code work/w-b: last daemon observation: unaddressable (session_ended)\nClaude Code work/w-c: last daemon observation: addressable\nX\n' > "$AG/agmsg"
printf '#!/usr/bin/env bash\nf=; while [ $# -gt 0 ]; do [ "$1" = --body-file ] && f=$2; shift; done; echo "$(cat "$f")" >> "$FAKE/agmsg-poke.log"\n' > "$AG/poke.sh"; chmod +x "$AG"/agmsg "$AG"/poke.sh
chk "reseat: 届かない席を一覧" bash -c "WS_AGENT=hq '$FW/bin/ws' reseat | grep -qx '届かない: work/w-a'"
WS_AGENT=hq ws reseat --fix >/dev/null
chk "reseat --fix: 届かない席に actas" grep -qx "/agmsg actas w-a" "$FAKE/agmsg-poke.log"
chk "reseat --fix: 自分の席・終了した席には打ち込まない" bash -c "! grep -qE 'actas (hq|w-b|w-c)\$' '$FAKE/agmsg-poke.log'"
echo hello > "$WS_ROOT/data/ml-pipeline/data/raw/x.csv"
WS_AGENT=t ws log "$id" "テスト: やり直しが発生" >/dev/null
chk "digest" bash -c "'$FW/bin/ws' digest | grep -q '$id'"

# ---- backup / restore ----
chk "backup all" ws backup all
chk "kind=data のスナップショット" bash -c "restic snapshots --tag kind=data,case=demo --json | jq -e 'length>0'"
rm -f -- "$WS_ROOT/data/ml-pipeline/data/raw/x.csv"
chk "restore data --apply" ws restore data --apply
chk "復元されたデータ" grep -q hello "$WS_ROOT/data/ml-pipeline/data/raw/x.csv"

# ---- close 安全装置 ----
(cd "$WS_ROOT/tasks/$id/api" && echo z >> README.md && git commit -qam wip)
chk "worktree のコミット作者 = 案件" test "$(git -C "$WS_ROOT/tasks/$id/api" log -1 --format=%ae)" = me@acme.example
if ws close "$id" >/dev/null 2>&1; then ng "未push で close が止まる"; else ok "未push で close が止まる"; fi
idz=$(ws q agmsg-none --type chore 2>/dev/null)
ws close "$idz" > "$T/close0.log" 2>&1 && ok "close (agmsg のチームがまだ無い)" || ng "close (agmsg のチームがまだ無い)"
chk "close: チームが無くても jq のエラーを出さない" bash -c "! grep -q 'parse error' '$T/close0.log'"
printf '[{"agent_id":"%s-labs-api","state":"idle"},{"agent_id":"other-x"}]\n' "$id" > "$FAKE/agmsg-team-work.json"
ws close "$id" --force > "$T/close.log" 2>&1 && ok "close --force" || { ng "close --force"; tail -5 "$T/close.log"; }
chk "close: このタスクのエージェントの会話を退避" bash -c "grep -qx '## $id-labs-api' '$WS_ROOT/case/tasks/$id/logs/agmsg.md' && grep -q 'messages of $id-labs-api' '$WS_ROOT/case/tasks/$id/logs/agmsg.md' && ! grep -q other-x '$WS_ROOT/case/tasks/$id/logs/agmsg.md'"
rm -f "$FAKE/agmsg-team-work.json"
chk "記録は残る" test -f "$WS_ROOT/case/tasks/$id/journal.md"
chk "作業ツリーは消える" test ! -e "$WS_ROOT/tasks/$id"

# ---- eod / kaizen ----
printf '\n## 2000-01-01\n\n- 09:00 [human] 古い日の差し戻し-oldday\n' >> "$WS_ROOT/case/tasks/$id/journal.md"
chk "eod --no-llm" ws eod --no-llm
chk "kaizen evidence: 介入の兆候は対象日だけ (過去の日の差し戻しを拾わない)" bash -c "! grep -q 'oldday' '$WS_ROOT/state/eod/$(date +%F)/kaizen-evidence.md'"
chk "kaizen evidence" bash -c "grep -q 'やり直し' '$WS_ROOT/state/eod/$(date +%F)/kaizen-evidence.md'"
chk "イベントログ" test -s "$WS_ROOT/state/events.jsonl"
chk "Home.md 生成" test -f "$WS_ROOT/case/Home.md"

# ---- handoff: 端末 A → 端末 B ----
HO_ID=$(ws q handoff-demo --type chore --repos api,ml-pipeline 2>/dev/null)
wtA="$WS_ROOT/tasks/$HO_ID/api"
(cd "$wtA" && echo committed >> README.md && git commit -qam "local commit" && echo uncommitted >> README.md && echo new > newfile.txt)
echo data-a > "$WS_ROOT/data/ml-pipeline/data/raw/a.csv"
echo "api claude" > "$WS_ROOT/tasks/$HO_ID/.panes"
mkdir -p "$HOME/.claude/projects/-h-work-tasks-$HO_ID-api"; echo '{"turn":1}' > "$HOME/.claude/projects/-h-work-tasks-$HO_ID-api/s.jsonl"
ws handoff push > "$T/push.log" 2>&1 && ok "handoff push (A)" || { ng "handoff push (A)"; tail -5 "$T/push.log"; }
HID=$(tail -1 "$T/push.log")
chk "ロックは released" test "$(jq -r .status "$WS_ROOT/case/.handoff/lock.json")" = released
chk "pending に記録" test -f "$WS_ROOT/case/.handoff/pending/$HID.json"
chk "A の作業ツリーは片付け済み" test ! -e "$wtA"
chk "案件リポに WIP を push していない" bash -c "! git -C '$FAKE/gh/acme/api.git' branch -a | grep -q handoff-demo"
if ws q blocked --type chore >/dev/null 2>&1; then ng "引き継ぎ待ちの間は新規作業を止める"; else ok "引き継ぎ待ちの間は新規作業を止める"; fi
HOME_A=$HOME; ROOT_A=$WS_ROOT; KEY_A=$SOPS_AGE_KEY_FILE
dev_a() { export HOME=$HOME_A WS_ROOT=$ROOT_A WSDECK_DEVICE=dev-a SOPS_AGE_KEY_FILE=$KEY_A XDG_RUNTIME_DIR=$T/run-a; }
dev_b() { export HOME=$T/homeB WS_ROOT=$T/homeB/work WSDECK_DEVICE=dev-b SOPS_AGE_KEY_FILE=$T/keysB.txt XDG_RUNTIME_DIR=$T/run-b; }
dev_b; mkdir -p "$HOME"; git_globals; git config --global url."$FAKE/gh/".insteadOf "https://$FAKE/gh/"
"$FW/install.sh" >/dev/null
ws case join demo > "$T/join.log" 2>&1 && ok "case join (B が参加)" || { ng "case join"; tail -5 "$T/join.log"; }
chk "B の鍵を宛先に登録" grep -q dev-b "$WS_ROOT/case/.handoff/recipients"
ws handoff pull > "$T/pull.log" 2>&1 && ok "handoff pull (B)" || { ng "handoff pull (B)"; tail -8 "$T/pull.log"; }
wtB="$WS_ROOT/tasks/$HO_ID/api"
chk "未 push の commit を引き継ぐ" bash -c "git -C '$wtB' log -1 --format=%s | grep -qx 'local commit'"
chk "未 commit の変更は未 commit のまま" bash -c "git -C '$wtB' status --porcelain | grep -q '^ M README.md'"
chk "未追跡ファイルも引き継ぐ" bash -c "git -C '$wtB' status --porcelain | grep -q '^?? newfile.txt'"
chk "B のコミット作者 = 案件" test "$(git -C "$wtB" config user.email)" = me@acme.example
chk "データを引き継ぐ" grep -q data-a "$WS_ROOT/data/ml-pipeline/data/raw/a.csv"
chk "会話履歴を引き継ぐ" test -f "$HOME/.claude/projects/-h-work-tasks-$HO_ID-api/s.jsonl"
chk "ロックは B が active" bash -c "jq -e '.status==\"active\" and .device==\"dev-b\"' '$WS_ROOT/case/.handoff/lock.json' >/dev/null"
chk "pane を会話の続きで再起動" grep -q "claude --continue" "$FAKE/herdr.log"
dev_a; git -C "$WS_ROOT/case" pull -q --rebase 2>/dev/null || true
if ws backup >/dev/null 2>&1; then ng "B が作業中は A のバックアップを拒否"; else ok "B が作業中は A のバックアップを拒否"; fi
if ws handoff pull >/dev/null 2>&1; then ng "B が作業中は A の pull を拒否"; else ok "B が作業中は A の pull を拒否"; fi

# ---- handoff の掃除 ----
dev_b
ws handoff push > "$T/push2.log" 2>&1 && ok "handoff push (B)" || { ng "handoff push (B)"; tail -5 "$T/push2.log"; }
HID2=$(tail -1 "$T/push2.log")
dev_a; ws handoff pull --no-panes > "$T/pull2.log" 2>&1 && ok "handoff pull (A に戻す)" || { ng "handoff pull (A)"; tail -5 "$T/pull2.log"; }
chk "A に B の作業が戻る" bash -c "git -C '$WS_ROOT/tasks/$HO_ID/api' status --porcelain | grep -q '^ M README.md'"
# 置き去りの pending を作る (例: 誰かが push した後、別端末が takeover した)
cp "$WS_ROOT/case/.handoff/done/$HID2.json" "$WS_ROOT/case/.handoff/pending/20200101-000000-dev-x.json"
mkdir -p "$WS_ROOT/state/handoff/20200101-000000-dev-x"
ws handoff status > "$T/status.log" 2>&1; chk "status に未 pull の handoff" grep -q 20200101-000000-dev-x "$T/status.log"
ws handoff gc --older-than 0 --yes > "$T/gc.log" 2>&1 && ok "handoff gc" || { ng "handoff gc"; tail -5 "$T/gc.log"; }
chk "置き去り pending を除去" test ! -f "$WS_ROOT/case/.handoff/pending/20200101-000000-dev-x.json"
chk "置き去りの素材を除去" test ! -d "$WS_ROOT/state/handoff/20200101-000000-dev-x"
chk "pull 済みの素材を除去" test ! -d "$WS_ROOT/state/handoff/$HID"
chk "R2 の handoff スナップショットを削除" bash -c "restic snapshots --tag handoff=$HID --json | jq -e 'length==0'"
chk "gc の記録" grep -q "gc pending 20200101-000000-dev-x" "$WS_ROOT/case/.handoff/gc.log"
ws delete "$HO_ID" --force --yes >/dev/null 2>&1 || true

# ---- case end = 契約終了に伴う完全削除 ----
ws delete api-7 --force --yes >/dev/null 2>&1 || true
# worklog に案件の日報と、別案件の日報を置く (別案件は残ること)
mkdir -p "$WS_ROOT/worklog/cases/demo/daily" "$WS_ROOT/worklog/cases/other/daily"
echo "demo の日報 (機密)" > "$WS_ROOT/worklog/cases/demo/daily/2026-11-29.md"
echo "other の日報" > "$WS_ROOT/worklog/cases/other/daily/2026-11-29.md"
ws sync >/dev/null 2>&1
chk "(前提) 案件の日報が worklog の履歴に入っている" test -n "$(git -C "$WS_ROOT/worklog" log --all --oneline -- cases/demo)"
if ws case end --yes > "$T/end0.log" 2>&1; then ng "未退出の端末があれば終了できない"; else ok "未退出の端末があれば終了できない"; fi
chk "(理由は dev-b 未退出)" grep -q "dev-b" "$T/end0.log"
dev_b; ws case leave --yes > "$T/leave.log" 2>&1 && ok "case leave (B)" || { ng "case leave"; tail -3 "$T/leave.log"; }
dev_a; export WSDECK_REPORT_DIR="$T/reports"
ws case end --dry-run > "$T/dry.log" 2>&1 || true; chk "dry-run は棚卸しのみ" bash -c "grep -q 'R2:' '$T/dry.log' && test -d '$FAKE/gh/me/case-demo.git'"
ws case end --yes > "$T/end.log" 2>&1 && ok "case end (完全削除)" || { ng "case end"; tail -8 "$T/end.log"; }
chk "GitHub の案件 vault を削除" test ! -d "$FAKE/gh/me/case-demo.git"
chk "vault 削除は個人アカウント" grep -q "GH_TOKEN=$TOK_DEL repo delete" "$FAKE/gh-token.log"
if [ "$BACKEND" = op ]; then
  chk "1Password の案件 vault を削除" test ! -e "$FAKE/op/wsdeck-case-demo"
  chk "個人の 1Password 項目は残す" test -f "$FAKE/op/wsdeck/github-personal/token"
  chk "報告書に 1Password の削除" grep -q '1Password' "$T"/reports/demo-*.md
fi
chk "R2 のバックアップを削除" test -z "$(ls -A "$FAKE/restic" 2>/dev/null)"
git clone -q --no-local "$FAKE/gh/me/worklog.git" "$T/wl-check"
chk "worklog の全履歴から案件を除去" test -z "$(git -C "$T/wl-check" log --all --oneline -- cases/demo)"
chk "別案件の worklog は残る" test -f "$T/wl-check/cases/other/daily/2026-11-29.md"
chk "worklog に墓標を残さない" test ! -e "$T/wl-check/cases/demo"
chk "削除報告書を作成" bash -c "ls '$T/reports'/demo-*.md >/dev/null && grep -q '90 日' '$T'/reports/demo-*.md"
chk ".ended マーカー" test -f "$WS_ROOT/.ended"
dev_b; ws sync >/dev/null 2>&1 || true
chk "B の古い worklog clone は自動で取り直し" test -z "$(git -C "$WS_ROOT/worklog" log --all --oneline -- cases/demo)"
chk "B に案件の日報ファイルが残らない" test ! -e "$WS_ROOT/worklog/cases/demo"

# ---- Linux / macOS: 1 案件 = 1 フォルダ (lib/platform.sh・bin/wsdeck-host) ----
CR="$HOME/cases"; mkdir -p "$CR/acme-x/case/tasks/t1"
for c in acme-y acme-s acme-n acme-f acme-h acme-o; do mkdir -p "$CR/$c/case"; touch "$CR/$c/.ended"; done
printf '%s\n' 'acme-y running' 'acme-s stopped' 'acme-f running' 'acme-h running' 'other running' > "$FAKE/herdr-sessions"
guess() { (cd "$1" && env -u WS_ROOT -u AGMSG_TEAM -u HERDR_SESSION WS_OS=linux bash -c '. "$0"; echo "${WS_ROOT:-} ${AGMSG_TEAM:-} ${HERDR_SESSION:-}"' "$FW/lib/platform.sh"); }
chk "host: 案件フォルダの中なら WS_ROOT・チーム・session を推定" test "$(guess "$CR/acme-x/case/tasks/t1")" = "$CR/acme-x acme-x acme-x"
chk "host: 案件フォルダの外では推定しない" test "$(guess "$T")" = "  "
chk "host: WSL では推定しない (~/work 固定)" bash -c "cd '$CR/acme-x' && env -u WS_ROOT WS_OS=wsl bash -c '. \"$FW/lib/platform.sh\"; test -z \"\${WS_ROOT:-}\"'"
chk "host: env は案件の環境変数を出す" bash -c "WS_OS=linux wsdeck-host env acme-x | grep -q 'WS_ROOT=$CR/acme-x AGMSG_TEAM=acme-x HERDR_SESSION=acme-x'"
chk "host: ls は案件と終了済みを出す" bash -c "out=\$(WS_OS=linux wsdeck-host ls); grep -q '^acme-x' <<<\"\$out\" && grep -q '^acme-y.*(ended)' <<<\"\$out\""
chk "host: 案件名の形式を検査" bash -c "! WS_OS=linux wsdeck-host new 'Bad_Name' </dev/null"
chk "host: 既存の案件に new しない" bash -c "! WS_OS=linux wsdeck-host new acme-x </dev/null"
chk "host: case end 前の案件は remove しない" bash -c "! echo acme-x | WS_OS=linux wsdeck-host remove acme-x && test -d '$CR/acme-x'"
chk "host: 名前が違えば remove しない" bash -c "! echo nope | WS_OS=linux wsdeck-host remove acme-y && test -d '$CR/acme-y'"
: > "$FAKE/herdr.log"
echo acme-y | WS_OS=linux wsdeck-host remove acme-y >/dev/null 2>"$T/rm.err" || true
chk "host: case end 済みは名前の入力で remove" test ! -e "$CR/acme-y"
chk "host: remove は案件の herdr セッションを stop してから delete" bash -c "test \"\$(grep '^herdr session [sd]' '$FAKE/herdr.log')\" = \"herdr session stop acme-y
herdr session delete acme-y\" && ! grep -q '^acme-y ' '$FAKE/herdr-sessions' && test ! -s '$T/rm.err'"
chk "host: remove は存在しない herdr サブコマンド (session kill) を呼ばない" bash -c "! grep -q 'session kill' '$FAKE/herdr.log'"
: > "$FAKE/herdr.log"; echo acme-s | WS_OS=linux wsdeck-host remove acme-s >/dev/null 2>"$T/rm.err" || true
chk "host: 止まっている herdr セッションは stop せず delete" bash -c "test ! -e '$CR/acme-s' && ! grep -q 'session stop' '$FAKE/herdr.log' && grep -q '^herdr session delete acme-s' '$FAKE/herdr.log' && test ! -s '$T/rm.err'"
: > "$FAKE/herdr.log"; echo acme-n | WS_OS=linux wsdeck-host remove acme-n >/dev/null 2>"$T/rm.err" || true
chk "host: herdr セッションが無いのは正常 (警告なし)" bash -c "test ! -e '$CR/acme-n' && ! grep -q 'session [sd]' '$FAKE/herdr.log' && test ! -s '$T/rm.err'"
touch "$FAKE/herdr-stop-fails"; echo acme-f | WS_OS=linux wsdeck-host remove acme-f >/dev/null 2>"$T/rm.err" || true; rm -f "$FAKE/herdr-stop-fails"
chk "host: herdr の stop が失敗したら警告して削除は続ける" bash -c "test ! -e '$CR/acme-f' && grep -q 'warn: herdr のセッション acme-f を止められません' '$T/rm.err'"
: > "$FAKE/herdr.log"
chk "host: 消そうとしている案件の herdr の中では remove しない" bash -c "out=\$(echo acme-h | HERDR_ENV=1 HERDR_SESSION=acme-h WS_OS=linux wsdeck-host remove acme-h 2>&1) && exit 1; grep -q 'herdr の外のターミナル' <<<\"\$out\" && test -d '$CR/acme-h' && test ! -s '$FAKE/herdr.log'"
chk "host: socket がその案件のセッションでも remove しない" bash -c "! echo acme-h | HERDR_ENV=1 HERDR_SESSION= HERDR_SOCKET_PATH=/x/sessions/acme-h/herdr.sock WS_OS=linux wsdeck-host remove acme-h && test -d '$CR/acme-h'"
echo acme-o | HERDR_ENV=1 HERDR_SESSION=other WS_OS=linux wsdeck-host remove acme-o >/dev/null 2>&1 || true
chk "host: 別の案件の herdr の中からなら remove できる (今のセッションは止めない)" bash -c "test ! -e '$CR/acme-o' && grep -qx 'other running' '$FAKE/herdr-sessions'"
: > "$FAKE/herdr.log"
chk "host: herdr の中で open は herdr を呼ばずに外のターミナルを案内" bash -c "out=\$(HERDR_ENV=1 HERDR_SESSION=other WS_OS=linux wsdeck-host open acme-x 2>&1) && exit 1; grep -q '外のターミナル' <<<\"\$out\" && grep -q 'wsdeck-host open other' <<<\"\$out\" && test ! -s '$FAKE/herdr.log'"
chk "host: 開こうとしている案件の herdr の中ならもう開いていると案内" bash -c "out=\$(HERDR_ENV=1 HERDR_SESSION=acme-x WS_OS=linux wsdeck-host open acme-x 2>&1) && exit 1; grep -q 'もう開いています' <<<\"\$out\" && test ! -s '$FAKE/herdr.log'"
chk "host: herdr の外なら open は案件の session に attach" bash -c "WS_OS=linux wsdeck-host open acme-x </dev/null && grep -q '^herdr session attach acme-x' '$FAKE/herdr.log'"
chk "host: WSL では wsdeck.ps1 を案内して止める" bash -c "! WS_OS=wsl wsdeck-host ls"

# ---- case-firstboot.sh 1c: Linux / macOS は ~/.gitconfig を案件の間で共有する → 2つ目の案件でも失敗せず同じ結果 ----
GH1C="$T/home-1c"; mkdir -p "$GH1C"
g1c() { HOME="$GH1C" bash -c '. "$0"; wsdeck_git_globals github.com "$1"' "$FW/lib/git-globals.sh" "$1"; }
g1c_get() { HOME="$GH1C" git config --global --get-all "$1" | tr '\n' ' '; }
HOME="$GH1C" git config --global user.email stale@example.com
HOME="$GH1C" git config --global --add user.email stale2@example.com
chk "1c: 1回目 (op)" g1c op
chk "1c: 2回目 (op。insteadOf が既に2つある)" g1c op
chk "1c: insteadOf は2つのまま" test "$(g1c_get url.https://github.com/.insteadof)" = "git@github.com: ssh://git@github.com/ "
chk "1c: credential helper は2つのまま" test "$(g1c_get credential.https://github.com.helper)" = " !ws-git-credential "
chk "1c: 複数ある user.email も消す" bash -c "! HOME='$GH1C' git config --global --get-all user.email"
chk "1c: local でもう一度" g1c local

echo; echo "passed=$pass failed=$fail"; [ "$fail" -eq 0 ]
