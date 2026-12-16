---
name: eod
description: 一日の終わりの定例。バックアップ・ミラー更新・素材集約 (ws eod) の後、日報 → Issue 進捗コメント → 改善提案 (kaizen) を順に実行する。「EOD」「今日は終わり」「定例」で使う。
---

# End of Day

hq ペインで実行する。人間の承認が要るのは Issue 投稿だけ (PR は draft で自律作成)。

1. `ws eod` を実行。最後の行が素材ディレクトリ (`$WS_ROOT/state/eod/<date>`)。
   - 日付が変わった後 (0〜4 時台) に締めるときは、作業した日を指定する: `ws eod --date <前日>`。以降の `<date>` もすべてその日にする (日報・kaizen も同じ)。
   - `backup.txt` が failed なら最初に人間へ知らせ、`ws backup ls` で直近の成功日時を添える (処理は続ける)。
   - `data-scan.txt` に大きな未 ignore ファイルがあれば、case.yaml の data: 追加か .gitignore を提案する。
2. active なワーカーに「今日の作業を `ws log` で締めて」と agmsg で依頼し、`herdr agent wait <pane> --until done --timeout 120000` で待つ (待ちすぎない)。その後 `ws digest <date> > "$WS_ROOT"/state/eod/<date>/digest.md` で素材を作り直す (`ws digest` は標準出力に出すだけで、ファイルは更新しない)。
3. `/daily-report`
4. `/issue-update` (投稿は承認制)
5. `/kaizen`
6. `ws sync` と `ws self status` (framework が behind なら `ws self update` を提案)。
7. **別端末で続けるか人間に聞く** (「明日は別の PC で続けますか?」)。はいなら最後に `ws handoff push`:
   未 commit・未 push の作業を束ねて R2 へ上げ、ペインを止め、ロックを解放する。翌日その端末で `ws handoff pull`。
   いいえなら何もしない (ロックはこの端末のまま)。
8. 人間への最終報告 (10行以内): 日報の保存先 / 投稿したコメント数 / 作った PR / 明日の最初の一手 / バックアップ結果 / handoff した場合はその ID と「翌日 ws handoff pull」。
