# Linux / macOS で使う (案件フォルダ)

Windows では **1 案件 = 1 WSL ディストリ** でしたが、Linux と macOS では **1 案件 = 1 フォルダ** (`~/cases/<name>`) です。
フォルダが、その案件の作業ルート (`$WS_ROOT`) になります。中身の構成 (`framework/`・`case/`・`worklog/`・`tasks/` …) と、`ws` の使い方は WSL と同じです。

対応: macOS (Apple Silicon)、Ubuntu 26.04、Raspberry Pi OS 64bit。

## WSL との違い

| | WSL | Linux / macOS |
| --- | --- | --- |
| 案件の単位 | ディストリ `case-<name>` | フォルダ `~/cases/<name>` |
| 作業ルート | `~/work` | `~/cases/<name>` |
| framework | ディストリごとに clone | `~/.wsdeck/framework` を全案件で共有 (`ws self update` は全案件に効く) |
| 開く | Windows Terminal の「案件 \<name\>」 | `wsdeck-host open <name>` (herdr の session = 案件名) |
| agmsg | ディストリごとの DB・チーム `work` | 既定の DB を共有し、チーム = 案件名 |
| 1Password | Windows の op.exe | ネイティブの op (デスクトップアプリ連携) |
| Docker | rootless (ディストリごと) | Linux: rootless (ユーザーごと。案件間で共有)。macOS: Docker Desktop / OrbStack / colima |
| Obsidian | Windows 側に clone | `~/cases/<name>/case` をそのまま vault として開く |
| 終了 | `ws case end` → `wsdeck.ps1 case-remove` | `ws case end` → `wsdeck-host remove <name>` (agmsg のチームとメッセージも消す) |

**分離の強さ:** 同じ OS ユーザーで複数の案件を扱うので、WSL より分離は弱くなります。GitHub トークン・R2・age 鍵は案件ごと (1Password の案件 vault) に分かれます。一方、次のものは案件間で共有です。
- Claude Code / Codex のログイン
- Docker のイメージとボリューム
- git の全体設定 (`~/.gitconfig`)

案件の外のリポ (個人の作業) の認証は、`gh auth login` のログインに任せます (`ws-git-credential`)。

## はじめに (端末ごとに一度)

```bash
git clone https://github.com/<you>/wsdeck /tmp/wsdeck
WSDECK_PUBLIC_REPO=<you>/wsdeck /tmp/wsdeck/bootstrap/host-setup.sh     # --minimal / --full / --no-docker
```

- **macOS:** Homebrew が必要です。GNU の coreutils / sed / grep / findutils と bash 5 を入れ、ws の中で PATH の先頭に置きます (`lib/platform.sh`)。
- **Raspberry Pi:** 既定は `--minimal` です。PHP と Ruby のソースビルドを避け、ws に必要なもの (node・pnpm・yq・sops) だけを入れます。
- **その後:** Claude Code を入れ、1Password アプリの「設定 > 開発者」で「CLI と連携」と「SSH エージェント」を ON にします。
  - **Linux:** 「CLI と連携」は、先に「設定 > セキュリティ」で「システム認証でロック解除」を ON にし、アプリを再起動してから選べます。
  - **Linux:** snap (App Center) / flatpak 版の 1Password は CLI と連携できません。入っていると host-setup.sh は止まるので、`sudo snap remove 1password` (flatpak は `flatpak uninstall com.onepassword.OnePassword`) で外してから再実行してください (apt 版が入ります)。

## 案件

```bash
wsdeck-host new <name>        # 案件フォルダを作り初回セットアップ (GitHub・1Password・案件 vault・R2)
wsdeck-host open <name>       # herdr を開く → ws hq
wsdeck-host shell <name>      # 案件の環境でシェル (ws case status など)
wsdeck-host join <name>       # 別の端末で進行中の案件に参加 (ws handoff pull で引き継ぐ)
wsdeck-host ls
wsdeck-host remove <name>     # ws case end (または ws case leave) の後
```

**1Password に複数のアカウントがサインインしているとき:** `new` / `join` / `restore` の最初に「個人用 (wsdeck の秘密を置く) アカウント」を聞かれます。選ぶのは vault `wsdeck` (個人の PAT・R2 鍵) があるアカウントで、`private/wsdeck.yaml` の `secrets.op.account` と同じ値です。案件の契約元のアカウントではありません (選ぶと `"wsdeck" isn't a vault in this account` で止まります)。案件の秘密 (`wsdeck-case-<name>`) を契約元のアカウントに置く場合は、`case.yaml` の `secrets.op_account` にそのアカウントを書きます。空なら個人用のアカウントから読みます。

カレントディレクトリが `~/cases/<name>/` の中なら、`ws`・`gh`・git の認証は、その案件の設定で動きます (`WS_ROOT` を推定)。IDE のターミナルや cron から呼んだ場合も同じです。
