<#
  wsdeck.ps1 — Windows 側で案件ディストリを管理する (1案件 = 1 WSL ディストリ)

  .\wsdeck.ps1 base-export   [-Source Ubuntu-26.04]       ベースを tar に書き出す (base-setup.sh 実行後)
  .\wsdeck.ps1 case-new      <name>                       ベースから case-<name> を作り初回セットアップ
  .\wsdeck.ps1 case-join     <name>                       進行中の案件にこの PC から参加 (端末間の引き継ぎ用。初回のみ)
  .\wsdeck.ps1 case-restore  <name>                       進行中の案件で PC を失ったとき、R2 から最新状態で再開 (終了=削除済みの案件は不可)
  .\wsdeck.ps1 case-remove   <name> [-Force]              ws case end / ws case leave 済みのディストリと Obsidian clone を削除
  .\wsdeck.ps1 case-list                                  案件ディストリの一覧と状態
  .\wsdeck.ps1 open          <name>                       Windows Terminal で開く
  .\wsdeck.ps1 uninstall                                  WT プロファイルとベース tar を削除 (稼働中の案件は残す)

  設定: 環境変数 WSDECK_ROOT (既定 $env:USERPROFILE\wsdeck)、WSDECK_OBSIDIAN (既定 $env:USERPROFILE\Obsidian)
#>
param(
  [Parameter(Position=0, Mandatory=$true)][string]$Command,
  [Parameter(Position=1)][string]$Name,
  [string]$Source = "Ubuntu-26.04",
  [switch]$Force
)
$ErrorActionPreference = "Stop"
$Root     = if ($env:WSDECK_ROOT) { $env:WSDECK_ROOT } else { Join-Path $env:USERPROFILE "wsdeck" }
$Obsidian = if ($env:WSDECK_OBSIDIAN) { $env:WSDECK_OBSIDIAN } else { Join-Path $env:USERPROFILE "Obsidian" }
$BaseTar  = Join-Path $Root "base\wsdeck-base.tar"
$Distros  = Join-Path $Root "distros"
$Fragment = Join-Path $env:LOCALAPPDATA "Microsoft\Windows Terminal\Fragments\wsdeck"

function Distro($n) { "case-$n" }
function Exists($d) { (wsl.exe -l -q) -replace "`0","" | Where-Object { $_.Trim() -eq $d } }
function InDistro($d, $cmd) { wsl.exe -d $d --cd "~" -- bash -lc $cmd; if ($LASTEXITCODE -ne 0) { throw "failed in $d : $cmd" } }
function Need-Name { if (-not $Name -or $Name -notmatch '^[a-z0-9][a-z0-9-]{1,40}$') { throw "案件名 ([a-z0-9-]) を指定してください" } }

function Write-WTProfile($n) {
  New-Item -ItemType Directory -Force -Path $Fragment | Out-Null
  $d = Distro $n
  $json = @{ profiles = @(@{
      name = "案件 $n"; commandline = "wsl.exe -d $d --cd ~ -- bash -lc `"herdr session attach work || herdr`""
      tabTitle = $n; suppressApplicationTitle = $true; hidden = $false }) } | ConvertTo-Json -Depth 5
  # PowerShell 5.1 の Set-Content -Encoding UTF8 は BOM を付ける。JSON は BOM なしで書く
  [System.IO.File]::WriteAllText((Join-Path $Fragment "$d.json"), $json, (New-Object System.Text.UTF8Encoding($false)))
  Write-Host "Windows Terminal に「案件 $n」プロファイルを追加 (Windows Terminal を全て閉じて起動し直すと表示)"
}

function Import-Case($n) {
  if (-not (Test-Path $BaseTar)) { throw "ベースがありません: $BaseTar (先に base-export)" }
  $d = Distro $n
  if (Exists $d) { throw "$d は既に存在します" }
  $dir = Join-Path $Distros $d; New-Item -ItemType Directory -Force -Path $dir | Out-Null
  wsl.exe --import $d $dir $BaseTar --version 2
  if ($LASTEXITCODE -ne 0) { throw "wsl --import 失敗" }
  Write-Host "imported $d → $dir"
}

function Clone-Obsidian($n) {
  # Windows 側の Obsidian 用 clone (Git for Windows + Obsidian Git プラグインで GitHub と同期)
  if (-not (Get-Command git.exe -ErrorAction SilentlyContinue)) { Write-Warning "Git for Windows が無いため Obsidian 用 clone を省略"; return }
  $url = (wsl.exe -d (Distro $n) --cd "~" -- bash -lc "git -C ~/work/case remote get-url origin").Trim()
  $dst = Join-Path $Obsidian "case-$n"
  if (Test-Path $dst) { Write-Host "Obsidian vault 既存: $dst"; return }
  New-Item -ItemType Directory -Force -Path $Obsidian | Out-Null
  git.exe clone $url $dst
  Write-Host "Obsidian で「フォルダを vault として開く」→ $dst  (Obsidian Git プラグインを有効化)"
}

switch ($Command) {
  "base-export" {
    New-Item -ItemType Directory -Force -Path (Split-Path $BaseTar) | Out-Null
    wsl.exe --terminate $Source | Out-Null
    wsl.exe --export $Source $BaseTar
    if ($LASTEXITCODE -ne 0) { throw "export 失敗" }
    Write-Host "base → $BaseTar ($([math]::Round((Get-Item $BaseTar).Length/1GB,1)) GB)"
  }
  "case-new" {
    Need-Name; Import-Case $Name; $d = Distro $Name
    Write-Host "== $d の初回セットアップ (GitHub / Claude のログインはこのディストリ専用) =="
    InDistro $d "~/.wsdeck-public/bootstrap/case-firstboot.sh new $Name"
    Write-WTProfile $Name; Clone-Obsidian $Name
    Write-Host "完了: Windows Terminal の「案件 $Name」から開き、ws case status"
  }
  "case-join" {
    Need-Name; Import-Case $Name; $d = Distro $Name
    InDistro $d "~/.wsdeck-public/bootstrap/case-firstboot.sh join $Name"
    Write-WTProfile $Name; Clone-Obsidian $Name
    Write-Host "参加完了: 別 PC で ws handoff push 済みなら、ここで ws handoff pull"
  }
  "case-restore" {
    Need-Name; Import-Case $Name; $d = Distro $Name
    InDistro $d "~/.wsdeck-public/bootstrap/case-firstboot.sh restore $Name"
    Clone-Obsidian $Name
    Write-WTProfile $Name
    Write-Host "復元完了: ws case status で確認"
  }
  "case-remove" {
    Need-Name; $d = Distro $Name
    if (-not (Exists $d)) { throw "$d がありません" }
    wsl.exe -d $d --cd "~" -- bash -lc "test -f ~/work/.ended"
    if ($LASTEXITCODE -ne 0 -and -not $Force) { throw "$d は ws case end (または ws case leave) が完了していません。中止" }
    $ans = Read-Host "$d を登録解除します。ディストリ内の全ファイルが消えます。「$Name」と入力"
    if ($ans -ne $Name) { throw "中止" }
    wsl.exe --unregister $d
    Remove-Item -Force -ErrorAction SilentlyContinue (Join-Path $Fragment "$d.json")
    $dir = Join-Path $Distros $d; if (Test-Path $dir) { Remove-Item -Recurse -Force $dir }
    # 契約終了に伴う削除なので Obsidian 用 clone も必ず消す (ごみ箱を経由しない)
    $ov = Join-Path $Obsidian "case-$Name"
    if (Test-Path $ov) { Remove-Item -Recurse -Force $ov; Write-Host "removed $ov" }
    $rep = Join-Path $env:USERPROFILE "Documents\wsdeck-deletion"
    $line = "| $env:COMPUTERNAME | $(Get-Date -Format 'yyyy-MM-dd HH:mm') | $env:USERNAME |"
    Get-ChildItem $rep -Filter "$Name-*.md" -ErrorAction SilentlyContinue | ForEach-Object { Add-Content -Encoding UTF8 $_.FullName $line }
    Write-Host "removed $d (削除報告書に実施記録を追記: $rep)"
  }
  "case-list" {
    (wsl.exe -l -v) -replace "`0","" | Select-String "case-" | ForEach-Object {
      $line = $_.ToString().Trim(); $d = ($line -split '\s+' | Where-Object { $_ -like "case-*" })[0]
      $ended = ""; if ($line -match "Running") { wsl.exe -d $d -- bash -lc "test -f ~/work/.ended" ; if ($LASTEXITCODE -eq 0) { $ended = "(ended)" } }
      Write-Host "$line $ended"
    }
  }
  "open" { Need-Name; wt.exe -p "案件 $Name" }
  "uninstall" {
    $live = (wsl.exe -l -q) -replace "`0","" | Where-Object { $_.Trim() -like "case-*" }
    if ($live) { Write-Warning "案件ディストリが残っています: $($live -join ', ')  (先に ws case end → case-remove)" }
    $a = Read-Host "Windows Terminal の wsdeck プロファイルとベース tar ($BaseTar) を削除します (y/N)"
    if ($a -ne "y") { throw "中止" }
    if (Test-Path $Fragment) { Remove-Item -Recurse -Force $Fragment }
    if (Test-Path $BaseTar)  { Remove-Item -Force $BaseTar }
    Write-Host "done. ベース元の Ubuntu-26.04 ディストリは残しています (不要なら wsl --unregister Ubuntu-26.04)"
  }
  default { Get-Help $PSCommandPath; exit 2 }
}
