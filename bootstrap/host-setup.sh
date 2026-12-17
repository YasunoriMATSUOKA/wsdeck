#!/usr/bin/env bash
# Linux / macOS の端末に wsdeck の道具を入れる (WSL のベースディストリの base-setup.sh に当たる。端末ごとに一度)。
#   対応: macOS (Apple Silicon・Homebrew)、Ubuntu 26.04、Raspberry Pi OS 64bit (Debian 系 arm64)
#   WSDECK_PUBLIC_REPO=<you>/wsdeck bootstrap/host-setup.sh [--minimal|--full] [--no-docker]
#     --minimal  言語ツールチェーンは ws に要るもの (node・pnpm・yq・sops) だけ。Raspberry Pi の既定
#     --full     toolchain/mise.toml の全言語 (PHP・Ruby はソースビルドで時間がかかる)。macOS・Ubuntu の既定
#   認証情報 (gh・Claude・1Password のサインイン) はここでは作らない。案件ごとの設定は wsdeck-host new <name>
set -euo pipefail
FW_SRC="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=../lib/platform.sh
. "$FW_SRC/lib/platform.sh"
[ "$WS_OS" != wsl ] || { echo "WSL では bootstrap/base-setup.sh と windows/wsdeck.ps1 を使ってください"; exit 1; }
[ -n "${WSDECK_PUBLIC_REPO:-}" ] || [ -d ~/.wsdeck-public ] || { echo "WSDECK_PUBLIC_REPO=<owner>/wsdeck を指定して実行してください (公開版 wsdeck のリポ)"; exit 1; }
profile="" docker=1
for a in "$@"; do case "$a" in --minimal) profile=minimal;; --full) profile=full;; --no-docker) docker=0;; *) echo "unknown: $a"; exit 2;; esac; done
is_pi() { grep -qi 'raspberry pi' /proc/device-tree/model 2>/dev/null; }
[ -n "$profile" ] || { if is_pi; then profile=minimal; else profile=full; fi; }
echo "== wsdeck host-setup: $WS_OS $(uname -m) / toolchain: $profile / docker: $docker =="

if [ "$WS_OS" = mac ]; then
  [ "$(uname -m)" = arm64 ] || echo "warn: Apple Silicon 以外は未検証です"
  command -v brew >/dev/null || { echo "Homebrew を先に入れてください: https://brew.sh"; exit 1; }
  # GNU コマンド (lib/platform.sh が PATH の先頭に置く) と bash 5 (標準の 3.2 では ws が動かない)
  brew install bash coreutils gnu-sed grep findutils \
    git gh jq sqlite age restic rclone git-filter-repo rsync mise
  brew install --cask 1password 1password-cli || echo "warn: 1Password のインストールに失敗 (手動で: brew install --cask 1password 1password-cli)"
  if [ "$profile" = full ]; then   # mise で PHP / Ruby をソースビルドするための依存
    brew install autoconf bison re2c pkg-config openssl@3 icu4c libxml2 libzip oniguruma libsodium libiconv gd gmp libyaml readline postgresql@17 mysql-client vips || true
  fi
  [ $docker -eq 1 ] && ! command -v docker >/dev/null && echo "Docker: Docker Desktop・OrbStack・colima のどれかを入れてください (例: brew install --cask orbstack)。wsdeck は rootless の切替を行いません"
  # ログインシェルに Homebrew の bash を足す (herdr のペインや git から #!/usr/bin/env bash が 5.x を拾うように PATH は brew shellenv が設定)
  grep -q "$(brew --prefix)/bin/bash" /etc/shells || echo "(任意) chsh で Homebrew の bash を既定にするなら: echo $(brew --prefix)/bin/bash | sudo tee -a /etc/shells"
else
  . /etc/os-release
  echo "OS: $PRETTY_NAME"
  case "${ID:-}:${ID_LIKE:-}" in ubuntu:*|debian:*|*:*debian*) ;; *) echo "warn: Debian / Ubuntu 系以外は未検証です ($ID)";; esac
  [ "$(getconf LONG_BIT)" = 64 ] || { echo "64bit の OS が必要です (Raspberry Pi OS は 64bit 版)"; exit 1; }
  sudo apt update
  if [ "$profile" = full ]; then grep -v '^\s*#' "$FW_SRC/toolchain/apt-packages.txt" | xargs sudo apt install -y
  else sudo apt install -y git gh jq sqlite3 age restic rclone git-filter-repo rsync curl unzip zip ca-certificates gnupg build-essential uidmap dbus-user-session slirp4netns passt fuse-overlayfs; fi
  # herdr のコピーに使う (Wayland は wl-copy、X11 は xclip)
  sudo apt install -y wl-clipboard xclip
  echo 'fs.inotify.max_user_watches=524288' | sudo tee /etc/sysctl.d/60-inotify.conf >/dev/null
  # 1Password (デスクトップアプリ + CLI。amd64 / arm64)。apt リポジトリは公式の手順どおり
  # snap (App Center) / flatpak 版のアプリは「CLI と連携」ができないので、先に外してもらう
  for pm in snap flatpak; do
    if command -v "$pm" >/dev/null && grep -qi 1password <<<"$("$pm" list 2>/dev/null)"; then
      rm_cmd=$([ "$pm" = snap ] && echo "sudo snap remove 1password" || echo "flatpak uninstall com.onepassword.OnePassword")
      echo "$pm 版の 1Password が入っています。$pm 版は 1Password CLI と連携できないので、$rm_cmd してから再実行してください (apt 版を入れます)"; exit 1
    fi
  done
  if ! command -v op >/dev/null; then
    arch=$(dpkg --print-architecture)
    curl -fsSL https://downloads.1password.com/linux/keys/1password.asc | sudo gpg --dearmor --yes -o /usr/share/keyrings/1password-archive-keyring.gpg
    echo "deb [arch=$arch signed-by=/usr/share/keyrings/1password-archive-keyring.gpg] https://downloads.1password.com/linux/debian/$arch stable main" | sudo tee /etc/apt/sources.list.d/1password.list >/dev/null
    sudo mkdir -p /etc/debsig/policies/AC2D62742012EA22/ /usr/share/debsig/keyrings/AC2D62742012EA22
    curl -fsSL https://downloads.1password.com/linux/debian/debsig/1password.pol | sudo tee /etc/debsig/policies/AC2D62742012EA22/1password.pol >/dev/null
    curl -fsSL https://downloads.1password.com/linux/keys/1password.asc | sudo gpg --dearmor --yes -o /usr/share/debsig/keyrings/AC2D62742012EA22/debsig.gpg
    sudo apt update && sudo apt install -y 1password-cli && { sudo apt install -y 1password || echo "warn: 1Password デスクトップアプリを入れられません (画面の無い端末では CLI だけ。サインインは op signin)"; }
  fi
  if [ $docker -eq 1 ] && ! command -v dockerd-rootless-setuptool.sh >/dev/null; then
    # Docker Engine (公式 apt リポジトリ)。Raspberry Pi OS 64bit は debian 用を使う。既定は rootless (ws docker setup)
    dist=$([ "${ID:-}" = ubuntu ] && echo ubuntu || echo debian)
    sudo install -m 0755 -d /etc/apt/keyrings
    sudo curl -fsSL "https://download.docker.com/linux/$dist/gpg" -o /etc/apt/keyrings/docker.asc && sudo chmod a+r /etc/apt/keyrings/docker.asc
    printf 'Types: deb\nURIs: https://download.docker.com/linux/%s\nSuites: %s\nComponents: stable\nArchitectures: %s\nSigned-By: /etc/apt/keyrings/docker.asc\n' \
      "$dist" "${UBUNTU_CODENAME:-$VERSION_CODENAME}" "$(dpkg --print-architecture)" | sudo tee /etc/apt/sources.list.d/docker.sources >/dev/null
    sudo apt update
    sudo apt install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin docker-ce-rootless-extras
    sudo systemctl disable --now docker.service docker.socket 2>/dev/null || true
    echo 'net.ipv4.ip_unprivileged_port_start=0' | sudo tee /etc/sysctl.d/61-rootless-ports.conf >/dev/null
  fi
  sudo sysctl --system >/dev/null 2>&1 || true
  command -v mise >/dev/null || curl -fsSL https://mise.run | sh
fi

# ---- 言語ツールチェーン (mise)。案件フォルダでは framework 版 (toolchain/mise.toml) にリンクし直す ----
export PATH="$HOME/.local/bin:$PATH"; eval "$(mise activate bash)"
mkdir -p ~/.config/mise; [ -e ~/.config/mise/config.toml ] || cp "$FW_SRC/toolchain/mise.toml" ~/.config/mise/config.toml
if [ "$profile" = full ]; then mise install || echo "warn: mise install で失敗したツールがあります (mise install で再試行)"
else mise install node yq sops npm:pnpm || echo "warn: mise install に失敗 (mise install node yq sops npm:pnpm で再試行)"; fi
mkdir -p ~/.config/wsdeck; echo "$profile" > ~/.config/wsdeck/toolchain   # case-firstboot.sh が mise install の範囲に使う
[ "$profile" = full ] && [ "$WS_OS" = linux ] && { "$FW_SRC/toolchain/frameworks.sh" || true; }

# ---- エージェント実行基盤 ----
command -v herdr >/dev/null || curl -fsSL https://herdr.dev/install.sh | sh
mkdir -p ~/.config/herdr ~/.claude ~/.codex
[ -f ~/.config/herdr/config.toml ] || herdr --default-config > ~/.config/herdr/config.toml
command -v agmsg >/dev/null || { npm i -g agmsg && agmsg install < <(yes ''); }   # 対話の質問は全て既定値
npx -y skills add herdrdev/herdr --skill herdr -g || true
git config --global core.autocrlf input
git config --global push.autoSetupRemote true
git config --global init.defaultBranch main

# ---- 案件の初回セットアップ用に公開版を置く (認証不要) ----
[ -d ~/.wsdeck-public ] || git clone -q "https://github.com/$WSDECK_PUBLIC_REPO.git" ~/.wsdeck-public
mkdir -p ~/.local/bin; ln -sfn ~/.wsdeck-public/bin/wsdeck-host ~/.local/bin/wsdeck-host
# shellcheck disable=SC2016
rcs=(~/.bashrc); [ "$WS_OS" = mac ] && rcs+=(~/.zshrc)   # macOS の既定のシェルは zsh
for rc in "${rcs[@]}"; do grep -q '.local/bin' "$rc" 2>/dev/null || echo 'export PATH="$HOME/.local/bin:$PATH"' >> "$rc"; done
echo
echo "完了。次の手順:"
echo "  1) Claude Code (使うなら Codex CLI も) を公式手順で入れる。ログインは最初の案件で"
echo "  2) 1Password アプリにサインインし、設定 > 開発者 で「CLI と連携」と「SSH エージェント」を ON"
[ "$WS_OS" = mac ] || echo "     (Linux は先に 設定 > セキュリティ で「システム認証でロック解除」を ON → アプリを再起動 → 開発者の「CLI と連携」を ON)"
echo "  3) 新しいシェルで: wsdeck-host new <案件名>   (既存の案件に参加するなら wsdeck-host join <案件名>)"
