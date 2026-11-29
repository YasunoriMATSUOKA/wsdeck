---
name: kaizen
description: タスクのログから仕組みの改善点を見つけて wsdeck-private に draft PR を自律的に作り、人間側の慣習・知識・経験の弱点については改善計画を提案する。「改善」「振り返り」「kaizen」で使う。/eod から呼ばれる。
---

# 継続的改善 (kaizen)

## 0. 入力
- `ws kaizen collect --date <date>` が出す `~/work/state/eod/<date>/kaizen-evidence.md`
  (ws の失敗・使用回数、全 journal、やり直し/ブロックの兆候、リードタイム、未マージの kaizen PR)
- 必要なら close 済みタスクの `logs/agmsg.md` / `logs/pane-*.txt`、`~/work/worklog/growth/plan.md`、過去の `~/work/case/kaizen/*.md`

## 1. 観察を3種類に分ける (根拠のない推測はしない。各項目に「いつ・何回」を付ける)
- **A. 仕組み**: ws / スキル / テンプレ / CLAUDE.md / hq ルール / case-template の不足・誤り・手数の多さ
- **B. 人間の慣習**: 指示の粒度、レビュー待ちの溜め方、Issue 化の判断、close し忘れ、日中の介入頻度 など
- **C. 知識・経験**: 同じ種類の調査・質問・やり直しが繰り返される領域

## 2. A → PR (自律)
1. 予算確認: `ws kaizen budget` が 0 なら PR は作らず、提案だけ記録する。
2. 重複確認: evidence の「既存の未マージ kaizen PR」と同趣旨なら作らない (既存 PR にコメントで根拠を追記してよい)。
3. `cd ~/work/framework && git fetch origin && git switch -c kaizen/<date>-<slug> origin/main`
4. 変更は最小に。`wsdeck.yaml` の `kaizen.allow_paths` の中だけ、`deny_paths` は触らない。秘密・案件名・顧客名・コード片を入れない。
5. `tests/smoke.sh` を実行し通ること。通らなければ PR にしない。
6. commit → `git push -u origin HEAD` →
   `ws gh personal pr create -R <framework_repo> --draft --label kaizen --title "kaizen: <要約>" --body-file <templates/kaizen-pr.md を埋めたもの>`
   (ラベルが無ければ `ws gh personal label create kaizen -R <framework_repo>` を先に)
   **framework はツール由来なので必ず個人アカウント**。素の `gh` は案件アカウントなので使わない。push は owner で自動的に個人アカウントになる。
7. **マージはしない**。汎用的な改善で公開版にも入れるべきものは PR 本文に「upstream 候補」と書く (公開リポへの反映は人間が行う)。
8. `git switch main` で戻す。

## 3. B・C → 改善計画 (提案)
- `~/work/worklog/growth/plan.md` を更新 (無ければ `~/work/framework/templates/growth.md` から作る)。テーマは最大3つ。既存テーマは根拠の回数を更新し、改善したら「履歴」へ移す。
- **一般化して書く**: 案件名・顧客名・コード・数値は書かない (worklog は案件横断で残るため)。
- 知識・経験の補強は「何を・どれくらい・どうなれば完了」まで具体的に。1週間でできる量に。

## 4. 記録と報告
- `~/work/case/kaizen/<date>.md`: A/B/C の観察、作った PR の URL、見送った理由。
- 人間への報告は 5 行以内: 作った PR / 見送った改善 / 今週意識してほしい習慣 1 つ / 学習テーマ 1 つ。
