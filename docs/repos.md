# リポジトリの作り方 (最初に一度)

| リポ | 公開 | 役割 | 作り方 |
| --- | --- | --- | --- |
| `wsdeck` | public | 汎用の仕組み (このリポ) | 普通に作成して push |
| `wsdeck-private` | private | 自分用の複製。`private/` に個人設定。kaizen PR の宛先。各案件ディストリはここから clone | 下の「複製」 |
| `wsdeck-case-template` | private (Template) | 案件リポの雛形 = Obsidian vault | 下の「テンプレート」 |
| `worklog` | private | 案件ごとの日報 (cases/<name>/)・成長計画 (永続。案件終了時に cases/<name>/ を履歴ごと削除) | `ws case init` が無ければ自動作成 |
| `case-<name>` | private | 案件ごとの記録 (Obsidian vault)。終了時に R2 へ退避して削除 | `ws case init` が自動作成 |

## 複製 (public → private)
GitHub は public リポの private fork を作れないため、複製して upstream を張る。
```bash
gh repo create <you>/wsdeck-private --private
git clone --bare https://github.com/<you>/wsdeck.git && cd wsdeck.git
git push --mirror https://github.com/<you>/wsdeck-private.git && cd .. && rm -rf wsdeck.git
git clone https://github.com/<you>/wsdeck-private.git && cd wsdeck-private
git remote add upstream https://github.com/<you>/wsdeck.git
cp config/wsdeck.yaml.example private/wsdeck.yaml   # 編集して commit
```
公開版の更新を取り込む: `git fetch upstream && git merge upstream/main`

## 改善を公開版へ戻す (人間が判断)
kaizen PR のうち汎用的なものだけ:
```bash
git switch -c up/<topic> upstream/main
git cherry-pick <commit>...            # private/ を含むコミットは除外
git diff upstream/main --stat | grep private/ && echo "private/ が混入" && exit 1
git push https://github.com/<you>/wsdeck.git HEAD && gh pr create -R <you>/wsdeck
```

## テンプレート
```bash
gh repo create <you>/wsdeck-case-template --private
cp -a case-template/. /tmp/tmpl && cd /tmp/tmpl && git init && git add -A && git commit -m init
git push https://github.com/<you>/wsdeck-case-template.git HEAD:main
gh repo edit <you>/wsdeck-case-template --template
```
テンプレを改善したら case-template/ を更新してテンプレリポへ反映 (既存案件には影響しない)。
