# shellcheck shell=bash
# OS の違いを吸収する (WSL / Linux / macOS)。bin/* と shell/ws.sh から source する (bash / zsh 両対応)。
#   WS_OS: wsl | linux | mac
#   1 案件の単位: WSL = 1 ディストリ (~/work)、Linux / macOS = 1 フォルダ (~/cases/<name>。bin/wsdeck-host)
ws_os() { case "$(uname -s)" in
  Darwin) echo mac;;
  Linux)  if grep -qi microsoft /proc/version 2>/dev/null; then echo wsl; else echo linux; fi;;
  *)      echo other;; esac; }
WS_OS="${WS_OS:-$(ws_os)}"; export WS_OS
# macOS: ws は GNU の coreutils / sed / grep / findutils の挙動 (date -d・sed -i・stat -c・base64 -w0・timeout) を前提に書いている。
#   Homebrew の GNU 版を PATH の先頭に置く (bootstrap/host-setup.sh が入れる)。bash も Homebrew の 5.x を使う (標準の 3.2 では動かない)
if [ "$WS_OS" = mac ]; then
  for _wsp in /opt/homebrew/opt /usr/local/opt; do
    for _wsg in findutils grep gnu-sed coreutils; do
      _wsd="$_wsp/$_wsg/libexec/gnubin"
      if [ -d "$_wsd" ]; then case ":$PATH:" in *":$_wsd:"*) ;; *) PATH="$_wsd:$PATH";; esac; fi
    done
  done
  unset _wsp _wsg _wsd; export PATH
fi
ws_open() { # ws_open <url|path>  既定のアプリ (ブラウザ・Obsidian 等) で開く
  case "$WS_OS" in
    wsl)   /mnt/c/Windows/explorer.exe "$1" </dev/null ;;   # Windows の exe は端末の入力を読んで捨てるので </dev/null (shell/ws.sh 参照)
    mac)   open "$1" ;;
    *)     if command -v xdg-open >/dev/null 2>&1; then xdg-open "$1" >/dev/null 2>&1; else echo "$1"; fi ;;
  esac; }
# 1Password の SSH エージェントと署名プログラムの既定の場所 (wsdeck.yaml の secrets.ssh.* で上書き)
ws_op_ssh_sock() { case "$WS_OS" in
  mac)   echo "$HOME/Library/Group Containers/2BUA8C4S2C.com.1password/t/agent.sock" ;;
  linux) echo "$HOME/.1password/agent.sock" ;; esac; }
ws_op_ssh_sign() { local c; case "$WS_OS" in
  mac)   c=/Applications/1Password.app/Contents/MacOS/op-ssh-sign ;;
  linux) c=/opt/1Password/op-ssh-sign ;;
  *)     return 1 ;; esac
  [ -x "$c" ] && echo "$c"; }
# Linux / macOS: WS_ROOT が無い (IDE・cron・git から直接呼ばれた) とき、カレントが案件フォルダ (~/cases/<name>/...) の中なら
# その案件を作業ルートにする。WSL は ~/work 固定なので何もしない
ws_guess_root() {
  [ -z "${WS_ROOT:-}" ] && [ "$WS_OS" != wsl ] || return 0
  local c="${WSDECK_CASES_DIR:-$HOME/cases}" r
  case "$PWD/" in "$c"/*/*) ;; *) return 0;; esac
  r="${PWD#"$c"/}"; r="$c/${r%%/*}"; [ -d "$r/case" ] || return 0
  WS_ROOT="$r"; AGMSG_TEAM="${AGMSG_TEAM:-${r##*/}}"; HERDR_SESSION="${HERDR_SESSION:-${r##*/}}"
  export WS_ROOT AGMSG_TEAM HERDR_SESSION; }
ws_guess_root
