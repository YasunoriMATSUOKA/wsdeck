#!/usr/bin/env bash
# Ubuntu 26.04 (Rust coreutils / sudo-rs) 上で ws が使うコマンドの挙動を確認する
set -u
ok(){ printf 'ok   %s\n' "$1"; }; ng(){ printf 'NG   %s\n' "$1"; FAIL=1; }; FAIL=0
. /etc/os-release; echo "OS: $PRETTY_NAME"
ls -l "$(command -v sudo)" | grep -q . && echo "sudo: $(sudo --version 2>/dev/null | head -1)"
echo "coreutils: $(ls --version 2>/dev/null | head -1)"
[ "$(date '+%Y-%m-%d' | wc -c)" -eq 11 ] && ok "date +%F" || ng "date"
t=$(mktemp); echo x > "$t"; chmod 600 "$t"
[ "$(stat -c %a "$t")" = 600 ] && ok "chmod/stat" || ng "chmod/stat"
install -m 600 "$t" "$t.2" && [ "$(stat -c %a "$t.2")" = 600 ] && ok "install -m" || ng "install -m"
[ "$(sha256sum "$t" | cut -d' ' -f1 | wc -c)" -eq 65 ] && ok "sha256sum|cut" || ng "sha256sum"
[ "$(printf 'A_b.c' | tr 'A-Z_.' 'a-z--')" = "a-b-c" ] && ok "tr" || ng "tr"
d=$(date '+%Y-%m-%d'); find "$t" -newermt "$d 00:00" | grep -q . && ok "find -newermt" || ng "find -newermt"
du -sh "$t" >/dev/null && ok "du -sh" || ng "du"
for c in git gh jq yq sqlite3 sops age node herdr; do command -v $c >/dev/null && ok "$c: $($c --version 2>&1 | head -1)" || ng "$c 未導入"; done
# ws が使う yq は mikefarah/yq v4。apt の yq (kislyuk 版) は yq -i で YAML を JSON に書き換え、snap 版は /tmp などを読めない
yq --version 2>&1 | grep -q mikefarah && ok "yq は mikefarah/yq ($(command -v yq))" || ng "yq が mikefarah/yq ではありません ($(command -v yq)): apt の yq を外し mise の yq を使う"
t=$(mktemp); echo 'a: 1' > "$t"; [ "$(yq -o=json '.a' "$t" 2>/dev/null)" = 1 ] && ok "yq で /tmp のファイルを読める" || ng "yq が /tmp のファイルを読めません (snap 版?)"; rm -f "$t"
rm -f "$t" "$t.2"
[ $FAIL -eq 0 ] && echo "all ok" || echo "NG あり: 一時的に GNU 版へ戻すなら sudo apt install coreutils-from-gnu"
echo "--- toolchain (mise) ---"
ver() { case "$1" in go) go version;; gradle) gradle -v 2>/dev/null | grep -m1 Gradle;; java) java -version 2>&1 | head -1;; *) "$1" --version 2>&1 | head -1;; esac; }
for c in node java mvn gradle go php composer rustc cargo ruby bundle gcc g++ clang cmake ninja; do
  command -v $c >/dev/null && ok "$c: $(ver $c)" || ng "$c 未導入"; done
echo "--- docker ---"
command -v docker >/dev/null && ok "docker: $(docker --version)" || ng "docker 未導入"
docker compose version >/dev/null 2>&1 && ok "compose: $(docker compose version --short)" || ng "docker compose plugin"
command -v dockerd-rootless-setuptool.sh >/dev/null && ok "rootless extras" || ng "docker-ce-rootless-extras"
"$(dirname "$0")/../toolchain/frameworks.sh" --check || FAIL=1
[ "$FAIL" -eq 0 ] && echo "all ok (toolchain 含む)" || echo "NG あり (toolchain 含む。上記の NG 行を確認)"
