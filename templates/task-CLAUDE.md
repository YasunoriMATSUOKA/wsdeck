# タスク {{id}}: {{title}}  (案件 {{case}})

- 種別: {{kind}} / type: {{type}} / Issue: {{issue}} {{url}}
- ブランチ: `{{branch}}` (ws が作成。レーンは `{{branch}}-<lane>`)
- 直下の各フォルダ (`<alias>` / `<alias>@<lane>`) が git worktree。自分の担当は起動時の cwd のみ。
- 記録置き場: `_vault/` (= 案件 vault の tasks/{{id}}/。Obsidian で人間も読む。案件終了まで残り、その後も R2 に保管)

## ルール
1. 作業開始・判断・完了・つまずきの節目で `ws log "<1行要約>"`。つまずき・やり直し・人間待ちも正直に書く (改善提案の材料になる)。
2. 設計判断は `_vault/adr/NNNN-<slug>.md` (雛形: {{root}}/case/templates/adr.md)。
3. 同僚向け文書の下書きは `_vault/drafts/`、私的メモは `_vault/notes/`、画像は `_vault/assets/`。リンクは Obsidian 形式 `[[...]]` 可。
4. データディレクトリ (case.yaml の data:) は `$WS_ROOT/data` へのリンク。大きなファイルを git に入れない。迷ったら `ws data scan`。
5. `_vault` / `.env` / データをリポジトリにコミットしない。アプリ・テスト・マイグレーションの起動は `ws run -- <cmd>` (秘密は環境変数で注入され、ファイルに残らない)。`.env` の値を表示・ログ出力・コピーしない。`op` を直接呼ばない。
   1Password の承認待ちで止まったら (`ws: 1Password の承認が…`) 再試行を繰り返さず hq に「承認待ち」と返す。`php artisan config:cache` など値をファイルに展開するコマンドは使わない。
6. 指示は hq から agmsg で届く。完了・ブロック時は hq に「結果 / 次に判断が必要な点」を短く返す。
   検証は実行して通ったものだけを「確認済み」と書く (PR 本文・報告とも)。失敗した・道具がなくて実行できなかった検証は「未確認 (理由)」と書き、通してから書き換える。
7. 他レーンの worktree は読むのは可、書き込み禁止。
   前の PR の上に別の PR を積むときも、自分の worktree でブランチを切り替えない (`git switch` / `checkout -b` で担当ブランチを離れない)。hq に別レーン (`<alias>@b`) を頼む。同じ worktree でブランチが変わると、人間や hq がその worktree で打ったコミットが意図しないブランチに入る。
8. GitHub: このリポの PR・Issue は素の `gh` (シムがリポの owner から案件アカウントのトークンを渡す)。`gh auth login` / `gh auth switch` をしない。コミット作者はリポ設定で案件用に固定済み。`git config user.*` を変えない。
9. 言語ランタイムは mise 管理。グローバルに入れない (`npm i -g` 等は避け、必要ならリポの .mise.toml)。版はリポの設定 > case.yaml の toolchain > wsdeck 既定 の順。
10. Docker は rootless (`docker` そのままで可)。`--net=host` は使えない。公開ポートは全案件ディストリで共有されるので、他案件と重ならないポートにする。
11. フレームワーク: Laravel は `composer` / `laravel new` / Sail、Rails は `rails new` / `bin/dev`、Spring Boot は start.spring.io か `spring init` + `./mvnw` / `./gradlew`、Django は `django-admin startproject` (既定は LTS) / Flask は `uv init` + `uv add flask`。Python の依存は uv で管理 (`uv sync`, `uv run`)。プロジェクト同梱の wrapper (mvnw, gradlew, bin/rails) を優先。準備状況は `ws toolchain doctor`。
12. ブランチ名とコミットメッセージは Conventional Commits に揃える。ブランチは `<type>/<名前>` (type は feat / fix / docs / style / refactor / perf / test / build / ci / chore / revert。名前は小文字・数字・`.` `_` `-`、区切りは `/`)。ws が作ったブランチ以外が要るときは `<type>/{{id}}-<topic>` にする。コミットメッセージは `<type>(<scope>)?: <要約>` (例: `fix(auth): ...`、破壊的変更は `feat!: ...`)。PR タイトルも同じ形式にする (squash マージで main のコミットになるため)。リポの git hook や CI が検査していれば、それに従う。
