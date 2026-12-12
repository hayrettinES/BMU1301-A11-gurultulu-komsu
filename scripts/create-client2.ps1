# Client2 (Windows 11 Pro) VM'ini oluşturur ve otomatik kurulumu başlatır.
# Kullanım: powershell -ExecutionPolicy Bypass -File .\scripts\create-client2.ps1
#
# - UEFI + sanal TPM 2.0 + Secure Boot (Windows 11 gereksinimleri)
# - Tek ağ kartı: LAN2 iç ağı (topolojideki gibi yalnız Router üzerinden çıkar)
# - Guest Additions kurulur: laptoptan "VBoxManage guestcontrol" ile komut çalıştırmak için
# - Ürün anahtarı: Microsoft'un Windows 11 Pro için yayımladığı genel KURULUM anahtarı;
#   yalnız sürüm seçimini sağlar, Windows'u etkinleştirmez.
$ErrorActionPreference = 'Stop'
$VB   = 'C:\Program Files\Oracle\VirtualBox\VBoxManage.exe'
$Root = Split-Path $PSScriptRoot -Parent
$Iso  = Join-Path $Root "Iso's\Windows11_Client_x64_tr-tr_26300_9457.iso"
$Name = 'Client2'
$PwFile = Join-Path $Root 'lab\client2-password.txt'
$GenericProKey = 'VK7JG-NPHTM-C97JM-9MPGT-3V66T'

function VB { & $VB @args; if ($LASTEXITCODE -ne 0) { throw "VBoxManage $($args -join ' ') failed" } }

if (-not (Test-Path $PwFile)) {
    # Yerel lab VM'i için parola (Windows parola kuralları: büyük/küçük harf + rakam)
    $chars = 'abcdefghjkmnpqrstuvwxyz'; $up = 'ABCDEFGHJKMNPQRSTUVWXYZ'; $dig = '23456789'
    $pw = (-join (1..6 | % { $chars[(Get-Random -Max $chars.Length)] })) +
          (-join (1..3 | % { $up[(Get-Random -Max $up.Length)] })) +
          (-join (1..3 | % { $dig[(Get-Random -Max $dig.Length)] }))
    [IO.File]::WriteAllText($PwFile, $pw)
}

if ((& $VB list vms) -match "`"$Name`"") { Write-Host "$Name zaten var"; exit 0 }

VB createvm --name $Name --ostype Windows11_64 --register
VB modifyvm $Name --firmware efi --tpm-type 2.0 --cpus 2 --memory 4096 --vram 128 `
    --graphicscontroller vboxsvga --audio-enabled off --usb-xhci on --mouse usbtablet `
    --nic1 intnet --intnet1 LAN2 --nic-type1 82540EM
VB modifynvram $Name inituefivarstore
VB modifynvram $Name enrollmssignatures
VB modifynvram $Name enrollorclpk
VB modifynvram $Name secureboot --enable

$vmDir = Split-Path ((& $VB showvminfo $Name --machinereadable | Select-String '^CfgFile=').Line.Split('"')[1]) -Parent
$disk  = Join-Path $vmDir "$Name.vdi"
VB createmedium disk --filename $disk --size (64 * 1024) --format VDI
VB storagectl $Name --name SATA --add sata --controller IntelAhci --portcount 2
VB storageattach $Name --storagectl SATA --port 0 --device 0 --type hdd --medium $disk

VB unattended install $Name --iso="$Iso" --image-index=4 --key=$GenericProKey `
    --user=lab --full-user-name="A11 Lab" --password-file="$PwFile" `
    --hostname=client2.lab --locale=tr_TR --country=TR --time-zone=Europe/Istanbul `
    --install-additions --start-vm=headless
Write-Host "$Name kurulumu başladı (Windows 11 Pro, görüntü 4)"
