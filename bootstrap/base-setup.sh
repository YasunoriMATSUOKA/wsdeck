#!/usr/bin/env bash
# ベースディストリ (wsdeck-base) の中で一度だけ実行。ここで入れたものは全案件ディストリに複製される。
# 認証情報 (gh / claude / age 鍵) はここでは作らない (export した tar に残るため)。
set -euo pipefail
. /etc/os-release; [ "$VERSION_ID" = "26.04" ] || echo "warn: Ubuntu 26.04 以外 ($PRETTY_NAME)"
FW_SRC="$(cd "$(dirname "$0")/.." && pwd)"
# 公開版 wsdeck の clone は最後に行う。未設定のまま長いインストールの後で失敗し、wsl.conf が書かれないのを防ぐ
[ -n "${WSDECK_PUBLIC_REPO:-}" ] || [ -d ~/.wsdeck-public ] || { echo "WSDECK_PUBLIC_REPO=<owner>/wsdeck を指定して実行してください (公開版 wsdeck のリポ)"; exit 1; }
sudo apt update
grep -v '^\s*#' "$FW_SRC/toolchain/apt-packages.txt" | xargs sudo apt install -y
echo 'fs.inotify.max_user_watches=524288' | sudo tee /etc/sysctl.d/60-inotify.conf >/dev/null
# 非特権ポート開始を 0 に (rootless Docker が 80/443 を公開できるように)
echo 'net.ipv4.ip_unprivileged_port_start=0' | sudo tee /etc/sysctl.d/61-rootless-ports.conf >/dev/null

# ---- 言語ツールチェーン (mise) ----
command -v mise >/dev/null || curl -fsSL https://mise.run | sh
grep -q 'mise activate bash' ~/.bashrc || echo 'eval "$(~/.local/bin/mise activate bash)"' >> ~/.bashrc
export PATH="$HOME/.local/bin:$PATH"; eval "$(mise activate bash)"
mkdir -p ~/.config/mise && cp "$FW_SRC/toolchain/mise.toml" ~/.config/mise/config.toml   # 案件ディストリでは framework 版へリンクし直す
mise install || echo "warn: mise install で失敗したツールがあります (mise install で再試行)"   # php・ruby はソースビルドで時間がかかる
restic self-update 2>/dev/null || true

# ---- Docker Engine (公式 apt リポジトリ。Windows 側の Docker Desktop は使わない) ----
sudo install -m 0755 -d /etc/apt/keyrings
sudo curl -fsSL https://download.docker.com/linux/ubuntu/gpg -o /etc/apt/keyrings/docker.asc
sudo chmod a+r /etc/apt/keyrings/docker.asc
sudo tee /etc/apt/sources.list.d/docker.sources >/dev/null <<SRC
Types: deb
URIs: https://download.docker.com/linux/ubuntu
Suites: $(. /etc/os-release && echo "${UBUNTU_CODENAME:-$VERSION_CODENAME}")
Components: stable
Architectures: $(dpkg --print-architecture)
Signed-By: /etc/apt/keyrings/docker.asc
SRC
sudo apt update
sudo apt install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin docker-ce-rootless-extras
# 既定は rootless。全ディストリが同じネットワーク名前空間を共有するため、rootful の dockerd を
# 複数ディストリで同時に動かすと iptables / docker0 が衝突する。rootful はベースでは止めておく
sudo systemctl disable --now docker.service docker.socket containerd.service 2>/dev/null || true

# ---- フレームワーク付随ツール (Laravel / Rails / Spring Boot) ----
"$FW_SRC/toolchain/frameworks.sh"

# エージェント実行基盤
curl -fsSL https://herdr.dev/install.sh | sh
mkdir -p ~/.config/herdr ~/.claude ~/.codex
[ -f ~/.config/herdr/config.toml ] || herdr --default-config > ~/.config/herdr/config.toml
# agmsg install は対話式 (Command name [agmsg]: など) で、無人実行だとここで止まる → 全て既定値 (Enter) で答える
npm i -g agmsg && agmsg install < <(yes '')
echo "== Claude Code / Codex CLI を公式手順で入れてください (ログインは案件ディストリで) =="
git config --global core.autocrlf input
git config --global push.autoSetupRemote true
git config --global init.defaultBranch main

# 案件ディストリの初回起動用に公開版を置く (認証不要)
[ -d ~/.wsdeck-public ] || git clone -q "https://github.com/$WSDECK_PUBLIC_REPO.git" ~/.wsdeck-public
npx -y skills add herdrdev/herdr --skill herdr -g || true
# wsl --import したディストリが root でなくこのユーザーで起動するように
sudo tee /etc/wsl.conf >/dev/null <<CONF
[boot]
systemd=true
[interop]
appendWindowsPath=false
[user]
default=$USER
CONF
echo "wsl.conf 更新済み → Windows で: wsl --terminate Ubuntu-26.04 ; .\\wsdeck.ps1 base-export"
