#!/usr/bin/env bash
# ディストリ内で framework の結線を外す。案件データは消さない (案件の終了は ws case end → wsdeck.ps1 case-remove)。
#   ./uninstall.sh            ws / スキルのリンクと .bashrc の行を外す
#   ./uninstall.sh --tools    + herdr 統合・agmsg daemon・agmsg スキル (DB は ~/work/state に残る)
#   --dry-run で表示のみ
set -euo pipefail
FW="$(cd "$(dirname "$0")" && pwd)"; TOOLS=0 DRY=0
for a in "$@"; do case "$a" in --tools) TOOLS=1;; --dry-run) DRY=1;; *) echo "unknown: $a" >&2; exit 2;; esac; done
run() { if [ $DRY -eq 1 ]; then echo "[dry-run] $*"; else "$@"; fi; }
for f in "$FW"/bin/*; do l="$HOME/.local/bin/$(basename "$f")"; [ -L "$l" ] && [ "$(readlink "$l")" = "$f" ] && run rm -f -- "$l"; done
for d in "$FW"/skills/*/ "$FW"/private/skills/*/; do [ -d "$d" ] || continue; l="$HOME/.claude/skills/$(basename "$d")"; [ -L "$l" ] && run rm -f -- "$l"; done
[ -f "$HOME/.bashrc" ] && run sed -i '/# wsdeck\/shell$/d' "$HOME/.bashrc"
if [ $TOOLS -eq 1 ]; then
  command -v herdr >/dev/null && { run herdr integration uninstall claude || true; run herdr integration uninstall codex || true; }
  command -v agmsg >/dev/null && { run agmsg daemon disable || true; }
  [ -x "$HOME/.agents/skills/agmsg/uninstall.sh" ] && run "$HOME/.agents/skills/agmsg/uninstall.sh" --keep-data --yes || true
fi
echo "done. ~/work は残っています (案件の削除は ws case end → Windows で wsdeck.ps1 case-remove)"
