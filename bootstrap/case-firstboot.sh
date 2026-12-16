#!/usr/bin/env bash
# 案件の初回セットアップ。WSL: 案件ディストリの初回起動 (wsdeck.ps1 case-new / case-join / case-restore から)。
#   Linux / macOS: 案件フォルダ (wsdeck-host new / join / restore から。WS_ROOT=~/cases/<name>、WSDECK_FW_DIR=~/.wsdeck/framework)
#   case-firstboot.sh new <name> | join <name> (進行中の案件に別端末で参加) | restore <name> (端末を失った案件の復旧)
#
# 秘密情報の置き場所 (WSDECK_SECRETS_BACKEND か、起動時の質問で選ぶ):
#   op    … 1Password。GitHub トークン・SSH 鍵・R2 鍵・restic / age 鍵を 1Password にだけ置く (ローカルに生の値なし)
#   local … gh auth login の保存トークン + 端末の age 鍵ファイル (従来)
set -euo pipefail
mode="${1:?new|join|restore}"; name="${2:?name}"
PUB="$HOME/.wsdeck-public"
export PATH="$HOME/.local/bin:$PATH"; eval "$(~/.local/bin/mise activate bash)" 2>/dev/null || true
# shellcheck source=../lib/platform.sh
. "$PUB/lib/platform.sh"            # WS_OS、macOS の GNU コマンド
export BROWSER="$PUB/bin/ws-browser"
WS_ROOT="${WS_ROOT:-$HOME/work}"; export WS_ROOT
FWD="${WSDECK_FW_DIR:-$WS_ROOT/framework}"   # framework の clone 先 (Linux / macOS は全案件で共有し、案件フォルダからリンク)
host="${WSDECK_GH_HOST:-github.com}"
backend="${WSDECK_SECRETS_BACKEND:-}"
if [ -z "$backend" ]; then
  read -r -p "GitHub トークンや鍵を 1Password に置きますか (ローカルに生の値を置かない) [Y/n]: " a
  case "${a:-Y}" in n|N) backend=local;; *) backend=op;; esac
fi
cl=""

echo "== 1. GitHub の認証 (backend: $backend) =="
if [ "$backend" = op ]; then
  case "$WS_OS" in
    wsl) echo "-- 1Password の準備 (Windows 側、初回のみ):"
         echo "   1) winget install AgileBits.1Password.CLI"
         echo "   2) 1Password アプリ > 設定 > 開発者: 「1Password CLI と連携」と「SSH エージェント」を ON、Windows Hello を有効に";;
    mac) echo "-- 1Password の準備 (初回のみ):"
         echo "   1) brew install --cask 1password 1password-cli (bootstrap/host-setup.sh が入れます)"
         echo "   2) 1Password アプリ > 設定 > 開発者: 「1Password CLI と連携」と「SSH エージェント」を ON、Touch ID を有効に";;
    *)   echo "-- 1Password の準備 (初回のみ):"
         echo "   1) 1Password のデスクトップアプリと CLI (bootstrap/host-setup.sh が apt で入れます。snap / flatpak 版は CLI と連携できません)"
         echo "   2) 1Password アプリ > 設定 > セキュリティ: 「システム認証でロック解除」を ON にしてアプリを再起動し、"
         echo "      設定 > 開発者: 「1Password CLI と連携」と「SSH エージェント」を ON (先にシステム認証を ON にしないと選べません)";;
  esac
  cat <<'EOF'
   3) 個人アカウントの PAT (fine-grained 推奨。案件 vault を作るので Administration: write) を
      項目 github-personal (フィールド token) として登録。delete_repo 付きの別 PAT を github-personal-admin に置くと
      案件終了の削除にだけそれを使う (普段のトークンに削除権限を持たせない)
EOF
  "$PUB/bin/ws-op" --which >/dev/null || { echo "1Password CLI が見つかりません。上の 1) の後に再実行してください"; exit 1; }
  # 複数アカウントにサインインしていると --account なしの op は全て失敗する → ここで選び OP_ACCOUNT で渡す (ws-op が WSLENV で転送)
  if [ -z "${OP_ACCOUNT:-}" ]; then
    mapfile -t accts < <("$PUB/bin/ws-op" account list --format json </dev/null 2>/dev/null | jq -r '.[].url')
    if [ "${#accts[@]}" -gt 1 ]; then
      echo "-- 1Password に複数のアカウントがサインインしています。個人用 (wsdeck の秘密を置く) アカウントを選んでください:"
      for i in "${!accts[@]}"; do echo "   $((i+1))) ${accts[$i]}"; done
      read -r -p "番号 [1]: " a; a="${a:-1}"; [[ "$a" =~ ^[0-9]+$ ]] && [ "$a" -ge 1 ] && [ "$a" -le "${#accts[@]}" ] || { echo "番号が不正です"; exit 1; }
      export OP_ACCOUNT="${accts[$((a-1))]}"
      echo "   → $OP_ACCOUNT (private/wsdeck.yaml の secrets.op.account にも同じ値を書いてください)"
    elif [ "${#accts[@]}" -eq 0 ]; then
      echo "1Password のアカウントが見えません。アプリを起動してアンロックし、「1Password CLI と連携」を ON にしてから再実行してください"; exit 1
    fi
  fi
  pref="${WSDECK_OP_PERSONAL_REF:-op://wsdeck/github-personal/token}"
  read -r -p "個人アカウントの PAT の参照 [$pref]: " a; pref="${a:-$pref}"
  echo "(1Password の承認ダイアログが出ます$([ "$WS_OS" = wsl ] && echo ": Windows 側"))"
  WSDECK_BOOT_TOKEN=$("$PUB/bin/ws-op" read --no-newline "$pref") || { echo "1Password から読めません: $pref"; exit 1; }
  export WSDECK_BOOT_TOKEN
  pl=$(GH_TOKEN="$WSDECK_BOOT_TOKEN" gh api user -q .login)
  # gh に平文トークンを残さない: 以前のログインがあれば消す
  for u in $(gh auth status --hostname "$host" 2>/dev/null | sed -n 's/.*account \([^ ]*\).*/\1/p'); do gh auth logout --hostname "$host" --user "$u" >/dev/null 2>&1 || true; done
else
  echo "-- 1a. 個人アカウント (wsdeck-private / テンプレ / worklog / 案件 vault 用)"
  gh auth login --hostname "$host" --web --git-protocol https --scopes "repo,read:org,workflow,delete_repo"
  pl=$(gh api user -q .login)
  echo "-- 1b. 案件アカウント (案件 org のコード・Issue・PR 用)。個人と同じなら n"
  read -r -p "案件アカウントでログインしますか [Y/n]: " a
  if [ "${a:-Y}" != n ] && [ "${a:-Y}" != N ]; then
    gh auth login --hostname "$host" --web --git-protocol https --scopes "repo,read:org,workflow"
  fi
  cl=$(gh api user -q .login)            # login 直後はそのアカウントが active
  [ "$cl" != "$pl" ] || echo "案件アカウント = 個人アカウント ($pl)"
fi

echo "-- 1c. git: owner 別の認証・コミット作者の強制"
git config --global --unset-all "credential.https://$host.helper" 2>/dev/null || true
git config --global "credential.https://$host.helper" ""
git config --global --add "credential.https://$host.helper" "!ws-git-credential"
git config --global "credential.https://$host.useHttpPath" true
git config --global user.useConfigOnly true        # リポ単位の user.email が無いとコミットできない
git config --global --unset user.email 2>/dev/null || true
git config --global --unset user.name 2>/dev/null || true
if [ "$backend" = op ]; then
  # 依存解決 (npm / bundler / composer / cargo の git 依存) が ssh の URL を使っても、owner 別の HTTPS 認証に寄せる
  #   (ssh.exe 経由の鍵選択は「リポ単位の設定」でしか効かず、依存の取得には効かないため)
  git config --global "url.https://$host/.insteadOf" "git@$host:"
  git config --global --add "url.https://$host/.insteadOf" "ssh://git@$host/"
fi
mkdir -p "$WS_ROOT/state"
fw="${WSDECK_FRAMEWORK:-$pl/wsdeck-private}"
read -r -p "framework リポ [$fw]: " a; fw="${a:-$fw}"
# 最小の対応表 (framework を個人アカウントで clone するため)。case.yaml 作成後に ws accounts sync で完成する
jq -n --arg h "$host" --arg pl "$pl" --arg cl "$cl" --arg fo "${fw%%/*}" \
  '{host:$h, personal:$pl, case:$cl, owners:{($pl):"personal", ($fo):"personal"}}' > "$WS_ROOT/state/accounts.json"

echo "== 2. framework ($fw) =="
mkdir -p "$WS_ROOT" "$(dirname "$FWD")"
if [ ! -d "$FWD/.git" ]; then
  if [ "$backend" = op ]; then   # ws がまだ無いので、1Password から読んだトークンをこの clone にだけ渡す (環境変数のみ)
    # shellcheck disable=SC2016
    git -c credential.helper= -c credential.helper='!f(){ [ "$1" = get ] && printf "username=x-access-token\npassword=%s\n" "$WSDECK_BOOT_TOKEN"; }; f' \
      clone -q "https://$host/$fw.git" "$FWD"
  else PATH="$PUB/bin:$PATH" git clone -q "https://$host/$fw.git" "$FWD"; fi
fi
unset WSDECK_BOOT_TOKEN
[ "$FWD" = "$WS_ROOT/framework" ] || ln -sfn "$FWD" "$WS_ROOT/framework"   # Linux / macOS: 共有の framework を案件フォルダから参照
git -C "$WS_ROOT/framework" config user.name  "$(yq -r '.identity.name'  "$WS_ROOT/framework"/private/wsdeck.yaml)"
git -C "$WS_ROOT/framework" config user.email "$(yq -r '.identity.email' "$WS_ROOT/framework"/private/wsdeck.yaml)"
if [ "$backend" = op ] && [ "$(yq -r '.secrets.backend // "local"' "$WS_ROOT/framework"/private/wsdeck.yaml)" != op ]; then
  echo "注意: private/wsdeck.yaml の secrets.backend が op ではありません。設定して kaizen / 手で push してください"; fi
"$WS_ROOT/framework"/install.sh
# shellcheck disable=SC1090,SC1091
source "$WS_ROOT/framework"/shell/ws.sh

echo "== 3. Claude Code / herdr 統合 =="
command -v claude >/dev/null && { claude --version; echo "初回は claude を起動してログインしてください (Claude Code のログイン情報は CLI の仕様でローカルに保存されます)"; } || echo "Claude Code 未導入 (base に入れてください)"
herdr integration install claude >/dev/null 2>&1 || true
command -v codex >/dev/null && herdr integration install codex >/dev/null 2>&1 || true
agmsg daemon enable >/dev/null 2>&1 || true
echo "== 3b. 開発環境: mise ツールチェーン確認 / rootless Docker =="
# host-setup.sh --minimal の端末 (Raspberry Pi の既定) は ws に要るものだけ (PHP / Ruby のソースビルドを避ける)
if [ "$(cat ~/.config/wsdeck/toolchain 2>/dev/null)" = minimal ]; then mise install node yq sops npm:pnpm >/dev/null 2>&1 || echo "mise install に失敗"
else mise install >/dev/null 2>&1 || echo "mise install に失敗 (ws toolchain install で再試行)"; fi
ws docker setup || echo "rootless docker の設定に失敗 (ws docker setup で再試行)"

paste_master() { # local backend のみ: 復旧用マスター age 秘密鍵を一時的に置く
  kf="$HOME/.config/sops/age/keys.txt"; mkdir -p "$(dirname "$kf")"; touch "$kf"; chmod 600 "$kf"
  [ -n "$(grep '^# public key:' "$kf")" ] || { age-keygen 2>/dev/null >> "$kf"; }      # この端末の鍵
  read -r -s -p "master key: " mk; echo; printf '# master (temporary)\n%s\n' "$mk" >> "$kf"; unset mk; }
drop_master() { awk '/^# master \(temporary\)/{skip=2} skip>0{skip--; next} {print}' "$kf" > "$kf.tmp" && mv "$kf.tmp" "$kf"; chmod 600 "$kf"; }
switch_case() { [ "$backend" = local ] && [ -n "$cl" ] && gh auth switch --hostname "$host" --user "$cl" >/dev/null 2>&1 || true; }

if [ "$mode" = join ]; then
  if [ "$backend" = op ]; then echo "== 4. 参加 (鍵は 1Password が同期するので貼り付け不要) =="; ws case join "$name" || echo "参加に失敗"
  else echo "== 4. 復旧用マスター age 秘密鍵を一時的に貼り付け (参加時の鍵登録だけに使い、終わったら消します) =="
    paste_master; ws case join "$name" || echo "参加に失敗"; drop_master; fi
  switch_case; ws accounts status || true
  echo "参加完了。別端末で ws handoff push 済みなら: ws handoff pull"
elif [ "$mode" = new ]; then
  if [ "$backend" = local ]; then
    echo "== 4. R2 鍵 (バックアップ用。Cloudflare で bucket 限定の API トークンを発行) =="
    read -r -p "R2 Access Key ID: " R2_ACCESS_KEY_ID; read -r -s -p "R2 Secret Access Key: " R2_SECRET_ACCESS_KEY; echo
    export R2_ACCESS_KEY_ID R2_SECRET_ACCESS_KEY
  else
    echo "== 4. R2 鍵は 1Password の項目 (既定 op://wsdeck/r2-backup の username / credential) から読みます (初回のみ登録)"
  fi
  echo "== 5. 案件リポをテンプレから作成 =="
  ws case init "$name"
  if [ "$backend" = op ]; then
    echo "== 5b. 案件アカウントの PAT を 1Password に登録 =="
    echo "   1Password アプリで vault wsdeck-case-$name (case.yaml の secrets.op_vault で変更可) に項目 github-case (フィールド token) を作成"
    echo "   (契約元のアカウントで発行。SAML SSO の org なら PAT の SSO 承認も。期限は契約期間に合わせる)"
    read -r -p "登録したら Enter: " _
    cl=$(GH_TOKEN="$(ws _token case)" gh api user -q .login) || { echo "案件の PAT を読めません (ws secrets status)"; exit 1; }
  fi
  echo "== 6. 案件アカウントのコミット作者 =="
  read -r -p "案件でのコミット名 (例: Taro Yamada): " cname
  # 説明文ごと貼り付けると、それがそのまま作者 email になる (実機で発生) → 空白・括弧を含むものは聞き直す
  while :; do read -r -p "案件でのコミット email: " cemail
    [[ "$cemail" =~ ^[^[:space:]@()]+@[^[:space:]@()]+\.[^[:space:]@()]+$ ]] && break
    echo "   email の形式ではありません (空白・括弧を含めず、アドレスだけを入力): $cemail"; done
  yq -i ".github_account.login = \"$cl\" | .github_account.name = \"$cname\" | .github_account.email = \"$cemail\"" "$WS_ROOT/case/case.yaml"
  ws accounts sync >/dev/null
  ws backup init || echo "R2 の初期化に失敗: 鍵を直して ws backup init"
  switch_case
  [ "$backend" = op ] && ws secrets audit || true
  echo "次: $WS_ROOT/case/case.yaml の orgs を編集 → ws case sync → ws accounts status → ws hq"
else
  # restore: 進行中の案件で PC を失ったとき。参加 (join) してロックを奪い、最新の handoff / 日次バックアップから再開する
  if [ "$backend" = local ]; then echo "== 4. 復旧用マスター age 秘密鍵を一時的に貼り付け =="; paste_master; fi
  ws case join "$name" && ws handoff pull --takeover --no-panes
  ws restore data --mirror || echo "データの復元に失敗 (ws restore data --mirror)"
  [ "$backend" = local ] && drop_master
  switch_case; ws accounts status || true
  echo "復旧完了。失った PC は案件の宛先に残っています: 案件終了前に ws case end --force-devices で扱うか、vault の .handoff/left/<PC名> を作成"
  [ "$backend" = op ] && echo "失った PC の 1Password は 1Password.com からその端末のセッションを無効化 (サインアウト) してください"
fi
