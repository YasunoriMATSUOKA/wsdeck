# private/ (公開リポでは空)

wsdeck-private (公開リポを複製した private リポ) でだけ中身を持つディレクトリ。

- `wsdeck.yaml` — 個人設定 (`config/wsdeck.yaml.example` を参照)
- `skills/` — 自分専用のスキル (install.sh が ~/.claude/skills にリンク)
- `templates/` — 自分用テンプレの上書き

公開リポへ改善を戻すときは private/ を含めないこと (`ws`-upstream 手順は docs/upstream.md)。
