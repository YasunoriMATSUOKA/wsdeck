---
name: kaizen
description: タスクのログから仕組みの改善点を見つけて wsdeck-private に draft PR を自律的に作り、人間側の慣習・知識・経験の弱点については改善計画を提案する。「改善」「振り返り」「kaizen」で使う。/eod から呼ばれる。
---

# 継続的改善 (kaizen)

## 0. 入力
- `ws kaizen collect --date <date>` が出す `$WS_ROOT/state/eod/<date>/kaizen-evidence.md`
  (ws の失敗・使用回数、全 journal、やり直し/ブロックの兆候、リードタイム、未マージの kaizen PR)
- 必要なら close 済みタスクの `logs/agmsg.md` / `logs/pane-*.txt`、`$WS_ROOT/worklog/growth/plan.md`、過去の `$WS_ROOT/case/kaizen/*.md`

## 1. 観察を3種類に分ける (根拠のない推測はしない。各項目に「いつ・何回」を付ける)
- **A. 仕組み**: ws / スキル / テンプレ / CLAUDE.md / hq ルール / case-template の不足・誤り・手数の多さ
- **B. 人間の慣習**: 指示の粒度、レビュー待ちの溜め方、Issue 化の判断、close し忘れ、日中の介入頻度 など
- **C. 知識・経験**: 同じ種類の調査・質問・やり直しが繰り返される領域

## 2. A → PR (自律)
A の改善は件数を絞らず、見つかったものを**その日のうちに全て** PR にする (1 改善 = 1 PR)。見送るのは下の 1 (重複) と 4 (テスト不通過) に当たるときだけ。
1. 重複確認: evidence の「既存の未マージ kaizen PR」と同趣旨なら作らない (既存 PR にコメントで根拠を追記してよい)。
2. `cd "$WS_ROOT/framework" && git fetch origin && git worktree add -b kaizen/<date>-<slug> /tmp/wsdeck-kaizen-<slug> origin/main` し、以降はその worktree で作業する。framework のチェックアウトは複数の案件から共有されている (他案件の /eod が同時に動くことがある) ため、`git switch` でブランチを切り替えない。
3. 変更は最小に。`wsdeck.yaml` の `kaizen.allow_paths` の中だけ、`deny_paths` は触らない。秘密・案件名・顧客名・コード片を入れない。
4. `tests/smoke.sh` を実行し通ること。通らなければ PR にしない。
5. commit → `git push -u origin HEAD` →
   `ws gh personal pr create -R <framework_repo> --draft --label kaizen --title "kaizen: <要約>" --body-file <templates/kaizen-pr.md を埋めたもの>`
   (ラベルが無ければ `ws gh personal label create kaizen -R <framework_repo>` を先に)
   **framework はツール由来なので必ず個人アカウント**。素の `gh` は案件アカウントなので使わない。push は owner で自動的に個人アカウントになる。
6. **マージはしない**。汎用的な改善 (private/ を含まないもの) は、公開版にも同じ PR を作る。手順は docs/repos.md の「改善を公開版へ戻す」(別 worktree で行う)。private 側の PR 本文に公開版の PR の URL を書く。
7. `git worktree remove /tmp/wsdeck-kaizen-<slug>` で片付ける。

## 3. B・C → 改善計画 (提案)
- `$WS_ROOT/worklog/growth/plan.md` を更新 (無ければ `$WS_ROOT/framework/templates/growth.md` から作る)。テーマは最大3つ。既存テーマは根拠の回数を更新し、改善したら「履歴」へ移す。
- **一般化して書く**: 案件名・顧客名・コード・数値は書かない (worklog は案件横断で残るため)。
- 知識・経験の補強は「何を・どれくらい・どうなれば完了」まで具体的に。1週間でできる量に。

## 4. 記録と報告
- `$WS_ROOT/case/kaizen/<date>.md`: A/B/C の観察、作った PR の URL、見送った改善とその理由 (重複・テスト不通過のみ)。
- 人間への報告は 5 行以内: 作った PR (全件) / 見送った改善 (重複・テスト不通過のみ) / 今週意識してほしい習慣 1 つ / 学習テーマ 1 つ。
