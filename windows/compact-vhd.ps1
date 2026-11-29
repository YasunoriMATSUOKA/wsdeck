# 管理者 PowerShell で実行。tasks を close して中身を消しても、Windows 側の ext4.vhdx は自動では縮まない。
# 月1回 / 大きな close の後に実行する。事前に WSL 内で:  sudo fstrim -av
param([string]$Distro = "Ubuntu-26.04")
$vhd = (Get-ChildItem "$env:LOCALAPPDATA\Packages" -Recurse -Filter ext4.vhdx -ErrorAction SilentlyContinue |
        Where-Object { $_.FullName -match "Ubuntu" } | Select-Object -First 1).FullName
if (-not $vhd) { Write-Error "ext4.vhdx が見つかりません。パスを指定してください"; exit 1 }
"before: {0:N1} GB  $vhd" -f ((Get-Item $vhd).Length / 1GB)
wsl --shutdown
"select vdisk file=`"$vhd`"`nattach vdisk readonly`ncompact vdisk`ndetach vdisk" | Out-File -Encoding ascii $env:TEMP\compact.txt
diskpart /s $env:TEMP\compact.txt
"after:  {0:N1} GB" -f ((Get-Item $vhd).Length / 1GB)
