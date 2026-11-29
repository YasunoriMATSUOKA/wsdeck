# shellcheck shell=bash
# ~/.zshrc / ~/.bashrc から source する
export WS_ROOT="$HOME/work"
export PATH="$HOME/.local/bin:$PATH"
export AGMSG_STORAGE_PATH="$WS_ROOT/state/agmsg"     # agmsg の messages.db を作業ルート配下に
export AGMSG_TEAM=work
export HERDR_SESSION=work                            # herdr CLI の対象 session (ペイン内では socket が優先)
export SOPS_AGE_KEY_FILE="${SOPS_AGE_KEY_FILE:-$HOME/.config/sops/age/keys.txt}"
# mise: ~/work 配下 (案件リポの .mise.toml / .tool-versions) を信頼済みとして扱う
export MISE_TRUSTED_CONFIG_PATHS="$WS_ROOT"
command -v mise >/dev/null && eval "$(mise activate bash)"
# rootless docker
export DOCKER_HOST="unix://${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/docker.sock"
# Laravel installer (composer global) / Spring Boot CLI (Maven Central 版を入れた場合)
export PATH="$PATH:$HOME/.config/composer/vendor/bin:$HOME/.local/share/spring-boot-cli/bin"
# Testcontainers (Spring Boot / Rails のテスト) を rootless docker で動かす
export TESTCONTAINERS_DOCKER_SOCKET_OVERRIDE="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/docker.sock"
export TESTCONTAINERS_HOST_OVERRIDE=localhost
# .env を名前付きパイプで配る設定 (deliver: fifo) があれば配り手を起動 (WSL の再起動で止まるため)
[ -f "$WS_ROOT/case/case.yaml" ] && grep -q 'deliver: *fifo' "$WS_ROOT/case/case.yaml" 2>/dev/null && { (ws env serve start >/dev/null 2>&1 &) ; }
# 便利関数: タスク/レーンへ cd
wcd() { cd "$(ws path "$@")"; }
# --- WSL ---
if grep -qi microsoft /proc/version 2>/dev/null; then
  # appendWindowsPath=false でも VS Code と Explorer だけは使えるようにする
  # Windows の exe は端末に溜まった入力を読んで捨てる。シェルの起動中に herdr (ws hq / ws pane) が打ち込んだ
  # コマンドがここで消え、Claude Code が起動しなかった (2026-11 実機で確認)。exe には必ず </dev/null を渡す
  _winuser=$(/mnt/c/Windows/System32/cmd.exe /c 'echo %USERNAME%' </dev/null 2>/dev/null | tr -d '\r')
  [ -d "/mnt/c/Users/$_winuser/AppData/Local/Programs/Microsoft VS Code/bin" ] && \
    export PATH="$PATH:/mnt/c/Users/$_winuser/AppData/Local/Programs/Microsoft VS Code/bin"
  export PATH="$PATH:/mnt/c/Windows"
  export BROWSER="ws-browser"                   # wslu 廃止 (26.04) の代替: Windows 既定ブラウザで開く
  case "$PWD" in /mnt/*) echo "[ws] /mnt 配下は遅く権限も効きません。~/work で作業してください" ;; esac
fi
