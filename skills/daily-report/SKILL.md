---
name: daily-report
description: 案件ディストリで、その日の作業記録 (journal・commit・PR) から markdown の日報を作る。案件 vault と worklog の両方に保存し、複数案件の日報を1本にまとめる。「日報」「今日のまとめ」で使う。/eod から呼ばれる。
---

# 日報作成

1. 対象日 (既定: 今日)。`$WS_ROOT/state/eod/<date>/digest.md` があればそれを、なければ `ws digest <date>` を素材にする。
2. テンプレート `$WS_ROOT/case/templates/daily.md` の見出し構成をそのまま使う。
   - **取り組んだこと**: digest の `## <task id>` ごとに `### <task id> <title>`。journal と commits を成果の言葉で 3〜5 行。Issue/PR はリンク。quick タスクも含める。
   - **決定事項・ADR**: journal の判断と「更新された記録」の adr。Obsidian リンク `[[tasks/<id>/adr/...]]` で。
   - **明日やること**: active tasks と未完了事項からチェックボックス。
   - 素材にない事実は書かない。不明は「(要確認)」。
3. 保存先 (2か所):
   - 案件 vault: `$WS_ROOT/case/daily/<date>.md`
   - worklog: `$WS_ROOT/worklog/cases/<case名>/daily/<date>.md` (同じ内容。案件のものは必ず cases/<case名>/ の下に置く = 案件終了時に履歴ごと消せる)
4. 結合版 (社内提出用): `git -C "$WS_ROOT/worklog" pull` の後、`$WS_ROOT/worklog/cases/*/daily/<date>.md` を「## <案件名>」見出しで連結し
   `$WS_ROOT/worklog/daily/<date>.md` に書く。daily/ は git 管理外 (毎回生成) なので、終了した案件の内容は残らない。
5. `ws sync` (case と worklog を commit & push)。人間には保存先と 3 行サマリだけ返す。
