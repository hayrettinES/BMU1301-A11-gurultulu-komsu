# Client2 (Windows) istemci testi — zorunlu katman madde 4.
# Windows'ta wrk olmadığı için hiçbir şey indirmeden, .NET HttpClient ile wrk benzeri
# kapalı döngü yük üretir: N eşzamanlı bağlantı, her biri cevap gelince yeni istek atar.
#   powershell -ExecutionPolicy Bypass -File win-client-test.ps1 [-Conns 8] [-Seconds 30]
param([int]$Conns = 8, [int]$Seconds = 30, [string]$Url = 'http://192.168.101.5:8080/')
$ErrorActionPreference = 'Stop'

Write-Output "== Ağ ayarı"
Get-NetIPAddress -AddressFamily IPv4 -InterfaceAlias Ethernet* | Select-Object InterfaceAlias, IPAddress, PrefixLength | Format-Table -AutoSize | Out-String
Write-Output "== Yol: Client2 -> Router -> Server1"
tracert -d -h 4 -w 1000 192.168.101.5
Write-Output "== Ping (20 paket)"
ping -n 20 192.168.101.5 | Select-Object -Last 4
Write-Output "== Tek istek"
(Invoke-WebRequest -UseBasicParsing -Uri $Url -TimeoutSec 5).Content
Write-Output "== Engellenmesi gereken: Server1 SSH :22"
$t = New-Object Net.Sockets.TcpClient
$ok = $t.ConnectAsync('192.168.101.5', 22).Wait(3000)
Write-Output ("  Server1:22 -> " + $(if ($ok -and $t.Connected) { 'ACIK (HATA)' } else { 'KAPALI (beklenen)' }))
$t.Dispose()

Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Net.Http;
using System.Threading;
using System.Threading.Tasks;
public static class Load {
    public static string Run(string url, int conns, int seconds) {
        var handler = new HttpClientHandler();
        var client = new HttpClient(handler);
        client.Timeout = TimeSpan.FromSeconds(5);
        System.Net.ServicePointManager.DefaultConnectionLimit = conns * 2;
        var lat = new List<double>[conns];
        int errors = 0;
        var end = DateTime.UtcNow.AddSeconds(seconds);
        var tasks = new Task[conns];
        for (int i = 0; i < conns; i++) {
            int id = i; lat[id] = new List<double>();
            tasks[i] = Task.Run(async () => {
                var sw = new Stopwatch();
                while (DateTime.UtcNow < end) {
                    sw.Restart();
                    try { var r = await client.GetAsync(url); await r.Content.ReadAsStringAsync();
                          if (!r.IsSuccessStatusCode) Interlocked.Increment(ref errors); }
                    catch { Interlocked.Increment(ref errors); }
                    lat[id].Add(sw.Elapsed.TotalMilliseconds);
                }
            });
        }
        Task.WaitAll(tasks);
        var all = new List<double>();
        foreach (var l in lat) all.AddRange(l);
        all.Sort();
        Func<double, double> p = q => all[Math.Min(all.Count - 1, (int)Math.Ceiling(q * all.Count) - 1)];
        return string.Format("istek={0} istek/sn={1:F1} p50={2:F2}ms p90={3:F2}ms p99={4:F2}ms max={5:F2}ms hata={6}",
            all.Count, all.Count / (double)seconds, p(0.50), p(0.90), p(0.99), all[all.Count - 1], errors);
    }
}
'@ -ReferencedAssemblies System.Net.Http

Write-Output "== Yük testi: $Conns bağlantı, $Seconds sn"
Write-Output ([Load]::Run($Url, $Conns, $Seconds))
