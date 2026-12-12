# Bir isteğin system call izi (zorunlu katman madde 6)

**Nasıl alındı:** `scripts/strace-request.sh`. Server1'de api sürecine (Go, 11 thread)
`strace -f -tt -T -y` bağlandı, Client1'den Router üzerinden tek bir `curl` gönderildi.
Ham iz: `tek-istek.txt`. Yük altındaki syscall sayımları: `ozet.txt` (`strace -c`, 10 sn wrk).

- `-f`: bütün thread'ler
- `-tt`: mikrosaniye zaman damgası
- `-T`: syscall'ın kernel'de geçirdiği süre `<...>`
- `-y`: fd numarasının neye ait olduğu (socket, dosya, eventpoll)

## İsteğin yolculuğu (2026-12-11 14:04:13, thread numaraları izdeki TID'ler)

| Zaman | Thread | System call | Ne oluyor | Kernel mekanizması |
|---|---|---|---|---|
| .364211 | 2277 | `epoll_pwait(5<eventpoll>) = 1` <2.846 s> | Ağ thread'i 2,8 sn uyudu; dinleyen socket'e bağlantı gelince kernel uyandırdı | **epoll**: tek thread binlerce socket'i bekler |
| .364604 | 2277 | `accept4(7<socket>) → 8` | Yeni TCP bağlantısı kabul edildi; istemci `::ffff:192.168.102.5` = Client1 (Router NAT yapmadığı için gerçek adres) | **socket**, TCP üçlü el sıkışması kernel'de tamamlanmış |
| .365114 | 2277 | `epoll_ctl(ADD, 8, EPOLLIN\|EPOLLOUT\|EPOLLET)` | Yeni socket epoll'a eklendi (edge-triggered) | epoll ilgi listesi |
| .365418 | 2277 | `setsockopt(TCP_NODELAY, SO_KEEPALIVE...)` | Nagle kapatıldı, keepalive açıldı | TCP soket seçenekleri |
| .367202 | 2277 | `accept4 = -1 EAGAIN` | Bekleyen başka bağlantı yok: non-blocking socket | non-blocking I/O |
| .368500 | 1528 | `read(8<socket>) = 82` | HTTP isteği okundu: `GET / HTTP/1.1` | socket alış tamponu |
| .369655 → .374164 | 1528 | `pread64(3</data/blob.dat>)` **~4.5 ms** | 1 GB veri dosyasından rastgele 4 KB, `O_DIRECT` (page cache'i atlar) | **dosya**, blok katmanı, disk kuyruğu. İsteğin en pahalı adımı |
| .374259 | 1528 | `write(6<eventfd>)` | Go çalışma zamanı uyuyan ağ thread'ini dürtüyor | eventfd ile thread'ler arası bildirim |
| .374733 | 1528 | `write(21<socket>, "INCR hits")` | Redis'e (cache konteyneri) komut | socket, konteyner köprü ağı |
| .376089 | 1528 | `read(21<socket>) = ":2179683"` | Redis cevabı: sayaç | |
| .376420 | 1528 | `write(4</data/requests.log>, 4096)` | Log satırı (page cache'e yazılır; her 20 istekte `fsync`) | **dosya**, page cache, gecikmeli yazma |
| .377143 | 1528 | `write(8<socket>, "HTTP/1.1 200 OK...")` = 148 | Cevap istemciye | socket gönderim tamponu |
| .378431 | 1528 | `read(8<socket>) = -1 EAGAIN` | Aynı bağlantıdan yeni istek yok; goroutine epoll'a döner | non-blocking I/O + epoll |

İsteğin sunucudaki toplam süresi ~13 ms (`accept4` → cevap `write`). Bunun ~4.5 ms'si tek
`pread64`: disk okuması, Server1'in 50 MB/s ile sınırlı diskinde. Disk komşusunun p99'u
neden bu kadar bozduğunun doğrudan kanıtı.

## Yük altında (10 sn, wrk -c8, ~470 istek/sn) — `ozet.txt`

| syscall | çağrı | Açıklama |
|---|---|---|
| `futex` | 5 754 | Go thread'lerinin uyuyup uyanması (goroutine zamanlayıcısı, kilitler). **thread** senkronizasyonu (H6) |
| `read` | 17 397 (7 849 EAGAIN) | Socket okumaları; EAGAIN'ler non-blocking socket'te "veri yok, epoll'a dön" |
| `write` | 14 175 | HTTP cevapları, Redis komutları, log satırları |
| `pread64` | 4 723 | İstek başına bir disk okuması (O_DIRECT); çağrı başına ortalama ~1.1 ms |
| `nanosleep` | 6 806 | Go çalışma zamanının boşta bekleme döngüsü |
| `epoll_pwait` | 3 646 | Ağ olaylarını bekleme |
| `fsync` | 236 | Her 20 istekte bir log'u diske zorla yazma |

**Not:** `fork`/`clone` görülmüyor: Go her istek için yeni süreç ya da thread açmaz;
sabit bir thread havuzu (11 thread) üzerinde binlerce goroutine çalıştırır (M:N modeli, H3).
Bağlantıyı kabul eden ve isteği işleyen thread'in farklı olması (2277 → 1528) bunu gösteriyor.
