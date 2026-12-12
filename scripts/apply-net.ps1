# Kurulumu biten bir VM'e ağ ayarını uygular, kurulum NAT kartının kablosunu çeker
# ve asıl CPU/RAM değerlerini verir.
# Kullanım: .\scripts\apply-net.ps1 -Vm Server1
param([Parameter(Mandatory)][ValidateSet('Server1', 'Server2', 'Client1')][string]$Vm)
$ErrorActionPreference = 'Stop'

$VB   = 'C:\Program Files\Oracle\VirtualBox\VBoxManage.exe'
$Root = Split-Path $PSScriptRoot -Parent
$Final = @{
    Server1 = @{ Port = 2202; Mgmt = '192.168.56.11'; Cpus = 4; Ram = 3072 }
    Server2 = @{ Port = 2203; Mgmt = '192.168.56.12'; Cpus = 1; Ram = 1024 }  # 768 MB'ta açılışta initramfs açılırken kernel panic
    Client1 = @{ Port = 2204; Mgmt = '192.168.56.13'; Cpus = 2; Ram = 1024 }
}[$Vm]
$o = @('-i', "$env:USERPROFILE\.ssh\a11_lab", '-o', 'BatchMode=yes', '-o', 'StrictHostKeyChecking=no',
       '-o', 'UserKnownHostsFile=NUL', '-o', 'LogLevel=ERROR', '-o', 'ConnectTimeout=30')

# 1) Netplan dosyasını kur (hâlâ NAT port yönlendirmesi üzerinden)
scp @o -P $Final.Port (Join-Path $Root "configs\$($Vm.ToLower())\01-lab.yaml") lab@127.0.0.1:/tmp/01-lab.yaml
if ($LASTEXITCODE) { throw 'scp başarısız' }
ssh @o -p $Final.Port lab@127.0.0.1 @'
set -e
sudo install -m 600 /tmp/01-lab.yaml /etc/netplan/01-lab.yaml
sudo mv /etc/netplan/00-installer-config.yaml /root/ 2>/dev/null || true
sudo netplan generate
sudo systemctl poweroff
'@

# 2) Kapanmasını bekle, NAT kablosunu çek, asıl CPU/RAM'i ver, aç
for ($i = 0; $i -lt 180 -and ((& $VB list runningvms) -match "`"$Vm`""); $i++) { Start-Sleep 2 }
& $VB modifyvm $Vm --cable-connected1 off --cpus $Final.Cpus --memory $Final.Ram

# Server1: sanal diski bulut diski gibi 50 MB/s ile sınırla (disk komşusu deneyinin koşulu)
if ($Vm -eq 'Server1') {
    if (-not ((& $VB bandwidthctl Server1 list) -match 'Disk50')) { & $VB bandwidthctl Server1 add Disk50 --type disk --limit 50M }
    $vdi = ((& $VB showvminfo Server1 --machinereadable | Select-String '^"SATA-0-0"=').Line -split '"')[3]
    & $VB storageattach Server1 --storagectl SATA --port 0 --device 0 --type hdd --medium $vdi --bandwidthgroup Disk50
}
& $VB startvm $Vm --type headless
Write-Host "$Vm açılıyor; yönetim adresi $($Final.Mgmt)"
