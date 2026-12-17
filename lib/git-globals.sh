# shellcheck shell=bash
# case-firstboot.sh の「1c」: owner 別の認証・コミット作者の強制・ssh URL の HTTPS への読み替え (~/.gitconfig)。
#   Linux / macOS の端末は ~/.gitconfig を案件の間で共有するので、2つ目の案件の firstboot でも同じ結果になるように書く
#   (複数の値を持つキーは --unset-all で消してから --add で入れ直す。--add 無しの上書きは値が複数あると失敗する)
#   wsdeck_git_globals <host> <backend: op|local>
wsdeck_git_globals() {
  local host="$1" backend="$2"
  git config --global --unset-all "credential.https://$host.helper" 2>/dev/null || true
  git config --global "credential.https://$host.helper" ""
  git config --global --add "credential.https://$host.helper" "!ws-git-credential"
  git config --global "credential.https://$host.useHttpPath" true
  git config --global user.useConfigOnly true        # リポ単位の user.email が無いとコミットできない
  git config --global --unset-all user.email 2>/dev/null || true
  git config --global --unset-all user.name 2>/dev/null || true
  if [ "$backend" = op ]; then
    # 依存解決 (npm / bundler / composer / cargo の git 依存) が ssh の URL を使っても、owner 別の HTTPS 認証に寄せる
    #   (ssh.exe 経由の鍵選択は「リポ単位の設定」でしか効かず、依存の取得には効かないため)
    git config --global --unset-all "url.https://$host/.insteadOf" 2>/dev/null || true
    git config --global --add "url.https://$host/.insteadOf" "git@$host:"
    git config --global --add "url.https://$host/.insteadOf" "ssh://git@$host/"
  fi
}
