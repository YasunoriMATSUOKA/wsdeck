# 秘密情報 (1Password バックエンド)

`secrets.backend: op` にすると、GitHub トークン・SSH 鍵・R2 鍵・restic パスワード・age 鍵は 1Password にだけ置かれます。ローカルのディスクには生の値を書きません。値は使う瞬間に Windows の `op.exe` (`ws-op` 経由) で取り出し、プロセスの環境変数と RAM 上の短期キャッシュにだけ載せます。

## 何をどこに置くか

| 秘密 | 1Password の項目 (既定) | 使う人・場面 |
|---|---|---|
| 個人アカウントの PAT | `op://wsdeck/github-personal/token` | ws / gh シム / git credential helper (ツール由来のリポ) |
| 個人の削除用 PAT (任意) | `secrets.refs.github_personal_admin` | `ws case end` の vault 削除だけ。普段のトークンに `delete_repo` を持たせない |
| 案件アカウントの PAT | `op://wsdeck-case-<name>/github-case/token` | 同上 (案件 org のリポ) |
| SSH 鍵 (署名・ssh 接続用) | `github-personal-ssh` / `github-case-ssh` | 秘密鍵は 1Password から出ない。公開鍵だけを読む |
| R2 鍵 | `op://wsdeck/r2-backup/{username,credential}` | restic / rclone (環境変数で渡す) |
| restic パスワード | `op://wsdeck-case-<name>/restic/password` | `ws case init` が生成 |
| age 鍵 (sops 用) | `op://wsdeck-case-<name>/age-key/password` | `ws case init` が生成。SOPS_AGE_KEY (環境変数) で sops に渡す |
| .env の値 | 案件 vault の任意の項目 | テンプレの `{{ op://... }}` から `ws run` / `ws env sync` が取り出す |

案件の vault (`wsdeck-case-<name>`) は、案件終了時 (`ws case end`) に vault ごと削除され、削除報告書に記録されます。vault を作る権限が無いアカウントでは、既存の vault を `secrets.op_vault` に指定し `op_vault_shared: true` にしてください。その場合はタグ `case=<name>` の付いた項目だけを削除します。

## 案件アカウントの PAT に持たせる権限
hq とワーカーが案件 org で行う操作に合わせて付けます。足りないと、その操作だけ人間の手作業待ちになります。

| 権限 (fine-grained PAT のリポジトリ権限) | 使う場面 |
|---|---|
| Contents: Read and write | clone / push / タグの作成 |
| Pull requests: Read and write | PR の作成・コメント・マージ |
| Issues: Read and write | Issue の起票・進捗コメント |
| Actions: Read and write | 失敗したジョブの Re-run、`workflow_dispatch` の手動実行。Read だけだと、不安定なテストの再実行やリリースのやり直しを hq ができない |
| Workflows: Read and write | `.github/workflows/` を変更する PR を push するとき |

- `gh pr create` が GraphQL の `createPullRequest` で拒否されることがあります。そのときは REST API で作れます: `gh api repos/<org>/<repo>/pulls -f title=... -f head=... -f base=... -f body=...`。
- 組織のパッケージ (ghcr) の一覧を読むには、別に `read:packages` 相当の権限が要ります。

## .env: 1Password に寄せる / 例外として生の値を置く

`case.yaml` の `repos.<alias>.env[]` は、置き場所 (`from`) と配り方 (`deliver`) の 2 軸で書きます。

```yaml
env:
  # 既定: 1Password を参照するテンプレを、実行時に環境変数として注入 (ファイルなし)
  - { dst: .env, from: op, template: env/api.env.tpl, deliver: run }
  # 名前付きパイプ: .env のパスは在るが中身はディスクに無い。読まれるたびに 1Password から渡す
  - { dst: .env, from: op, template: env/api.env.tpl, deliver: fifo }
  # 例外: 平文ファイルを置く / 1Password に置かない → 理由と期限が必須
  - { dst: .env, from: op, template: env/api.env.tpl, deliver: file,
      exception: { reason: "docker compose の env_file が実ファイルを要求", approved: "2026-11-29 自分", expires: "2027-03-31" } }
  - { src: .env, dst: .env, from: sops, deliver: file,
      exception: { reason: "契約で第三者 SaaS への保管が不可", approved: "2026-11-29 先方 PM 了承", expires: "2027-03-31" } }
```

- テンプレ (`env/*.tpl`) は案件 vault (= 案件リポ) に置きます。値ではなく `{{ op://vault/item/field }}` という参照だけを書くので、コミットして構いません。
- `deliver: file` と `from: sops` は「例外」です。`exception.reason` が無い、または `expires` が過ぎている場合、`ws env sync` は配布せず、過去に配布した平文ファイルを削除します。
- `ws secrets audit` は例外の一覧 (EXC)、期限切れ・理由なし (NG)、ディスク上の平文 (FILE) を表示します。`ws eod` は毎日これを実行し、結果を `state/eod/<日付>/secrets-audit.txt` に残します。
- `from: sops` の暗号文は従来どおり `~/work/secrets/` (R2 へバックアップ) に置きます。復号に使う age 鍵は 1Password から取り出します。

### 配り方の選び方

| 配り方 | 向いている場面 | 注意 |
|---|---|---|
| `run` (既定) | 開発サーバー・テスト・マイグレーション (`ws run -- php artisan serve`、`ws run -- bin/rails s`、`ws run -- ./mvnw spring-boot:run`、`ws run -- uv run pytest`) | dotenv 系ライブラリ (phpdotenv・Ruby dotenv・python-dotenv・Vite 等) は既存の環境変数を上書きしないので、`.env` が無くても動きます。コマンドを必ず `ws run` 経由で起動する必要があります |
| `fifo` | `.env` を「ファイルとして」読むツール | 同時に 1 つの読み手しか想定していません。サイズを見て空と判断するツールや、ファイルを監視するツールでは動きません。Docker のバインドマウントにも使えません。配り手が止まっているとパイプを開いた側が待ち続けるため、シェル起動時と `ws env sync` で自動起動し、`ws env serve stop` でパイプごと消します。ツールごとに動作確認してから使ってください |
| `file` (例外) | `docker compose` の `env_file:`、IDE の実行構成、ツールが実ファイルを要求する場合 | 平文がディスクに残ります (600、git の除外設定済み、worktree を消すと一緒に消える)。理由と期限が必須です |

値をファイルに展開する操作は、`run` でも平文を作ってしまいます。例: `php artisan config:cache` (`bootstrap/cache/config.php`)、Next.js の `NEXT_PUBLIC_*` のビルド時埋め込み、`env > file` によるデバッグ出力。audit は Laravel の設定キャッシュを検出して警告します。エージェント向けのルール (task-CLAUDE.md の 5) で、こうした操作を禁止しています。

## 設計段階で想定した制約と対策

### WSL と 1Password の組み合わせ

1. **WSL 内の Linux 版 op はデスクトップアプリと連携できない。** そのため Windows の `op.exe` を WSL から呼びます。`appendWindowsPath=false` なので、`ws-op` が既知の場所 (WinGet の Links / Program Files) から探します。見つからない場所に入れた場合は `WSDECK_OP` で指定します。
2. **WSL の環境変数は Windows のプロセスに渡らない。** `ws-op` が `OP_*` を WSLENV に載せて転送します。秘密の値は環境変数で渡さず、stdout で受け取ります。
3. **`op.exe` は WSL のパス (`/home/...`) を読めない。** テンプレは stdin で渡します (`op inject < tpl`)。`op item create` も JSON を stdin で渡します。
4. **`op.exe run` は Windows 側でコマンドを実行してしまう。** `ws-op run` は禁止し、代わりに `ws run` (WSL 内で注入して exec) を使います。
5. **WSL の interop が切れると `.exe` を起動できない** (systemd 有効時に起こることがあります)。`ws secrets status` が interop を点検します。直らない場合は `wsl --shutdown` で WSL を再起動してください。

### 承認ダイアログと並行エージェント

6. **CLI の承認は端末セッション単位。** 10 分使わないと失効し、12 時間で必ず失効します。アプリをロックすると取り消されます。WSL から `op.exe` を呼ぶと、呼び出しごとに承認を求められることがあります。並行するエージェントや `git fetch` のたびに Windows Hello が出ないよう、取り出した値は `$XDG_RUNTIME_DIR` (tmpfs = RAM) にだけキャッシュします。有効期間は `cache_ttl`、既定は 600 秒です。tmpfs でなければキャッシュしないので、ディスクには書きません。WSL を停止すると消えます。
   - 朝に `ws secrets unlock` を実行すると、1 回の承認で当日分をキャッシュに載せます。席を離れるときは `ws secrets lock` で消せます。
   - 引き換えに、キャッシュは同じユーザーのプロセス (= エージェント) から読めます。エージェントはもともと ws 経由でトークンを使えるので、権限は増えません。気になる場合は `cache_ttl: 0` にしてください。
7. **誰も承認しないと固まる。** 無人の `ws eod` や夜間のエージェントが該当します。`ws-op` は `timeout` 秒 (既定 90) で諦め、原因を表示します。エージェントには「承認待ちなら再試行せず hq に返す」というルールを入れています。無人で完走させたい場合は、`ws secrets unlock` 済みで、`cache_ttl` が実行時間を覆っている必要があります。
8. **Windows Hello が無いと生体認証は使えない。** RDP 越しでは承認ダイアログが閉じられる、という報告もあります。リモート作業ではマスターパスワードで承認してください。
9. **サービスアカウント (`OP_SERVICE_ACCOUNT_TOKEN`) は既定では使いません。** トークン自体がローカルに置く生の値になるためです。使う場合は例外として扱い、`ws secrets audit` に警告を出させます。

### GitHub

10. **gh はログインすると平文トークンを `~/.config/gh/hosts.yml` に保存する** (WSL には通常キーリングがありません)。op では `gh auth login` を使いません。PAT を 1Password に置き、呼び出しごとに `GH_TOKEN` で渡します (`ws gh` / gh シム / credential helper)。audit は `hosts.yml` のトークンを NG にします。移行時は `ws secrets migrate` が gh のログインを消します。
11. **エージェントは素の `gh` を呼ぶ。** `~/.local/bin/gh` のシムが、対象リポの owner (`-R` かカレントの remote) から、案件か個人かを選んでトークンを渡します。対応表に無い owner には何も渡しません。`gh auth switch` に頼らないので、並行作業でアカウントが入れ替わる事故も起きません。
12. **OAuth の Web ログインのトークンは 1Password に置けない** (gh が自分で保存し、更新するため)。PAT を使います。fine-grained PAT が推奨ですが、次の場面では classic PAT が必要になったり、手続きが要ったりします。
    - 契約元の org が fine-grained PAT を許可していない、または承認制にしている。
    - SAML SSO の org では、PAT ごとに SSO の承認が必要です。
    - EMU (Enterprise Managed Users) の org では、契約元が発行したアカウントの PAT しか使えません。
    - PAT の期限を契約期間に合わせ、期限切れは `ws accounts status` で検出します。
13. **案件 vault の削除には `delete_repo` が必要。** 普段のトークンに持たせず、`github_personal_admin` を `ws case end` でだけ使えます。

### git と SSH

14. **既定の転送は HTTPS** (credential helper が owner 別のトークンを 1Password から取る)。SSH の場合、1Password の SSH エージェントは WSL から `ssh.exe` 経由で使います。ただし `core.sshCommand` による鍵の選択は「そのリポの設定」でしか効きません。そのため、`npm` / `bundler` / `composer` / `cargo` などの git 依存の取得、`rsync` / `scp`、`docker build --ssh`、コンテナ内の git には効きません。初回起動で `url.https://github.com/.insteadOf git@github.com:` を設定し、ssh の URL も owner 別の HTTPS 認証に寄せます。
15. **ssh を使う場合 (`secrets.ssh.transport: ssh`)**:
    - 案件と個人で鍵を分けるため、公開鍵ファイルを Windows 側 (`%USERPROFILE%\.ssh\wsdeck\<login>.pub`) に置きます。これは秘密ではありません。リポごとに `ssh.exe -o IdentitiesOnly=yes -i <pub>` を設定します。GitHub は最初に通った鍵のアカウントとして扱い、サーバー側には試行回数の上限があるため、鍵を 1 本に絞る必要があります。
    - `known_hosts` は Windows 側のものが使われます。
    - Linux の `ssh` をそのまま使いたいツールには、npiperelay + socat で `SSH_AUTH_SOCK` を中継する方法がありますが、既定では採用しません。追加の exe が必要で、自前で中継を管理することになるためです。
16. **コミット署名 (`secrets.ssh.signing: true`)** は `op-ssh-sign-wsl.exe` に任せます。エージェントが頻繁にコミットすると、承認が多くなりがちです。また、案件アカウント側に署名鍵として登録しないと Verified になりません。既定は off です。

### 端末の引き継ぎと案件終了

17. **端末の参加 (`ws case join`) では、マスター鍵の貼り付けが不要になります。** age 鍵とバックアップの鍵は 1Password が端末間で同期するためです。PC を失った場合は、1Password.com でその端末のセッションを無効化してください。
18. **案件終了 (`ws case end`)** では、R2・worklog・GitHub に加えて、1Password の案件 vault も削除します。1Password の削除済み項目の保持期間は 1Password 側の仕様に従います。削除報告書では、アプリで完全に消えたことを確認する欄を残しています。

### 1Password に置けないもの (ローカルに残る生の値)

- Claude Code / Codex のログイン情報 (`~/.claude/.credentials.json`、`~/.codex/auth.json`)。各 CLI の仕様によるものです。案件ディストリごと削除します。
- `docker login` / `.npmrc` / composer / Maven / Gradle などの資格情報は、各ツールの資格情報ヘルパーが無い限り平文になります。audit が警告します。

## コマンド

```
ws secrets status      # op.exe・interop・キャッシュ・各参照が読めるか
ws secrets unlock      # 1 回の承認で当日分を RAM キャッシュへ
ws secrets lock        # キャッシュ消去 + fifo の配り手を停止
ws secrets refresh     # キャッシュだけ消去。1Password の値を更新した直後に (古い値が cache_ttl の間残るため)
ws secrets audit       # ローカルの生の秘密・例外の点検 (NG で非 0)
ws secrets init        # 案件の vault と restic / age-key を作る (case init が実行)
ws secrets migrate     # local → op 移行後に、ローカルの生の値を消す
ws run -- <cmd...>     # worktree の env を注入して実行
ws env serve start|stop
```

## 実機で確認済み (2026-11-29, Windows 11 + WSL 3.0.5 + Ubuntu 26.04.1 + op 2.42.0 / winget 版 1Password 8.12)

- **承認の単位**: WSL セッション (`wsl.exe` の起動) ごとに 1 回。同じセッションから起動した別プロセス (`setsid` も含む) には承認が引き継がれ、2 回目以降は約 3 秒で返る。別の `wsl.exe` から呼ぶと再び承認が出る。→ `cache_ttl` (既定 600) は、別ターミナルや無人実行で承認をやり直さないためのものとして維持。
- **複数アカウント**: 複数の 1Password アカウントにサインインしていると、`--account` も `OP_ACCOUNT` も無い呼び出しは `multiple accounts found` で全て失敗する。`secrets.op.account` を必ず設定する (`ws secrets status` が NG を出し、`ws-op` が案内する。`case-firstboot.sh` は起動時に選ばせる)。`OP_ACCOUNT` は WSLENV で op.exe に届く。
- **stdin**: op は stdin が端末でないと、`item create --title … --generate-password` でも JSON を読みに行く。`/dev/null` なら `invalid JSON in piped input` で失敗し、開いたままのパイプなら固まる。→ 項目は常に JSON を stdin で渡して作る (restic も age-key も)。stdin を使わない呼び出しは `op_call` が `/dev/null` を渡す。
- `item create` (JSON を stdin)、`item list --tags … --format json` (`.id` あり)、`read --no-newline`、`vault create` / `vault delete` (個人アカウント) は期待どおり。
- `op.exe` は WinGet の `Links\op.exe` (シンボリックリンク) で見つかる。winget 版のデスクトップアプリは MSIX なので、`op-ssh-sign-wsl.exe` は `%LOCALAPPDATA%\Microsoft\WindowsApps\` にあり、WSL から起動できる。

## 未検証 (実機で確認すること)

- チームアカウント (Business) で、vault を作る権限が無い場合の `op_vault_shared`。
- 各フレームワークの dotenv が名前付きパイプを読めるか。python-dotenv は対応済みと公表されています。それ以外は `deliver: fifo` に切り替える前に確認してください。
- `ssh.exe` + 1Password の SSH エージェントで、リポごとに鍵を切り替えられるか。
