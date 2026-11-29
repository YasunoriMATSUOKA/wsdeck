#!/usr/bin/env bash
# フレームワーク向け付随ツール (Laravel / Rails / Spring Boot)。mise install の後に実行。
#   toolchain/frameworks.sh            導入 (何度実行しても安全。1つ失敗しても残りは続ける)
#   toolchain/frameworks.sh --check    導入状況だけ確認
set -uo pipefail
CHECK=0; [ "${1:-}" = --check ] && CHECK=1
export PATH="$HOME/.local/bin:$HOME/.config/composer/vendor/bin:$HOME/.local/share/spring-boot-cli/bin:$PATH"
command -v mise >/dev/null && eval "$(mise activate bash)" && eval "$(mise env -s bash 2>/dev/null)"
ok(){ printf 'ok   %s\n' "$*"; }; ng(){ printf 'NG   %s\n' "$*"; FAIL=1; }; FAIL=0
step(){ echo; echo "== $* =="; }

# ---------------- Laravel (PHP) ----------------
step "Laravel: composer / laravel installer / PHP 拡張"
if ! command -v composer >/dev/null && [ $CHECK -eq 0 ]; then
  # mise の php に composer が無い場合は公式インストーラ (署名検証付き)
  tmp=$(mktemp -d); expected=$(curl -fsSL https://composer.github.io/installer.sig)
  curl -fsSL https://getcomposer.org/installer -o "$tmp/setup.php"
  actual=$(php -r "echo hash_file('sha384', '$tmp/setup.php');")
  if [ "$expected" = "$actual" ]; then php "$tmp/setup.php" --quiet --install-dir="$HOME/.local/bin" --filename=composer; else ng "composer installer の署名不一致 (中止)"; fi
  rm -rf -- "${tmp:?}"
fi
command -v composer >/dev/null && ok "composer $(composer --version 2>/dev/null | awk '{print $3}')" || ng "composer"
if command -v composer >/dev/null && [ $CHECK -eq 0 ]; then composer global require -q laravel/installer || ng "laravel/installer"; fi
command -v laravel >/dev/null && ok "laravel installer $(laravel --version 2>/dev/null | tail -1)" || ng "laravel installer"
# Laravel が要求する拡張 (+ よく使う DB / 画像 / 国際化)
need_ext="bcmath ctype curl dom fileinfo filter mbstring openssl pcre pdo pdo_sqlite pdo_pgsql pdo_mysql session tokenizer xml zip intl gd sodium"
missing=""; for e in $need_ext; do php -m 2>/dev/null | grep -qix "$e" || missing="$missing $e"; done
[ -z "$missing" ] && ok "PHP 拡張 (Laravel 必須 + DB/intl/gd)" || ng "PHP 拡張が不足:$missing (apt の -dev を入れて mise uninstall php && mise install php)"

# ---------------- Rails (Ruby) ----------------
step "Rails: bundler / rails / ネイティブ依存"
if [ $CHECK -eq 0 ] && command -v gem >/dev/null; then
  gem install --no-document bundler rails >/dev/null || ng "gem install rails"
  mise reshim 2>/dev/null || true
fi
command -v rails >/dev/null && ok "$(rails --version 2>/dev/null)" || ng "rails"
command -v bundle >/dev/null && ok "bundler $(bundle --version 2>/dev/null | awk '{print $3}')" || ng "bundler"
for lib in libvips libpq libmysqlclient sqlite3; do
  pkg-config --exists "$lib" 2>/dev/null || ldconfig -p | grep -q "$lib" && ok "native: $lib" || ng "native: $lib (toolchain/apt-packages.txt)"; done

# ---------------- Spring Boot (Java) ----------------
step "Spring Boot: JDK / Maven / Gradle / Spring Boot CLI"
command -v java >/dev/null && ok "$(java -version 2>&1 | head -1)" || ng "java"
command -v mvn >/dev/null && ok "$(mvn -v 2>/dev/null | head -1)" || ng "maven"
command -v gradle >/dev/null && ok "$(gradle -v 2>/dev/null | grep -m1 Gradle)" || ng "gradle"
if ! command -v spring >/dev/null && [ $CHECK -eq 0 ]; then
  # 1) mise (asdf プラグイン) → 2) Maven Central の公式配布物
  mise use -g spring-boot@latest >/dev/null 2>&1 || {
    v=$(curl -fsSL https://repo.maven.apache.org/maven2/org/springframework/boot/spring-boot-cli/maven-metadata.xml \
        | grep -o '<release>[^<]*' | cut -d'>' -f2)
    if [ -n "$v" ]; then
      d="$HOME/.local/share/spring-boot-cli"; rm -rf -- "${d:?}"; mkdir -p "$d"
      curl -fsSL "https://repo.maven.apache.org/maven2/org/springframework/boot/spring-boot-cli/$v/spring-boot-cli-$v-bin.tar.gz" \
        | tar xz -C "$d" --strip-components=1 && ok "spring-boot-cli $v (Maven Central)"
    fi; }
fi
command -v spring >/dev/null && ok "$(spring --version 2>/dev/null)" || ng "spring boot cli (なくても start.spring.io + mvnw/gradlew で開発可)"

# ---------------- Django / Flask (Python) ----------------
step "Django / Flask: uv / django-admin (LTS) / flask"
command -v python >/dev/null && ok "$(python --version 2>&1)" || ng "python"
command -v uv >/dev/null && ok "$(uv --version 2>/dev/null)" || ng "uv"
if [ $CHECK -eq 0 ] && command -v uv >/dev/null; then
  # 新規プロジェクト作成用のグローバル CLI。プロジェクト本体の Django / Flask は各リポの依存 (uv add) で管理する
  uv tool install -q --force "django>=5.2,<5.3" || ng "uv tool install django"      # 最新 LTS (5.2, セキュリティ修正 2028-04 まで)
  uv tool install -q --force flask || ng "uv tool install flask"
  uv tool update-shell >/dev/null 2>&1 || true
fi
command -v django-admin >/dev/null && ok "django-admin $(django-admin --version 2>/dev/null) (LTS)" || ng "django-admin"
command -v flask >/dev/null && ok "$(flask --version 2>/dev/null | head -1)" || ng "flask"

# ---------------- 共通 ----------------
step "共通: DB クライアント / Docker (Sail・Testcontainers 用)"
for c in psql mysql redis-cli sqlite3; do command -v $c >/dev/null && ok "$c" || ng "$c"; done
docker compose version >/dev/null 2>&1 && ok "docker compose $(docker compose version --short)" || ng "docker compose"
[ -n "${TESTCONTAINERS_DOCKER_SOCKET_OVERRIDE:-}" ] && ok "Testcontainers: rootless socket 設定済み" || ng "Testcontainers 用の環境変数 (shell/ws.sh を source)"

echo; [ $FAIL -eq 0 ] && echo "frameworks: all ok" || echo "frameworks: NG あり (上記)"
exit 0
