#!/usr/bin/env bash
# 案件ディストリ内で実行: framework (= このリポ) を ~/work に結線する。何度実行しても安全。
set -euo pipefail
FW="$(cd "$(dirname "$0")" && pwd)"
WS_ROOT="${WS_ROOT:-$HOME/work}"
mkdir -p "$WS_ROOT"/{mirrors,tasks,data,secrets,state/agmsg,hq} "$HOME/.local/bin" "$HOME/.claude/skills"
chmod 700 "$WS_ROOT/secrets"
for f in "$FW"/bin/*; do chmod +x "$f"; ln -sfn "$f" "$HOME/.local/bin/$(basename "$f")"; done
for d in "$FW"/skills/*/ "$FW"/private/skills/*/; do [ -d "$d" ] && ln -sfn "${d%/}" "$HOME/.claude/skills/$(basename "$d")"; done
# mise の既定ツールチェーン = framework 版 (kaizen PR で更新され、ws self update で全案件へ届く)
mkdir -p "$HOME/.config/mise"; ln -sfn "$FW/toolchain/mise.toml" "$HOME/.config/mise/config.toml"
[ -e "$WS_ROOT/CLAUDE.md" ]    || cp "$FW/CLAUDE.root.md" "$WS_ROOT/CLAUDE.md"
[ -e "$WS_ROOT/hq/CLAUDE.md" ] || cp "$FW/hq/CLAUDE.md" "$WS_ROOT/hq/CLAUDE.md"
[ -L "$WS_ROOT/framework" ] || [ -d "$WS_ROOT/framework" ] || ln -sfn "$FW" "$WS_ROOT/framework"
touch "$WS_ROOT/tasks/.nobackup" "$WS_ROOT/mirrors/.nobackup"
RC="$HOME/.bashrc"; grep -q 'wsdeck/shell' "$RC" 2>/dev/null || echo "source \"$FW/shell/ws.sh\"  # wsdeck/shell" >> "$RC"
[ -f "$FW/private/wsdeck.yaml" ] || echo "注意: $FW/private/wsdeck.yaml がありません (config/wsdeck.yaml.example を元に作成)"
echo "installed (framework: $FW)"
