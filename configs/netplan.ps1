# Sunucu/istemci VM'leri için netplan dosyalarını üretir: configs\<vm>\01-lab.yaml
# enp0s3 (VirtualBox NAT) yalnızca kurulum içindi; kablosu çekilir, yapılandırılmaz.
$Root = $PSScriptRoot
$Hosts = @{
    server1 = @{ Lan = '192.168.101.5/24'; Gw = '192.168.101.251'; Mgmt = '192.168.56.11/24' }
    server2 = @{ Lan = '192.168.101.6/24'; Gw = '192.168.101.251'; Mgmt = '192.168.56.12/24' }
    client1 = @{ Lan = '192.168.102.5/24'; Gw = '192.168.102.251'; Mgmt = '192.168.56.13/24' }
}
foreach ($h in $Hosts.Keys) {
    $c = $Hosts[$h]
    New-Item -ItemType Directory -Force (Join-Path $Root $h) | Out-Null
    $yaml = @"
# $h ağ yapılandırması (/etc/netplan/01-lab.yaml)
network:
  version: 2
  ethernets:
    enp0s8:                      # Topolojideki LAN bacağı
      addresses: [$($c.Lan)]
      routes:
        - to: default
          via: $($c.Gw)          # Router
      nameservers:
        addresses: [1.1.1.1, 8.8.8.8]
    enp0s9:                      # Yönetim: laptop -> VM (host-only)
      addresses: [$($c.Mgmt)]
"@
    # BOM'suz UTF-8 ve LF satır sonu (netplan YAML için)
    [IO.File]::WriteAllText((Join-Path $Root "$h\01-lab.yaml"), ($yaml -replace "`r`n", "`n"), (New-Object Text.UTF8Encoding $false))
}
