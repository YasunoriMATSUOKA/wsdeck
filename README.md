# wsdeck

Claude Code / Codex などの CLI エージェントを [herdr](https://herdr.dev) と [agmsg](https://github.com/fujibee/agmsg) で並列に動かし、
**1案件 = 1 WSL ディストリ** で複数 GitHub org × 複数リポを扱うための作業基盤。
Linux / macOS (Ubuntu 26.04・Raspberry Pi OS 64bit・Apple Silicon の Mac) では **1案件 = 1 フォルダ** で同じことができる → [docs/hosts.md](docs/hosts.md)

- 案件開始: ベースディストリを複製 → テンプレから private な案件リポ (= Obsidian vault) を作成
- 日中: 司令塔 (hq) ペインに指示を集約、タスク×リポ×レーン単位の git worktree でワーカーが並行作業
- 一日の終わり: `/eod` = R2 バックアップ → 日報 → Issue 進捗コメント (承認制) → 改善 PR と成長計画 (kaizen)
- 案件終了 (= 契約終了・全データ削除): R2・worklog の案件データ・案件リポを完全削除 → 各 PC のディストリ削除 → 契約元に出せる削除報告書
- 端末間の引き継ぎ: `ws handoff push` / `pull` (未 commit の作業・データ・会話の続きまで)
- 秘密情報: 1Password バックエンド (`secrets.backend: op`) なら GitHub トークン・SSH 鍵・バックアップ鍵・.env の値をローカルに置かない。
  事情があるものだけ理由と期限つきの例外として平文を許可 → [docs/secrets.md](docs/secrets.md)

## 構成
```
Windows
 ├ wsdeck.ps1                 ディストリの作成/復元/削除、Windows Terminal プロファイル
 ├ Obsidian/case-<name>/      案件 vault の Windows 側 clone (Obsidian Git で同期)
 └ WSL: case-<name> (1案件)
     ~/work/framework  wsdeck-private の clone
     ~/work/case       案件リポ (= vault)       ── GitHub (private) ── 終了時に削除
     ~/work/worklog    個人の永続リポ           ── GitHub (private)
     ~/work/mirrors    bare ミラー (org/repo)
     ~/work/tasks      worktree (使い捨て)
     ~/work/data       データ (git 外)          ─┐
     ~/work/secrets    sops+age (例外分のみ)     ├ restic → Cloudflare R2 (private)
     ~/work/state      agmsg DB・イベントログ   ─┘
```

## はじめに
1. [docs/repos.md](docs/repos.md) で4つのリポを用意
2. Windows: `wsl --install -d Ubuntu-26.04` → 中で `bootstrap/base-setup.sh` → `windows\wsdeck.ps1 base-export`
3. `windows\wsdeck.ps1 case-new <name>` → `~/work/case/case.yaml` を編集 → `ws case sync` → `ws hq`

コマンド一覧は `ws help`。テストは `tests/smoke.sh` と `WSDECK_TEST_BACKEND=op tests/smoke.sh` (外部サービスは偽物に差し替えて実行)。

## ライセンス
MIT
