// api: gürültülü komşu deneyinin kurban servisi.
//
// Her istek üç kaynağa da biraz dokunur; böylece komşu hangi kaynağı sömürürse
// sömürsün etkisi bu servisin gecikmesinde (p99) görünür:
//   CPU   : küçük bir SHA-256 hesabı            (H5: scheduler, cpu.weight)
//   Bellek: büyük bir çalışma kümesinden rastgele page okuma
//                                              (H11: reclaim, page fault, memory.high)
//   Disk  : 1 GB veri dosyasından rastgele 4 KB O_DIRECT okuma (veritabanı gibi;
//           page cache'i atlar, her istek disk kuyruğuna girer) + 4 KB log yazma,
//           her 20 istekte fdatasync              (I/O kuyruğu, io.max)
//   Ağ    : cache (Redis) konteynerine INCR
package main

import (
	"bufio"
	"crypto/sha256"
	"fmt"
	"log"
	"math/rand"
	"net"
	"net/http"
	"os"
	"strconv"
	"sync"
	"syscall"
	"time"
	"unsafe"
)

func env(k, def string) string {
	if v := os.Getenv(k); v != "" {
		return v
	}
	return def
}

func envInt(k string, def int) int {
	if v, err := strconv.Atoi(os.Getenv(k)); err == nil {
		return v
	}
	return def
}

var (
	listen    = env("LISTEN", ":8080")
	redisAddr = env("REDIS_ADDR", "127.0.0.1:6379")
	logPath   = env("LOG_PATH", "/data/requests.log")
	wsMB      = envInt("WORKING_SET_MB", 256) // çalışma kümesi
	cpuKB     = envInt("CPU_KB", 256)         // istek başına hash'lenen veri
	pageTouch = envInt("PAGES_PER_REQ", 64)   // istek başına okunan page sayısı
	syncEvery = envInt("SYNC_EVERY", 20)      // kaç istekte bir fdatasync
	dataPath  = env("DATA_PATH", "/data/blob.dat")
	dataMB    = envInt("DATA_MB", 1024) // O_DIRECT ile okunan veri dosyası
)

var (
	dataFile  *os.File
	dataPages int64
	// O_DIRECT, bellek adresi 4096'ya hizalı tampon ister
	alignedPool = sync.Pool{New: func() any { return alignedBuf(pageSize) }}
)

func alignedBuf(n int) []byte {
	raw := make([]byte, n+pageSize)
	off := int(uintptr(unsafe.Pointer(&raw[0])) & (pageSize - 1))
	if off != 0 {
		off = pageSize - off
	}
	return raw[off : off+n]
}

// prepareData veri dosyası yoksa (ya da boyutu yanlışsa) gerçekten yazarak oluşturur;
// seyrek (sparse) dosya olsaydı okumalar diske gitmezdi.
func prepareData() {
	want := int64(dataMB) << 20
	if st, err := os.Stat(dataPath); err != nil || st.Size() != want {
		log.Printf("veri dosyası oluşturuluyor: %s (%d MB)", dataPath, dataMB)
		f, err := os.Create(dataPath)
		if err != nil {
			log.Fatal(err)
		}
		chunk := make([]byte, 1<<20)
		for i := range chunk {
			chunk[i] = byte(i * 7)
		}
		for i := 0; i < dataMB; i++ {
			if _, err := f.Write(chunk); err != nil {
				log.Fatal(err)
			}
		}
		f.Sync()
		f.Close()
	}
	fd, err := syscall.Open(dataPath, syscall.O_RDONLY|syscall.O_DIRECT, 0)
	if err != nil {
		log.Fatal(err)
	}
	dataFile = os.NewFile(uintptr(fd), dataPath)
	dataPages = want / pageSize
}

// diskRead veri dosyasından rastgele bir page'i page cache'i atlayarak okur.
func diskRead(r *rand.Rand) (byte, error) {
	buf := alignedPool.Get().([]byte)
	defer alignedPool.Put(buf)
	if _, err := dataFile.ReadAt(buf, r.Int63n(dataPages)*pageSize); err != nil {
		return 0, err
	}
	return buf[0], nil
}

const pageSize = 4096

var (
	workingSet []byte
	logMu      sync.Mutex
	logFile    *os.File
	logCount   int
	redisPool  = sync.Pool{New: func() any { return dialRedis() }}
)

type redisConn struct {
	c net.Conn
	r *bufio.Reader
}

func dialRedis() any {
	c, err := net.DialTimeout("tcp", redisAddr, 2*time.Second)
	if err != nil {
		return nil
	}
	return &redisConn{c: c, r: bufio.NewReader(c)}
}

// redisIncr, RESP protokolüyle "INCR hits" gönderir (kütüphanesiz, kısa tutmak için).
func redisIncr() (int64, error) {
	v := redisPool.Get()
	rc, _ := v.(*redisConn)
	if rc == nil {
		return 0, fmt.Errorf("redis bağlantısı yok")
	}
	rc.c.SetDeadline(time.Now().Add(2 * time.Second))
	if _, err := rc.c.Write([]byte("*2\r\n$4\r\nINCR\r\n$4\r\nhits\r\n")); err != nil {
		rc.c.Close()
		return 0, err
	}
	line, err := rc.r.ReadString('\n')
	if err != nil || len(line) < 3 || line[0] != ':' {
		rc.c.Close()
		return 0, fmt.Errorf("redis cevabı: %q %v", line, err)
	}
	redisPool.Put(rc)
	return strconv.ParseInt(line[1:len(line)-2], 10, 64)
}

func cpuWork(buf []byte) [32]byte {
	return sha256.Sum256(buf)
}

// memWork çalışma kümesinden rastgele page'ler okur. Bu page'ler komşu yüzünden
// RAM'den atıldıysa (swap) her okuma bir page fault olur ve istek yavaşlar.
func memWork(r *rand.Rand) byte {
	var x byte
	pages := len(workingSet) / pageSize
	for i := 0; i < pageTouch; i++ {
		x ^= workingSet[r.Intn(pages)*pageSize]
	}
	return x
}

// ioWork log satırını yazar (page cache'e). Her syncEvery istekte bir, o isteği
// yapan goroutine dosyayı diske senkronlar; kilit senkron sırasında tutulmaz,
// böylece diğer istekler sıraya girmez. Disk komşusu varken senkron eden istek
// ve kirli page sınırına takılan yazmalar yavaşlar: etkisi p99'da görünür.
func ioWork(line []byte) error {
	logMu.Lock()
	_, err := logFile.Write(line)
	logCount++
	doSync := logCount%syncEvery == 0
	logMu.Unlock()
	if err != nil {
		return err
	}
	if doSync {
		return logFile.Sync()
	}
	return nil
}

func handler(w http.ResponseWriter, req *http.Request) {
	start := time.Now()
	r := rand.New(rand.NewSource(start.UnixNano()))

	buf := make([]byte, cpuKB*1024)
	sum := cpuWork(buf)
	m := memWork(r)
	d, err := diskRead(r)
	if err != nil {
		http.Error(w, err.Error(), http.StatusInternalServerError)
		return
	}
	m ^= d
	hits, err := redisIncr()
	if err != nil {
		http.Error(w, err.Error(), http.StatusBadGateway)
		return
	}
	line := make([]byte, pageSize)
	copy(line, fmt.Sprintf("%s hit=%d sum=%x m=%d\n", start.Format(time.RFC3339Nano), hits, sum[:4], m))
	if err := ioWork(line); err != nil {
		http.Error(w, err.Error(), http.StatusInternalServerError)
		return
	}
	fmt.Fprintf(w, "ok hit=%d took=%s\n", hits, time.Since(start))
}

func main() {
	workingSet = make([]byte, wsMB<<20)
	for i := range workingSet { // page'leri gerçekten RAM'e getir
		workingSet[i] = byte(i)
	}
	prepareData()
	var err error
	logFile, err = os.OpenFile(logPath, os.O_CREATE|os.O_WRONLY|os.O_TRUNC, 0o644)
	if err != nil {
		log.Fatal(err)
	}
	http.HandleFunc("/", handler)
	http.HandleFunc("/healthz", func(w http.ResponseWriter, _ *http.Request) { fmt.Fprintln(w, "ok") })
	log.Printf("api %s dinliyor (ws=%dMB, cpu=%dKB, pages=%d, data=%dMB O_DIRECT, sync=1/%d, redis=%s)", listen, wsMB, cpuKB, pageTouch, dataMB, syncEvery, redisAddr)
	log.Fatal(http.ListenAndServe(listen, nil))
}
