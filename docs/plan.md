# wsdeck 構築計画 — 1案件=1 WSL・複数org・Obsidian・R2・継続改善

Nov 29, 2026 · @松岡靖典

## 概要

結論: 仕組みを公開リポ `wsdeck` として汎用化し、**1案件 = 1 WSL ディストリ + 1 つの private 案件リポ(= Obsidian vault)** を単位に運用する。案件開始は「ベースイメージからディストリを複製 + テンプレートから案件リポ作成」、終了は「R2 へ最終バックアップ → 案件リポ削除 → ディストリ登録解除」で、どちらもコマンド1本にした。前提は Windows 11 + WSL2 + Ubuntu 26.04 LTS、herdr 0.9.5 系、agmsg 1.8 系。

| 要件 | 解決策 |
| --- | --- |
| 複数 org × 複数リポ、公開リポで汎用化 | `case.yaml` に org ごとのリポを書く。org 間で同名リポは `alias` 必須(未指定ならエラー)。個人設定は private 複製リポの `private/` にだけ置く |
| 案件ごとに private リポを生やし、終了で削除 | `ws case init` が `gh repo create --private --template` で作成。`ws case end` がR2 と worklog の案件データを消した後に `gh repo delete` |
| 案件ごとに WSL を分ける | `wsdeck.ps1 case-new` が `wsl --import` でベースから複製。GitHub / Claude のログイン、age 鍵、agmsg DB、herdr セッションが案件ごとに分離される |
| ドキュメントは案件ごとの Obsidian vault | 案件リポ自体が vault。WSL 側(エージェント用)と Windows 側(Obsidian 用)の2つの clone を GitHub 経由で同期 |
| データは GitHub に置かず R2 に全バックアップ | `case.yaml` の `data:` を `~/work/data` に実体化し worktree からはリンク、git からは自動で除外。restic で R2 へ暗号化・重複排除して保存、`ws restore` で復元 |
| バックアップは個別コマンド + 終業時に自動 | `ws backup [records\|secrets\|state\|data\|all]`。`ws eod` が毎回実行 |
| 仕組みの改善 PR、人間側の改善計画 | `/kaizen` スキル。ログから根拠付きで「仕組み / 習慣 / 知識・経験」に分類し、仕組みはテストを通した draft PR を自律作成、人間側は成長計画を更新。`/eod` に組み込み |

リポの中身(82 ファイル)は wsdeck.tar.gz として渡す。Cloudflare OS は検討したが、エージェントや社内アプリの実行基盤で Cloudflare のインフラと密に結びつくため、文書管理には重すぎると判断し使わない。

## 全体像

&#91;embedded content: 全体像 · Windows / 案件ディストリ / クラウド\]

案件ディストリがコードを push する先は案件の org のリポ、記録を同期する先は private の案件リポ、データと秘密は R2 だけ。案件が終わる(契約終了・全データ削除)と、WSL の列・case-\<name>・R2 と worklog の案件データがすべて消え、Windows 側に削除報告書だけが残る。

## リポジトリ構成と設定ファイル

永続するものと案件と一緒に消えるものを、リポ単位で分ける。

| リポ | 公開 | 寿命 | 役割 |
| --- | --- | --- | --- |
| `wsdeck` | public | 永続 | 汎用の仕組み(`ws` CLI、スキル、テンプレ、Windows スクリプト、テスト、CI)。会社情報・個人設定は含めない |
| `wsdeck-private` | private | 永続 | `wsdeck` の複製 + `private/`(個人設定・自分専用スキル)。各案件ディストリはここから clone。**kaizen PR の宛先** |
| `wsdeck-case-template` | private(Template) | 永続 | 案件リポの雛形 = Obsidian vault の骨格(`case-template/` から作る) |
| `worklog` | private | 永続 | 案件ごとの日報(cases/\<name>/)と成長計画。案件終了時に cases/\<name>/ を履歴ごと削除し、成長計画(一般化したもの)だけが残る |
| `case-<name>` | private | 案件中のみ | 案件の記録と `case.yaml`。終了時に R2 へ退避してから削除 |

GitHub は public リポの private fork を作れないため、`wsdeck-private` は `git push --mirror` で複製し `upstream` を張る(手順はリポ内 `docs/repos.md`)。汎用的な改善だけを人間が cherry-pick で公開版へ戻し、`private/` が混入していないかを確認する。`worklog` は案件横断で残るため、会社の規定に合わせて会社 org に置くかを決める。

### 個人設定: `wsdeck-private/private/wsdeck.yaml`

```yaml
github:
  case_repo_owner: your-gh-user        # 案件リポを作る owner (個人 or 会社 org)
  case_template: your-gh-user/wsdeck-case-template
  worklog_repo: your-gh-user/worklog
  framework_repo: your-gh-user/wsdeck-private   # kaizen PR の宛先
r2:
  account_id: 0123456789abcdef
  bucket: wsdeck-backup
  prefix: cases                         # → s3:https://<acct>.r2.cloudflarestorage.com/<bucket>/cases/<case>
backup:
  keep: { daily: 14, weekly: 8, monthly: 12 }   # final タグは常に保持
age:
  master_recipient: age1...             # 復旧用マスター公開鍵。秘密鍵はパスワードマネージャのみ
kaizen:
  allow_paths: [skills/, templates/, hq/, bin/, case-template/, private/, docs/]
  deny_paths: [private/wsdeck.yaml, .github/]
```

### 案件設定: `case-<name>/case.yaml`

```yaml
name: acme-renewal
orgs:
  acme:
    repos:
      api: {}
      web:
        default_branch: develop
        env: [ { src: .env.local, dst: .env.local } ]
      ml-pipeline:
        data: [data/raw, data/processed, models]   # git 管理外・R2 へバックアップ
  acme-labs:
    repos:
      api: { alias: labs-api }                     # org 間の同名は alias 必須
people:
  tanaka: { github: tanaka-taro }
mentions_default:
  review: [tanaka]
```

タスクや worktree は alias で指す(`ws new web#12 --type feat`、`ws add <id> labs-api@b`)。`ws new acme-labs/api#5` のように org/repo でも指定できる。

## GitHub アカウントの分離

各案件ディストリには「個人アカウント」と「案件アカウント」の2つをログインさせ、**操作ごとに使うアカウントを対象リポの owner から機械的に決める**。アクティブアカウントの切替(`gh auth switch`)は API と git の両方のトークンを入れ替えるため、エージェントが並行していると取り違えが起きる。だから作業中には使わない。

| 対象 | アカウント | 判定 |
| --- | --- | --- |
| `wsdeck-private`(kaizen PR・更新)、テンプレ、`worklog`、案件 vault | 個人 | `wsdeck.yaml` の personal\_login / tool\_owners と各リポ設定の owner |
| 案件 org のリポの clone・push、Issue、PR | 案件 | `case.yaml` の `orgs` |
| どちらにも無い owner | なし | 認証情報を渡さない(git は認証エラーで止まる) |

仕組みは3つ。

1. **git**: 独自の credential helper `ws-git-credential` が clone / push 先の owner を見て、そのアカウントのトークンを `gh auth token --user` で取り出して返す。`gh auth setup-git` は使わない。
2. **gh**: `ws` 内の呼び出しは全て `GH_TOKEN` でアカウントを明示する。人間やスキルは `ws gh personal ...` / `ws gh case ...` / `ws gh auto ... -R owner/repo` を使う。素の `gh` の既定は案件アカウント(ワーカーが PR を作る先は案件 org のため)。
3. **コミット作者**: グローバルの `user.email` を消し `user.useConfigOnly=true` にする。作者が設定されていないリポではコミット自体が失敗する。案件 org のミラーには案件用の名前・emailを設定し(worktree は継承)、framework / worklog / vault には個人用を設定する。

```yaml
# case.yaml (初回起動時に自動で書かれる)
github_account:
  login: acme-taro
  name: Taro Yamada
  email: taro.yamada@acme.example
vault_account: personal     # 顧客の規定で vault も案件側に置くなら case
```

`ws accounts status` で、両アカウントのログイン、helper の設定、グローバル email が無いこと、各リポの作者 email を一覧で確認できる。同じ owner がツール側と案件側の両方に登録されたら、設定ミスとして止める。個人と案件が同じアカウントでもそのまま動く。アカウントはディストリごとに分かれるので、案件 A のトークンが案件 B から見えることはない。

## 秘密情報と 1Password

`private/wsdeck.yaml` で `secrets.backend: op` にすると、次の値は 1Password にだけ置かれ、ローカルのディスクには書かれません: GitHub の PAT(個人・案件)、SSH 鍵、R2 鍵、restic パスワード、sops 用 age 鍵、.env の値。値は使う瞬間に Windows の `op.exe` から取り出し(`ws-op`)、プロセスの環境変数と RAM(tmpfs)上の短期キャッシュにだけ載せます。従来方式(`local`)も残してあります。詳細はリポ内の `docs/secrets.md` にあります。

| 秘密 | 置き場所(既定) | 使われ方 |
| --- | --- | --- |
| 個人 PAT | `op://wsdeck/github-personal/token` | ws・gh シム・git credential helper が呼び出しごとに `GH_TOKEN` で渡す |
| 削除用 PAT(任意) | `github_personal_admin` | `ws case end` の vault 削除だけ。普段のトークンに `delete_repo` を持たせない |
| 案件 PAT | `op://wsdeck-case-<name>/github-case/token` | 案件 org のリポ・Issue・PR |
| SSH 鍵 | `github-personal-ssh` / `github-case-ssh` | 秘密鍵は 1Password から出ない。署名・ssh 接続は 1Password の SSH エージェント(`ssh.exe` / `op-ssh-sign-wsl.exe`)に任せる |
| R2 鍵・restic・age 鍵 | 個人 vault / 案件 vault | 案件 vault は `ws case init` が作り、`ws case end` が vault ごと削除する |

### .env の置き方と例外

`case.yaml` の env は、置き場所 `from`(`op` / `sops`)と配り方 `deliver` の組み合わせで書きます。`deliver` は次の3つです。

- `run`(既定): `ws run -- <cmd>` が環境変数として注入する。ファイルは作らない
- `fifo`: 名前付きパイプ。読まれるたびに値を渡す
- `file`: 平文ファイル

テンプレ(`env/*.tpl`)には `{{ op://... }}` という参照だけを書くので、案件 vault にコミットできます。

平文ファイル(`deliver: file`)と、1Password に置かない `from: sops` は**例外**扱いです。`exception: { reason, approved, expires }` が必須で、次のように扱われます。

- 理由が無い、または期限切れの例外は配布されない。配布済みの平文も削除される
- `ws secrets audit`(毎日の `ws eod` でも実行)が、例外の一覧、NG、ディスク上の平文を報告する
- ローカルに残る gh トークン・SSH 秘密鍵・age 鍵ファイルも NG として報告する

### 想定した制約と対策

| 制約 | 対策 |
| --- | --- |
| WSL 内の Linux 版 op はデスクトップアプリと連携できない | Windows の `op.exe` を呼ぶ。`appendWindowsPath=false` なので `ws-op` が既知の場所を探す |
| WSL の環境変数は Windows に渡らない。`op.exe` は `/home/...` を読めない | `OP_*` を WSLENV で転送する。テンプレも JSON も stdin で渡す |
| `op.exe run` は Windows 側でコマンドを実行してしまう | 禁止し、WSL 内で注入して exec する `ws run` を使う |
| CLI の承認は 10 分で失効し、12 時間で必ず失効。ロックで取り消し。並行エージェントで承認が浪状に出る | tmpfs にだけ TTL 付きでキャッシュする(既定 600 秒)。朝の `ws secrets unlock` で 1 回承認すれば済み、`lock` で破棄できる |
| 誰も承認しないと無人の eod やエージェントが固まる | `ws-op` の timeout(90 秒)。エージェントは再試行せず hq に報告するルール |
| gh はログインすると `hosts.yml` に平文トークンを保存する | `gh auth login` を使わず PAT を 1Password に置く。`~/.local/bin/gh` のシムが owner から対象アカウントを選んで `GH_TOKEN` を渡す |
| SSO / EMU / fine-grained PAT の承認制など、契約元 org の方針 | PAT の発行・SSO 承認を初回起動の手順に入れた。期限は `ws accounts status` で警告する |
| `ssh.exe` への鍵の割り当てはリポ単位でしか効かず、依存解決・rsync・docker build には効かない | 既定は HTTPS。`insteadOf` で ssh の URL も HTTPS に寄せる。ssh を使う場合は公開鍵 + `IdentitiesOnly` をリポごとに設定する |
| 署名はコミットごとに承認が必要 | `signing` は既定 off にする |
| dotenv をファイルで読むツールがある。`config:cache` などで値がファイルに展開される | fifo と file(例外)を用意した。展開を伴う操作はエージェントのルールで禁止し、audit で検出する |
| Claude Code / Codex のログイン情報は 1Password に置けない | 残っていることを audit で明示する。案件終了時にディストリごと削除する |

端末の参加(`case join`)では、age 鍵を 1Password が同期するため、マスター鍵の貼り付けが不要になりました。既存環境は、次の順に移行します。

1. 1Password に各項目を登録する
2. `ws secrets status` ですべて読めることを確認する
3. `ws secrets migrate` で gh の保存トークンと鍵ファイルを消す

## 初期セットアップ(一度だけ)

作業は「GitHub と Cloudflare の準備 → ベースディストリを作って tar にする」の2段。ベースにはツールだけを入れ、認証情報は入れない(複製した全案件に漏れるため)。

### 1. GitHub と Cloudflare

1. 公開リポ `wsdeck` を作り、キットの中身を push。
2. `docs/repos.md` の手順で `wsdeck-private`(複製)と `wsdeck-case-template`(Template リポ)を作る。`private/wsdeck.yaml` を書いて commit。
3. Cloudflare で R2 bucket(例 `wsdeck-backup`)を作り、**その bucket だけに書ける API トークン**を発行。Access Key ID / Secret は案件開始時に入力するのでパスワードマネージャに保管。
4. 復旧用マスター鍵: どこかの Linux で `age-keygen` を実行し、秘密鍵(`AGE-SECRET-KEY-...`)はパスワードマネージャへ、公開鍵は `wsdeck.yaml` の `age.master_recipient` へ。案件の秘密情報は全て「案件の鍵 + マスター鍵」の2者宛てに暗号化され、ディストリを消した後もマスター鍵で復号できる。
5. Windows に Git for Windows と Obsidian を入れる(Obsidian 用 clone の同期に使う)。

### 2. ベースディストリ

```powershell
# 管理者 PowerShell
wsl --update
wsl --install -d Ubuntu-26.04          # これがベースになる (初回起動でユーザー作成)
copy wsdeck\windows\wslconfig.example $env:USERPROFILE\.wslconfig   # vmIdleTimeout=-1, memory 等
```

```bash
# Ubuntu-26.04 の中で
git clone https://github.com/<you>/wsdeck.git /tmp/wsdeck
WSDECK_PUBLIC_REPO=<you>/wsdeck /tmp/wsdeck/bootstrap/base-setup.sh
# Claude Code (と使うなら Codex CLI) を公式手順でインストール。ログインはしない
/tmp/wsdeck/bootstrap/check-ubuntu2604.sh   # Rust 版 coreutils / sudo-rs 下で全部 ok か
```

```powershell
wsl --terminate Ubuntu-26.04
.\wsdeck.ps1 base-export                # → %USERPROFILE%\wsdeck\base\wsdeck-base.tar
```

`base-setup.sh` が入れるもの: git / gh / jq / sqlite3 / age / restic(apt)、言語ランタイム一式と yq / sops(mise)、C/C++ ツール、Docker Engine、Laravel / Rails / Spring Boot の付随ツール、herdr、agmsg、herdr のエージェントスキル、公開版 wsdeck(初回起動スクリプト用)。`/etc/wsl.conf` に systemd 有効化、Windows 側 PATH の混入防止、既定ユーザーを書く(`wsl --import` したディストリが root で起動しないように)。ツールを更新したいときはベースで `base-setup.sh` を再実行して `base-export` し直す(既存案件には影響しない)。

## 開発環境(言語・フレームワーク・Docker)

言語ランタイムはすべて mise で管理し、版は「リポの設定 > case.yaml の `toolchain:` > wsdeck 既定」の順で決まる。既定は「LTS があるものは最新 LTS、無いものは最新安定版」(2026-11 時点で確認)。

| 言語 | 既定(`toolchain/mise.toml`) | 根拠 |
| --- | --- | --- |
| Node.js | `lts`(現在 26) | 26 が 2026-10-28 に Active LTS 入り、EOL 2029-04。`lts` 指定なので次の LTS にも追従 |
| Java | `temurin-25` + Maven / Gradle(latest) | 最新 LTS。次の LTS は 29 |
| Go | `1.27` | LTS なし。2026-08 リリースの最新安定 |
| PHP | `8.5` | LTS なし。8.6.0 は 2026-11-19 公開直後のため、パッチが重なった 8.5 を既定に |
| Ruby | `4.0` | LTS なし。2025-12-25 リリースの最新安定、隔月でパッチ |
| Rust | `stable`(rustup) | 安定チャネルを追従 |
| C / C++ | apt: GCC 15・LLVM 21(clang / clangd / lld)・CMake・Ninja・gdb・ccache | Ubuntu 26.04 の既定コンパイラ |
| Python | 3.15 + uv | LTS なし。2026-10-09 リリースの最新安定。Django 6.1.3 以降が対応。依存は各リポで uv 管理 |

### フレームワークの付随ツール(`toolchain/frameworks.sh`)

| 対象 | 入れるもの |
| --- | --- |
| Laravel | composer(公式インストーラを署名検証して導入)、`laravel` インストーラ、必要な PHP 拡張(bcmath / mbstring / pdo\_pgsql / pdo\_mysql / intl / gd / zip など)をビルドできる依存。Sail は rootless Docker で動く |
| Rails | bundler、rails gem、Active Storage 用の libvips、PostgreSQL / MySQL のネイティブライブラリ |
| Spring Boot | JDK 25、Maven、Gradle、Spring Boot CLI(mise で入らなければ Maven Central の公式配布)、Testcontainers を rootless Docker で動かす環境変数 |
| 共通 | psql、mysql、redis-cli、docker compose / buildx、pnpm |
| Django / Flask | uv、新規プロジェクト作成用の django-admin(最新 LTS の 5.2。セキュリティ修正は 2028-04 まで、次の LTS は 2027-04 の 6.2)、flask CLI。プロジェクト本体の Django / Flask は各リポの依存(uv add)で管理 |

`ws toolchain doctor` で上記が揃っているかを一覧で確認できる(不足している PHP 拡張名まで出る)。プロジェクト同梱の `mvnw` / `gradlew` / `bin/rails` があればそちらを優先するようワーカーのルールに入れた。

### Docker(WSL 側に Docker Engine、Windows 側には入れない)

公式 apt リポジトリの Docker Engine + compose / buildx プラグインをベースに入れ、**各案件ディストリでは rootless モードで動かす**。WSL2 の全ディストリは同じネットワーク名前空間を共有するため、通常(rootful)の Docker を複数の案件で同時に動かすと iptables や docker0 が衝突する。rootless ならデーモンごとに独立した名前空間になる。

- イメージ・コンテナ・ボリュームは案件ごとに分かれ、ディストリ削除で一緒に消える。
- 永続させたい named volume は case.yaml の `docker.backup_volumes` に書くと、`ws backup data` の前に自動で書き出され R2 へ入る(復元は `ws docker volume-restore <vol>`)。
- 制約: `--net=host` が実質使えない。公開ポートは案件間で共有されるので、同時に動かす案件ではポートをずらす。
- どうしても rootful が必要なときは `ws docker rootful`。全ディストリ共有の `/mnt/wsl` にロックを置き、同時に 1 つの案件だけに限る(終わったら `ws docker rootless`)。
- Windows に Docker Desktop を入れると各ディストリに統合を差し込んで衝突し得るので入れない。

## 案件のライフサイクル

開始・終了・復元は、Windows 側の `wsdeck.ps1` とディストリ内の `ws case` の組み合わせ。GitHub リポの削除とディストリの登録解除は取り消せないので、どちらも案件名の入力を求める。

### 開始

```powershell
.\wsdeck.ps1 case-new acme-renewal
```

1. `wsl --import case-acme-renewal` でベースを複製。
2. 初回起動スクリプトが対話で進む: GitHub **に個人アカウント → 案件アカウントの順に2回ログイン → git の owner 別認証と作者の強制を設定**→ `wsdeck-private` を `~/work/framework` に clone し `install.sh` → R2 鍵の入力 → `ws case init`(テンプレから `case-acme-renewal` を private で作成、案件専用 age 鍵と restic パスワードを生成し暗号化)→ `ws backup init`。
3. Windows Terminal に「案件 acme-renewal」プロファイルを追加(Fragments 拡張)し、Obsidian 用に `%USERPROFILE%\Obsidian\case-acme-renewal` へ clone。
4. ディストリ内で `~/work/case/case.yaml` を書き `ws case sync`(ミラー取得・データ dir 作成・ignore 設定)。`.env` は `ws env import <alias>/.env <平文ファイル>`。
5. `claude` を一度起動してログイン → `ws hq`。

### 終了

```bash
# 案件ディストリ内 (事前に: gh auth refresh -s delete_repo)
ws case end
```

```powershell
.\wsdeck.ps1 case-remove acme-renewal
```

**案件終了 = 契約終了と契約元からの全データ削除要求**として設計している。バックアップも worklog の記録も残さず、消せないものは報告書に列挙する。先に `ws case end --dry-run` で棚卸し(削除対象と件数)を見てから実行する。

1. 前提確認: active タスク、未 pull の handoff、他端末のロックがあれば中止。handoff で参加した他の PC は、先にその PC で `ws case leave` → `wsdeck.ps1 case-remove` を済ませる(済んでいなければ終了できない)
2. 棚卸し: R2 のオブジェクト数、worklog の関係コミット数、wsdeck-private 内で案件名・org・リポ名・関係者 ID が出てくる箇所
3. 「<案件名> を完全削除」の入力で確認
4. R2: `cases/<name>/` を rclone で丸ごと削除し、一覧が 0 件になったことを確認(restic にはリポジトリごと消すコマンドがないため)
5. worklog: `cases/<name>/` を git-filter-repo で**全履歴から**取り除き force push。新規 clone で該当コミットが 0 件なことを確認。他の案件ディストリの古い worklog clone は、次の同期時に自動で取り直される(古い履歴のまま push して削除したデータを戻してしまう事故を防ぐ)
6. GitHub の案件 vault を削除し、API で存在しないことを確認(事前に `gh auth refresh -s delete_repo`)
7. **削除報告書**を Windows の `Documents\wsdeck-deletion\` に出力(契約元に提出できる形)。何をどこから消したか、どう確認したか、残存しうるもののチェックリスト、wsdeck-private の要確認箇所
8. Windows で `wsdeck.ps1 case-remove <name>`: ディストリ(仕事中のデータ・Docker・会話履歴・鍵ごと)、Obsidian 用 clone、Windows Terminal 設定を削除し、報告書に実施記録を追記

削除しきれないもの(報告書のチェックリストに載る): GitHub は削除したリポジトリを 90 日間、所有者が復元できる状態で保持する。履歴を書き換えてもキャッシュに残りうるので、より早い完全削除が必要なら GitHub Support に依頼する。契約元のリポに出したコード・PR・Issue コメントは契約元の管理下。AI サービス側の会話データは各サービスの保持ポリシーに従う。ディスクの未上書き領域に備え、Windows の全ディスク暗号化(BitLocker 等)を前提にする。

### 復旧(進行中の案件で PC を失ったとき)

```powershell
.\wsdeck.ps1 case-restore acme-renewal
```

`case-restore` は「新しい PC で案件に参加(`case join`)→ ロックを強制取得(`handoff pull --takeover`)→ データを R2 の最新から反映」を一括で行う。マスター秘密鍵は参加時の鍵登録にだけ一時的に使い、終わったら消す。失った PC の未バックアップ分は戻らない。失った PC は案件の参加端末に残るので、案件終了時は `ws case end --force-devices` で扱い、報告書にその旨を記す。終了(完全削除)した案件は復元できない。

## 日々の運用と Obsidian

人間が話しかけるのは案件ごとの Windows Terminal タブにある herdr の `hq` ペインだけ。複数案件を並行する日はタブを切り替える(ディストリが分かれているので指示も記録も混ざらない)。

| やりたいこと | hq が実行するコマンド |
| --- | --- |
| Issue の作業(複数 org にまたがる) | `ws new web#12 --type feat --repos labs-api` → `ws pane web-12 web --prompt "..."` |
| Issue なしの小作業 | `ws q bump-deps --type chore --repos web --title "依存更新"` → `ws pane <id> web` |
| 同じリポで実装とレビューを並行 | `ws pane <id> web` + `ws pane <id> web@review --agent codex` |
| 調査だけ | `ws add <id> api@ro --detach` |
| quick が Issue に育った | `ws promote <id> web#30` |
| 状況確認 | `herdr agent list` + `ws ls`(blocked を先頭に1行ずつ) |
| 完了 | push と PR を確認 → `ws close <id>` |

ワーカーは節目ごとに `ws log "..."` で記録する。**つまずき・やり直し・人間待ちも書く**ルールにした(kaizen の材料になる)。`ws` 自体も全コマンドの終了コードと所要時間を `state/events.jsonl` に残す。

### Obsidian

案件リポはそのまま Obsidian の vault として開ける構成にした(テンプレに `.obsidian/` 設定を同梱)。Windows 版 Obsidian で `\\wsl.localhost` 上の vault を直接開くと、ファイル変更の検知漏れや起動エラーの報告があるため、clone を2つ持つ。

| 場所 | 書く人 | 同期 |
| --- | --- | --- |
| WSL `~/work/case` | ws とエージェント(journal・ADR・日報・Home.md) | `ws close` / `ws sync` / `ws eod` で commit → pull --rebase → push |
| Windows `%USERPROFILE%\Obsidian\case-<name>` | 人間(メモ・共有文書の仕上げ) | Obsidian Git プラグインが 5 分ごとに pull / commit / push(設定はテンプレ同梱) |

vault の構成: `Home.md`(ws が生成する目次)、`tasks/<id>/`(task.md に Obsidian プロパティ、journal、adr、notes、drafts、assets、logs、comments)、`daily/`、`kaizen/`、`share/`(同僚と共有するものだけ)、`templates/`。添付は各タスクの `assets/` に入り、動画・圧縮ファイル・`assets/large/` は git から除外。`ws open <id>` でそのタスクのページを Obsidian で開く。

共有文書を同僚に Web で見せたくなった場合は、`share/` だけを Quartz などの静的サイト生成で Cloudflare Pages + Cloudflare Access に載せるのが最小の追加で済む(今回は未実装)。

## 端末間の引き継ぎ(handoff)

ある日端末 A で作業し、次の日端末 B で続けられる。A で `ws handoff push`、B で `ws handoff pull` の 2 コマンドで、未 commit の変更も 「未 commit のまま」、ペインは会話の続きから再開する。同じ案件を同時に触えるのは 1 台だけ(ロック)。

| 引き継ぐもの | 運び方 |
| --- | --- |
| 未 commit の変更・未追跡ファイル | WIP commit にして `git bundle` → R2。B で commit を戻して未 commit 状態に戻す |
| 未 push の commit | 同上(bundle)。**案件 org のリポには WIP ブランチを push しない** |
| データ・agmsg DB・暗号化した秘密 | handoff 専用のスナップショット(R2)。B はその ID を指定して復元(データは A と同一になるようミラー) |
| エージェントの会話履歴 | Claude Code / Codex のセッションファイルを R2 経由で移し、`claude --continue` / `codex resume --last` で再開(両端末で Linux ユーザー名が同じであること) |
| ペイン構成 | どのタスクにどのレーン・エージェントがあったかを台帳に記録し、B で自動で開き直す |
| 記録(vault)・push 済みのコード | もともと GitHub 経由 |

### 日々の流れ

1. A の終業時: `/eod` の最後に「明日は別の PC で続けますか?」と聞かれるので「はい」(または `ws handoff push`)。ペインを止め、作業を束ね、R2 へ上げ、台帳に記録してロックを解放し、A の作業ツリーを片付ける。バックアップも台帳の push も成功したときだけ片付ける。
2. B の始業時: `ws handoff pull`。ロックを取り、復元し、作業ツリーとペインを再現する。その後 `ws hq`。
3. 引き継ぎ待ちの間や、他端末が作業中の間は、`ws new / q / add / pane / close / backup / eod` が止まる。古い端末からのバックアップで R2 の最新が上書きされるのもこれで防ぐ。

### 新しい端末を参加させる(初回のみ)

B で `.\wsdeck.ps1 case-join <name>`。ベースからディストリを作り、2 アカウントで GitHub にログインし、マスター鍵を一時的に貼って B 自身の age 鍵を「この案件の宛先」に登録し、マスター鍵は消す。以後、秘密情報は「参加している全端末の鍵 + マスター鍵」宛てに暗号化され、A も次のバックアップで自動的に B を宛先に加える。参加後は毎日 push / pull だけでよい。

### pull されなかった handoff の片付け

`ws handoff status` でロックの状態、未 pull の handoff、この端末に残る素材の量を確認し、`ws handoff gc` で片付ける。何を消すかを一覧で表示し、確認してから実行する。

| 状況 | gc の扱い |
| --- | --- |
| 置き去りの pending(その後に別の handoff や takeover が起き、ロックが指していない) | 台帳から除き、素材と R2 の handoff スナップショットを削除 |
| pull 済みで N 日(既定 7)を過ぎたもの | 同上(`--older-than <日数>` で変更) |
| 台帳に無い、端末に残った素材 | 素材を削除 |
| **最新の未 pull(引き継ぎ待ち)** | **消さない**。元の端末で続けるだけなら、その端末で `ws handoff pull` すれば自分で取り戻せる(これが「取り消し」)。中身を本当に捨てるときだけ `--abandon <id>`(ID の入力で確認) |

端末が壊れた、上げ忘れたまま持ち出せない等でロックが残った場合は、別端末で `ws handoff pull --takeover`(相手の端末名の入力で確認)。最後の handoff か日次バックアップから再開し、それ以降に相手で行った作業は失われる。「置き去りの pending」は主にこのときに生まれるので、その後 `ws handoff gc` を実行する。R2 の容量は `ws backup prune` で解放される。

## データの扱いと R2 バックアップ・復元

データは worktree の中に置かず、案件単位の `~/work/data/<alias>/` に実体を持つ。worktree を消してもデータは残り、レーンを増やしてもデータは複製されない。

- `case.yaml` の `data: [data/raw, models]` を書くと、`ws add` が worktree の同じパスに `~/work/data/<alias>/...` へのシンボリックリンクを張る。
- 同じパスはミラーの `info/exclude` に追記されるので、リポの `.gitignore` を変更せずに全 worktree で git から除外される。チーム全体に必要な ignore は通常の PR でリポ側に入れる。
- `ws data scan [20M]` が ignore されていない大きなファイルと staged の大きなファイルを検出する(`ws eod` でも毎日実行)。

### バックアップの中身

restic で R2 に暗号化・重複排除して保存する。restic は暗号化の前に重複排除を行い、同じチャンクが既にあればアップロードしないため、毎日全量を取っても増えるのは差分だけ。保存先は案件ごとに `s3:https://<account>.r2.cloudflarestorage.com/<bucket>/cases/<case>`。

| 種類 | 対象 | 備考 |
| --- | --- | --- |
| `records` | `~/work/case`(.git ごと) | GitHub の vault と同じ内容。案件中の PC 復旧用(案件終了時に削除) |
| `secrets` | `~/work/secrets` | 中身は sops の暗号文のみ |
| `state` | `~/work/state` | agmsg DB は `sqlite3 .backup` で整合したコピーを取る |
| `data` | `~/work/data` | GitHub に置かないデータの唯一の複製 |

### コマンド

```bash
ws backup                 # 4種類すべて (tag=daily)
ws backup data            # 個別にも取れる
ws backup ls              # スナップショット一覧
ws backup check           # 整合性確認 (データの 5% を読んで検証)
ws backup prune           # 保持ポリシーに従って整理 (final は残す)

ws restore data                         # 最新を ~/work/.restore/ に展開して中身を確認
ws restore data --apply                 # 元の場所へ上書き反映
ws restore data --snapshot 1a2b3c4d --include ml-pipeline/models   # 一部だけ、特定の時点から
```

`records` だけは既存の vault を上書きしない(中身があれば停止し、展開先から手で反映する)。R2 鍵と restic パスワードは `secrets/_backup.env.enc` に案件鍵 + マスター鍵宛てで暗号化され、変更は `ws env edit _backup.env`。

## 一日の終わり(/eod)と継続改善(kaizen)

終業時は hq で `/eod` を実行するだけでよい。機械的な処理は `ws eod`(シェル)、要約と判断はスキルが担う。人間の承認が要るのは Issue への投稿だけ。

1. `ws eod`: ミラー更新 → `ws data scan` → `ws digest` → `ws kaizen collect` → **`ws backup all`** → `ws sync`。結果は `~/work/state/eod/<date>/` にまとまる。バックアップが失敗しても残りは続行し、最後に報告される。
2. 稼働中のワーカーに `ws log` での締めを依頼し、最大 2 分待つ。
3. `/daily-report`: 案件 vault の `daily/<date>.md` と worklog の `daily/<date>/<case>.md` に保存。他案件の日報も push 済みなら `daily/<date>.md` に連結版を作る(提出用)。
4. `/issue-update`: Issue ごとの進捗コメントを保存 → 一覧で承認 → `gh issue comment -R <org/repo>`。メンションは `case.yaml` の `people` で解決。
5. `/kaizen`(下記)。
6. `ws sync` と `ws self status`。最終報告は 10 行以内。

バックアップだけを確実に回したい日は `ws eod --no-llm` でもよい。

### kaizen の流れ

`ws kaizen collect` が根拠を 1 ファイルに集める: ws コマンドの失敗と使用回数、全タスクの journal、「やり直し・差し戻し・ブロック・確認待ち」の記述、close までの日数、未マージの kaizen PR。`/kaizen` はそれを「いつ・何回」の根拠付きで 3 種類に分ける。

| 分類 | 例 | 出力 |
| --- | --- | --- |
| A. 仕組み | 同じ ws エラーが繰り返す、スキルの手順が足りず差し戻しが出る | `wsdeck-private` に **draft PR を自律作成** |
| B. 人間の慣習 | 指示が粗くやり直しが多い、レビュー待ちを溜める、close 忘れ | worklog の `growth/plan.md` を更新 |
| C. 知識・経験 | 同じ領域の調査や質問が繰り返される | 同上(学ぶもの・目安時間・完了条件を 1 週間分) |

PR の安全策 (件数の上限は設けず、見つかった改善はその日のうちに全て PR にする): 同趣旨の未マージ PR があれば作らない、`allow_paths` の中だけ変更し `deny_paths` は触らない、`tests/smoke.sh` が通らなければ PR にしない、draft で作りマージはしない、案件名・顧客名・コード片を本文に書かない。マージされた改善は各案件ディストリで `ws self update` すれば届く。

成長計画は案件をまたいで残るため一般化して書く(案件固有の情報は含めない)。テーマは最大 3 つで、根拠の回数を日々更新し、改善したら履歴へ移す。当日の観察と PR の一覧は案件 vault の `kaizen/<date>.md` に残り、Obsidian から読める。

## 削除とアンインストール

案件ごとにディストリを分けたので、「案件を片付ける = ディストリを消す」になり、段階的なアンインストールはほぼ不要になった。消す操作は全て「失うものがあれば止まる・対象名を入力させる」。

| 単位 | コマンド | 消えるもの | 止まる条件 |
| --- | --- | --- | --- |
| レーン | `ws rm <id> <alias>@<lane>` | その worktree | 未コミット・未push |
| タスク(記録は残す) | `ws close <id>` | worktree、ローカルブランチ、herdr workspace(ログは vault へ退避) | 未コミット・未push |
| タスク(記録ごと) | `ws delete <id>` | 上記 + vault の記録(案件リポの履歴とバックアップには残る) | 同上(`--force` で破棄) |
| ミラー | `ws mirror-rm <alias>` | bare ミラー | 使用中の worktree がある |
| 秘密 | `ws env rm <alias>/<name>` | 暗号化正本と配布済みコピー | 確認のみ |
| 掃除 | `ws gc [--rm-orphans]` | 記録の無い tasks/、close 済みの残骸 | 失うものがあればスキップ |
| 案件 | `ws case end` → `wsdeck.ps1 case-remove` | 案件リポ(GitHub)、ディストリ一式、任意で Obsidian 用 clone | active タスク、未退出の参加端末、未 pull の handoff、`.ended` なし |
| 仕組み(ディストリ内) | `~/work/framework/uninstall.sh [--tools]` | リンクと .bashrc の行(+ herdr 統合・agmsg daemon) | —(データは消さない) |
| 仕組み(Windows) | `wsdeck.ps1 uninstall` | Windows Terminal プロファイル、ベース tar | 案件ディストリが残っていれば警告 |

案件終了時は R2 の `cases/<case>/` も worklog の `cases/<case>/` も `ws case end` が消す。案件固有のものは worklog でも必ず `cases/<case>/` の下に置き(日報も `cases/<case>/daily/`)、複数案件を結合した提出用の日報は commit しない。こうしておくと、パス単位の履歴書き換えで漏れなく消せる。

## 検証状況・前提・出典

リポ同梱の `tests/smoke.sh` は、gh / restic / sops / herdr を偽物に差し替えてローカル git だけで一連の流れを確かめる。従来方式 94 項目・1Password 方式 118 項目すべて通過した(案件終了時の完全削除 = R2 空・worklog 全履歴から除去・別案件は残る・他端末の古い clone の自動取り直し・未退出端末があれば中止、削除報告書、2 端末での A→B→A の引き継ぎ、未 commit・未 push・未追跡ファイル・データ・会話履歴の復元、ロックによる拒否、置き去り handoff の掃除、案件作成、案件ごとのツールチェーン設定、rootful Docker の排他ロック、アカウントの振り分けとコミット作者、未知 owner の拒否、org 間の同名検出、複数 org のミラー、.env 配布、データのリンクと git 除外、レーン、herdr ペイン、バックアップと復元、close の安全装置、eod、kaizen 素材、案件終了まで)。shellcheck はエラー 0。同じテストを GitHub Actions でも回す設定を入れてある。

### 実機で確かめること

- [x] `base-setup.sh` と `check-ubuntu2604.sh` が Ubuntu 26.04 で全部 ok (2026-11-29。PHP の sodium は frameworks.sh が自動でビルド、agmsg の対話は既定値で自動応答)
- [ ] `case-new` でディストリが作られ、既定ユーザーで起動し、Windows Terminal にプロファイルが出る (作成・既定ユーザーは確認済み 2026-11-29。WT の表示は未確認)
- [ ] テンプレから案件リポが private で作られ、Windows 側 clone を Obsidian で開けて Obsidian Git が同期する (private 作成と Windows 側 clone は確認済み 2026-11-29。fine-grained PAT で可。Obsidian での同期は未確認)
- [ ] `ws backup init` と `ws backup` が R2 に書け、`ws restore data` で戻せる
- [ ] herdr のペイン ID 抽出(`w1:p2` 形式)と agmsg の名前規則が実際の出力と合う
- [ ] `/kaizen` が draft PR を `wsdeck-private` に作り、1 日の上限で止まる
- [ ] 試験案件で `ws case end` `--dry-run → ws case end → 各 PC で case-remove まで通し、削除報告書の内容と、GitHub・R2・worklog に何も残らないことを確認`できる(本番前に必ず一度)
- [ ] `ws accounts status` が全部 ok。案件リポへの push が案件アカウント、kaizen PR が個人アカウントになる(GitHub 上の表示で確認) (accounts status は 3 案件で全部 ok 2026-11-29。push と PR の表示は未確認)
- [ ] 案件側が Enterprise Managed Users の場合、そのアカウントで `gh auth login` でき、個人リポに触れないこと
- [ ] ベースで `mise install` と `frameworks.sh` が通り、`ws toolchain doctor` が全部 ok(PHP と Ruby はソースビルドなので初回は時間がかかる)
- [ ] 2 つの案件ディストリで同時に `docker compose up` して衝突しないこと、Windows のブラウザから `localhost:<port>` で見られること
- [ ] `laravel new` / `rails new` / `spring init` で雛形を作り、Sail と Testcontainers が rootless Docker で動くこと
- [ ] 2 台の PC で `case-join` → A で `ws handoff push` → B で `ws handoff pull`。ペインが会話の続きから再開すること(`claude --continue` に agmsg の指示を渡せるかを含めて)
- [ ] A を終了させたまま B で `ws handoff pull --takeover` → `ws handoff gc` で置き去りが片付くこと
- [x] WSL から `op.exe` を呼んだときの承認の単位 → WSL セッションごとに 1 回 (2026-11-29。詳細は docs/secrets.md)
- [x] `op item create` に JSON を stdin で渡す方法と、`op vault delete` の権限 → 個人アカウントで可。`--title` 形式は stdin が端末でないと失敗するため、JSON 方式に統一 (2026-11-29)
- [x] `tests/smoke.sh` (従来 106 項目・1Password 132 項目。org の全リポ `all: true` と個人アカウントの案件を含む) が Ubuntu 26.04.1 (uutils coreutils 0.8 / sudo-rs) の WSL 上で全項目通過 (2026-11-29)
- [ ] 各フレームワークの dotenv が名前付きパイプ(`deliver: fifo`)を読めるか
- [ ] `ssh.exe` + 1Password エージェントで、リポごとに鍵を切り替えられるか。`op-ssh-sign-wsl.exe` の置き場所

### 前提と注意

- herdr と agmsg は公開ドキュメントの CLI 仕様に合わせたもので、実機では未検証。
- すべての案件ディストリは 1 つの WSL 仮想マシンを共有するため、同時に動かす案件数に合わせて `.wslconfig` の `memory` を決める。
- マスター age 秘密鍵を失うと、PC を失ったときの復旧や新しい PC の参加ができない。
- worklog と R2 は案件をまたいで残る。顧客情報の持ち出し規定がある場合は、置き場所(会社 org / 会社の Cloudflare アカウント)を先に決める。

Sources: [herdr](https://github.com/ogulcancelik/herdr) · [herdr CLI reference](https://herdr.dev/docs/cli-reference/) · [agmsg](https://raw.githubusercontent.com/fujibee/agmsg/main/README.md) · [gh repo delete](https://cli.github.com/manual/gh_repo_delete) · [restic と R2](https://linuxjunkies.org/guides/offsite-backups-to-b2-r2-s3) · [Obsidian と WSL の問題](https://forum.obsidian.md/t/obsidian-windows-claude-code-wsl2-sharing-one-vault-best-filesystem-architecture/116078) · [Cloudflare OS](https://github.com/cloudflare/cloudflare-os) · [Ubuntu 26.04 の変更](https://discourse.ubuntu.com/t/from-lts-to-lts-two-years-of-foundations-work-on-ubuntu/81259) · [WSL systemd](https://learn.microsoft.com/en-us/windows/wsl/systemd)
