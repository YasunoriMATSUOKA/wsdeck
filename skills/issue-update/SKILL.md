---
name: issue-update
description: その日に動きのあった Issue タスクごとに進捗要約コメントを作り、案件 vault に markdown で保存し、人間の承認後に GitHub Issue に投稿する (複数 org 対応)。必要なら同僚をメンションする。/eod から呼ばれる。
---

# Issue 進捗コメント

1. digest (`$WS_ROOT/state/eod/<date>/digest.md` か `ws digest`) の JSON 行で `kind == "issue"` を対象にする。`issue` は `org/repo#N` 形式。
2. テンプレート `$WS_ROOT/case/templates/issue-comment.md` を埋める。読み手は同僚。
   - `notes/` の私的メモ・生ログ・内部の迷いは貼らない。成果・決定・次の一手・依頼だけ。ADR は要旨1行。PR はリンク。
3. メンション: task.json の `mentions` + journal 中の依頼 + `case.yaml` の `mentions_default`。名前→GitHub ID は `case.yaml` の `people`。解決できない名前は人間に聞く。依頼とセットのときだけ `@id`。
4. `$WS_ROOT/case/tasks/<id>/comments/<date>.md` に保存。
5. **投稿前に一覧で人間に提示** (Issue・メンション先・冒頭)。承認されたものだけ:
   `ws gh case issue comment <N> -R <org/repo> --body-file <file>` (案件 org は必ず案件アカウント)
6. 返った URL を末尾に `<!-- posted: <url> -->` で追記。`ws log <id> "Issue に進捗コメント投稿"`。同日に posted 済みなら差分のみ別コメントにするか人間に確認。
