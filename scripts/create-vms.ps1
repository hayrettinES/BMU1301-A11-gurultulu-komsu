# A11 lab: Ubuntu VM'lerini oluşturur ve otomatik kurulumu başlatır.
# Kullanım:  .\scripts\create-vms.ps1 -Only Router            (tek VM)
#            .\scripts\create-vms.ps1 -Only Server1,Client1   (birkaç VM)
param(
    [string[]]$Only = @('Router', 'Server1', 'Server2', 'Client1')
)
$ErrorActionPreference = 'Stop'

$VB      = 'C:\Program Files\Oracle\VirtualBox\VBoxManage.exe'
$Root    = Split-Path $PSScriptRoot -Parent
$Iso     = Join-Path $Root "Iso's\ubuntu-26.04.1-live-server-amd64.iso"
$PwFile  = Join-Path $Root 'lab\vm-password.txt'
$KeyFile = "$env:USERPROFILE\.ssh\a11_lab"

# İlk çalıştırmada: laptop -> VM SSH anahtarı ve VM parolası üretilir (depoya girmez, lab/ .gitignore'da)
New-Item -ItemType Directory -Force (Join-Path $Root 'lab'), "$env:USERPROFILE\.ssh" | Out-Null
if (-not (Test-Path $KeyFile)) { ssh-keygen -q -t ed25519 -N '""' -C 'a11-lab' -f $KeyFile }
if (-not (Test-Path $PwFile)) {
    $chars = 'abcdefghjkmnpqrstuvwxyz23456789'
    [IO.File]::WriteAllText($PwFile, -join (1..12 | % { $chars[(Get-Random -Maximum $chars.Length)] }))
}
$PubKey  = (Get-Content "$KeyFile.pub" -Raw).Trim()
$HostOnly = 'VirtualBox Host-Only Ethernet Adapter'

# Kurulum sırasında her VM 2 GB alır (Ubuntu kurucusu daha azıyla takılır);
# kurulumdan sonra set-final-ram ile asıl değerlere indirilecek.
$Specs = @{
    Router  = @{ Cpus = 1; DiskGB = 12; SshPort = 2201; Lans = @('LAN1', 'LAN2') }
    Server1 = @{ Cpus = 4; DiskGB = 30; SshPort = 2202; Lans = @('LAN1') }
    Server2 = @{ Cpus = 1; DiskGB = 20; SshPort = 2203; Lans = @('LAN1') }
    Client1 = @{ Cpus = 2; DiskGB = 12; SshPort = 2204; Lans = @('LAN2') }
}

function VB { & $VB @args; if ($LASTEXITCODE -ne 0) { throw "VBoxManage $($args -join ' ') failed" } }

# Autoinstall şablonu: SSH anahtarını içine göm
$Tmpl = Join-Path $Root 'lab\ubuntu_user_data.generated'
(Get-Content (Join-Path $PSScriptRoot 'ubuntu_user_data.tmpl') -Raw).Replace('__SSH_PUBKEY__', $PubKey) |
    Set-Content -Encoding ascii -NoNewline $Tmpl

$existing = & $VB list vms
foreach ($name in $Only) {
    $s = $Specs[$name]
    if (-not $s) { throw "Bilinmeyen VM: $name" }
    if ($existing -match "`"$name`"") { Write-Host "$name zaten var, atlanıyor"; continue }

    Write-Host "== $name oluşturuluyor"
    VB createvm --name $name --ostype Ubuntu_64 --register
    # Kurulumda en fazla 2 vCPU (Hyper-V üzerinde 4 vCPU ile kurucu takıldı); asıl değer sonra verilir
    VB modifyvm $name --cpus ([Math]::Min($s.Cpus, 2)) --memory 2048 --vram 16 --graphicscontroller vmsvga `
        --audio-enabled off --usb-ohci off --boot1 dvd --boot2 disk --boot3 none --boot4 none

    # NIC1: NAT (kurulum ve geçici internet) + SSH port yönlendirme
    VB modifyvm $name --nic1 nat --natpf1 "ssh,tcp,127.0.0.1,$($s.SshPort),,22"
    # NIC2..: VirtualBox iç ağları (LAN1 / LAN2)
    $i = 2
    foreach ($lan in $s.Lans) { VB modifyvm $name "--nic$i" intnet "--intnet$i" $lan; $i++ }
    # Son NIC: host-only yönetim ağı (laptop -> VM)
    VB modifyvm $name "--nic$i" hostonly "--host-only-adapter$i" $HostOnly

    $vmDir = Split-Path ((& $VB showvminfo $name --machinereadable | Select-String '^CfgFile=').Line.Split('"')[1]) -Parent
    $disk  = Join-Path $vmDir "$name.vdi"
    VB createmedium disk --filename $disk --size ($s.DiskGB * 1024) --format VDI
    VB storagectl $name --name SATA --add sata --controller IntelAhci --portcount 2
    VB storageattach $name --storagectl SATA --port 0 --device 0 --type hdd --medium $disk

    VB unattended install $name --iso="$Iso" --user=lab --full-user-name="A11 Lab" `
        --password-file="$PwFile" --hostname="$($name.ToLower()).lab" `
        --locale=en_US --country=TR --time-zone=Europe/Istanbul `
        --script-template="$Tmpl" --start-vm=headless
    Write-Host "== $name kurulumu başladı (ssh: 127.0.0.1:$($s.SshPort))"
}
