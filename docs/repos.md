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

案件ディストリの framework は wsdeck-private から clone するため、`case-firstboot.sh` が `private/wsdeck.yaml` の `github.upstream_repo` を `upstream` として張る。それ以前に clone した環境は `ws self status` (または `update`) で補われる。

## 改善を公開版へ戻す (人間が判断)
kaizen PR のうち汎用的なものだけ。作業は**別の worktree** で行う。framework のチェックアウト自体を
upstream のブランチに切り替えると private/wsdeck.yaml が消え、ws が 1Password の設定を読めなくなる
(`ws gh personal` が未ログイン扱いになり、push の認証も失敗する)。
```bash
git worktree add /tmp/wsdeck-up -b up/<topic> upstream/main
cd /tmp/wsdeck-up
git cherry-pick <commit>...            # private/ を含むコミットは除外
git diff upstream/main --stat | grep private/ && echo "private/ が混入" && exit 1
git push https://github.com/<you>/wsdeck.git HEAD && ws gh personal pr create -R <you>/wsdeck
cd - && git worktree remove /tmp/wsdeck-up
```
private 側の PR 本文に公開版の URL を足すときは `gh pr edit` を使わない (Projects classic の廃止で GraphQL エラーになり、本文が更新されない)。REST で更新する: `ws gh personal api -X PATCH repos/<you>/wsdeck-private/pulls/<N> -F body=@<file>`。

## テンプレート
```bash
gh repo create <you>/wsdeck-case-template --private
cp -a case-template/. /tmp/tmpl && cd /tmp/tmpl && git init && git add -A && git commit -m init
git push https://github.com/<you>/wsdeck-case-template.git HEAD:main
gh repo edit <you>/wsdeck-case-template --template
```
テンプレを改善したら case-template/ を更新してテンプレリポへ反映 (既存案件には影響しない)。
