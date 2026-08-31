# FullMod

<a href="https://github.com/MyWebShelter/FullMod/releases/latest/download/FullMod-2.0.pkg">
  <img src="assets/indir.png" alt="Mac için indir, FullMod 2.0 (.pkg)" width="620">
</a>

İlk açılışta macOS uyarı verirse: [nasıl aşılır](#apple-tarafından-doğrulanamadı-uyarısı)

macOS menü çubuğundan sıcaklık, fan, güç ve sistem yükü takibi, ayrıca fan kademesi
kontrolü. Apple Silicon için yazıldı.

> **English:** menu-bar temperature / fan / power monitor with manual fan control for Apple
> Silicon Macs. See [English](#english) below.

<img src="assets/menubar.png" alt="Menü çubuğunda sıcaklık, fan, CPU, RAM, SSD, ağ hızı ve pil" width="70%">

<p align="center">
  <img src="assets/popover-cpu.png" alt="CPU paneli: kullanım geçmişi, çekirdekler, en çok kullanan süreçler" width="40%">
  <img src="assets/popover-net.png" alt="Ağ paneli: indirme/yükleme grafiği, arayüz, yerel IP" width="40%">
</p>

Her modül menü çubuğunda ayrı bir öğe; tıklayınca grafikli bir panel açılır, sağ tık ayar menüsünü getirir.

<img src="assets/panel-disk.png" alt="Kontrol Paneli: disk haritası" width="70%">

Kontrol Paneli (sağ tık → Kontrol Paneli…): canlı grafikler, bellek, disk haritası, temizlik, pano geçmişi, başlatıcı, etkinlik kaydı, fan ve ayarlar.

<p align="center">
  <img src="assets/menu.png" alt="FullMod menüsü ve fan kademesi" width="62%">
</p>

<p align="center">
  <img src="assets/glow.png" alt="Şarj çerçevesi yeşil: fişte, %80 üstü" width="49%">
  <img src="assets/glow-red.png" alt="Şarj çerçevesi kırmızı: pilde, %20 altı" width="49%">
</p>

Şarj çerçevesi: fişteyken %80 üstünde yeşil, pildeyken %20 altında kırmızı.

*Ekran görüntüleri temsilîdir: arayüz birebir, değerler örnek.*

---

## Ne yapıyor

| | |
|---|---|
| **Menü çubuğu** | Sıcaklık, fan, CPU, GPU, bellek, disk, ağ ve pil; her biri ayrı bir öğe (Stats tarzı küçük widget'lar). Hangileri görüneceği menüden seçilir, ⌘ ile sürükleyip sıralanır |
| **Paneller** | Öğeye tıklayınca: kullanım geçmişi grafiği, ayrıntılar, CPU/bellek için en çok kullanan süreçler, çekirdek başına yük, disk doluluğu, ağ arayüzü ve yerel IP, pil sağlığı/döngü/sıcaklık/güç. Fan panelinde kademe düğmeleri |
| **Fan kademesi** | Otomatik (sistem varsayılanı) · Orta · Tam güç |
| **Sıcaklığa göre otomatik** | Serin (70° orta / 85° tam) · Dengeli (80° / 90°) · Sessiz (88° / 95°). Histerezisli, fan sürekli inip çıkmaz |
| **Kontrol Paneli** | Sağ tık → Kontrol Paneli: Genel Bakış (canlı grafikler), Bellek (uygulamalar, kapat), Disk Analizi (harita, en büyük / aynı / eski / boyut üstü dosyalar, sil), Temizlik (önemsiz dosyalar, Çöp, kalıntılar, tarayıcı verileri), Pano Geçmişi, Başlatıcı (Terminal kısayolları), Etkinlik Kaydı (uygulama kullanımı, imza, işaretleme, isteğe bağlı VirusTotal), Fan ve Sıcaklık, Ayarlar |
| **Pano** | Pano geçmişi: ⌘⌥V ile sekmeli (metin / bağlantı / resim / dosya) arama penceresi, tek tıkla yapıştırma, 200 kayıt sınırı, parola yöneticisi kopyaları kaydedilmez |
| **Fare** | Fare tekerleği ters (trackpad değişmez) ve kırmızı çarpı son pencereyse uygulamadan çıkar (RedQuits gibi). Erişilebilirlik izni ister, menüden açılır/kapanır |
| **Şarj çerçevesi** | %80+ fişteyken ekran kenarı yeşil, %20− pildeyken kırmızı; 1 sn'lik yumuşak geçiş |
| **Tüm sensörler** | Makinedeki bütün sıcaklık sensörleri alt menüde |
| **Güncelleme sıklığı** | Menüden ayarlanır |
| **Girişte başlat** | Menüden açılır/kapanır |

Sıcaklıklar SMC ve `IOHIDEventSystem` üzerinden okunur (root gerekmez). Fan devri, güç değerleri
ve fan kontrolü SMC üzerinden yapılır. Ağ erişimi yok; tek istisna, kendi VirusTotal anahtarını
girersen açılan uygulamaların SHA-256 özetinin sorgulanması (dosya yüklenmez).

## Gereksinimler

- Apple Silicon Mac (arm64)
- macOS 13 veya üstü
- Xcode Command Line Tools (`xcode-select --install`), yalnızca kaynaktan derleyeceksen

## Kurulum

### Hazır paketle (kolay yol)

**[⬇ FullMod 1.1 indir (.pkg, 129 KB)](https://github.com/MyWebShelter/FullMod/releases/latest/download/FullMod-2.0.pkg)**. İndir, çift tıkla, bitti.
Eski sürümler [sürümler sayfasında](https://github.com/MyWebShelter/FullMod/releases). Paket uygulamayı `/Applications` altına kurar, fan
yardımcısını yükler ve girişte otomatik başlatmayı ayarlar.

### "Apple tarafından doğrulanamadı" uyarısı

Paket **ad-hoc imzalı**, Apple tarafından notarize edilmiş değil. O damga yılda 99 $'lık
bir geliştirici hesabı istiyor. Çoğu Mac'te ilk açılışta uyarı çıkar; üç yoldan biri yeter:

1. **Sağ tık → Aç** (en kolay). Çift tıklama; sağ tıkla ya da Control basılı tıkla, *Aç*
   de, çıkan uyarıdaki *Aç* düğmesine bas.
2. **Sistem Ayarları → Gizlilik ve Güvenlik → Yine de Aç** (macOS 15 ve üstünde genelde
   bu gerekir). Önce bir kez çift tıkla, uyarıyı kapat, sonra ayarlara git.
3. **Karantina etiketini sil** (son çare):
   ```
   xattr -d com.apple.quarantine ~/Downloads/FullMod-2.0.pkg
   ```

Ne indirdiğinden emin olmak için üç yol var, üçü de açık:

```
shasum -a 256 ~/Downloads/FullMod-2.0.pkg
```

Çıkan özet, sürüm notlarındaki SHA-256 ile aynı olmalı. [VirusTotal taraması](https://www.virustotal.com/gui/file/ed6642c456dc5d2fac894339d88b16a2c37fd8277df55017e1008e6e7b6c573d). Ya da kaynağı okuyup `bash build.sh` ile kendin derle.

### Kaynaktan derleyerek

```bash
git clone https://github.com/MyWebShelter/FullMod.git
cd FullMod
bash build.sh          # derler, /Applications altına kurar, girişte başlatmayı ayarlar
sudo ./install-helper.sh   # fan kontrolü için root yardımcısı
```

Kendi `.pkg` dosyanı üretmek için: `bash make-installer.sh` → `dist/FullMod-2.0.pkg`

## Sistemde ne değişiyor

| Ne | Nerede |
|---|---|
| Uygulama | `/Applications/FullMod.app` |
| Girişte başlatma | `~/Library/LaunchAgents/com.fullmod.agent.plist` |
| Root yardımcı | `/usr/local/libexec/fullmodd` |
| LaunchDaemon | `/Library/LaunchDaemons/com.fullmod.helper.plist` |
| Komut soketi | `/var/run/fullmod.sock` (root:admin, 0660) |
| Ayarlar | `defaults` alanı `com.fullmod.app` |

Uygulama internete çıkmaz, telemetri toplamaz, hiçbir veriyi dışarı göndermez.

## Kaldırma

Yalnızca fan kontrolünü kaldırmak (fan sisteme geri döner):

```bash
sudo ./uninstall-helper.sh
```

Her şeyi kaldırmak:

```bash
sudo /Applications/FullMod.app/Contents/Resources/uninstall-helper.sh
launchctl bootout gui/$(id -u)/com.fullmod.agent
rm -rf /Applications/FullMod.app
rm -f ~/Library/LaunchAgents/com.fullmod.agent.plist
defaults delete com.fullmod.app
```

## Root yardımcı neden gerekiyor

SMC'ye yazmak root ister, uygulama ise normal kullanıcı olarak çalışır. Yazma yetkisi
tek bir küçük daemon'da toplandı; uygulama ona Unix soketi üzerinden `auto` / `rpm N` /
`status` komutları yollar. Yalnızca `F0md` ve `F0Tg` anahtarlarına yazılır, başka
hiçbir SMC anahtarına dokunulmaz.

Apple Silicon firmware'i tek seferlik fan komutunu ~1 saniye içinde geri alır, bu yüzden
daemon hedefi saniyede bir yeniden yazar. Uygulamadan 30 saniye haber gelmezse (çökme,
çıkış, uyku) fan sistem otomatiğine döner. Yani FullMod ölürse fanın kontrolü sende
kalmaz, macOS'a geri geçer.

## Uyarı

Fanı elle tam güce almak makineyi soğutur ama gürültü ve aşınma pahasına. Fanı düşük
tutmak ise ısınmaya yol açabilir. FullMod fan devrini yalnızca firmware'in izin verdiği
min–max aralığında değiştirir, ama yine de ne yaptığını bilerek kullan. Yazılım
olduğu gibi, garantisiz sunulur.

## Proje yapısı

```
Sources/                       menü çubuğu uygulaması (AppKit + SwiftUI, Swift)
  AppDelegate(+Widgets/Popovers/Menu/ControlPanel/GlowFan/Actions)
                               ölçüm döngüsü, menü çubuğu öğeleri, ayar menüsü, panel bağlantısı
  Modules / Widgets / Popover  modül listesi, menü çubuğu çizimleri, tıklanınca açılan panel
  ControlPanel + Panel+*       Kontrol Paneli penceresi ve bölümleri (SwiftUI, Charts)
  Metrics                      panelin baktığı canlı veri modeli
  Sensors / SMC                sıcaklık (SMC çekirdek anahtarları + IOHID), fan, güç
  FanControl / FanRule         yardımcıya soket üzerinden komut, sıcaklık kuralı
  SystemLoad / GPU / Disk / Network / Battery / FPS / Processes
                               ölçüm okuyucuları (alt süreç yok, root gerekmez)
  Clipboard                    pano geçmişi: izleme, kısayol, pencere, yapıştırma
  Mouse                        fare tekerleği ters + kırmızı çarpıyla çıkış (CGEvent tap)
  DiskScanner / Cleaner        disk analizi ve temizlik
  Activity / VirusTotal        etkinlik kaydı, kod imzası sınıfı, isteğe bağlı VirusTotal özeti
  Launcher                     Terminal kısayolları
  EdgeGlow                     ekran kenarı şarj çerçevesi
Helper/main.swift              root daemon: soketi dinler, SMC'ye yazar, watchdog
build.sh                       derle + kur
make-installer.sh              .pkg üret
```

---

## English

**FullMod 2.0** is a macOS menu-bar monitor for temperature, fan RPM, power, CPU, memory, GPU,
disk, network, battery, FPS and clipboard history, with manual fan-speed control, mouse tweaks
and a full Control Panel window. Each module is its own menu-bar
item in the style of Stats; clicking one opens a panel with a history chart, details and
top processes, right-click opens settings. Built for Apple Silicon, developed on a
Mac17,2 · Apple M5.

- Temperatures are read through `IOHIDEventSystem` (no root needed); fan RPM, power and
  fan control go through the SMC.
- Fan modes: **Auto** (system default) · **Medium** · **Full**, plus a temperature-driven
  rule with hysteresis (Cool / Balanced / Quiet).
- A charge frame glows around the screen: green when plugged in above 80%, red on battery
  below 20%.
- No network access, no telemetry, nothing leaves your machine. The only exception is opt-in: if you
  enter your own VirusTotal API key, SHA-256 hashes of launched apps are looked up (files are never uploaded).
- Control Panel window: live charts, memory, disk map (treemap) with largest / duplicate / old files,
  cleanup, clipboard history, launcher, activity log with code-signature checks, fan and settings.

**Install:** download `FullMod-2.0.pkg` from
[Releases](https://github.com/MyWebShelter/FullMod/releases) and double-click it. The package
is ad-hoc signed and **not notarized**, so Gatekeeper will warn on first launch.
Right-click → Open, or allow it in System Settings → Privacy & Security.

**Build from source:** `bash build.sh` then `sudo ./install-helper.sh`.

**Why a root helper:** writing to the SMC requires root. All write access lives in one
small daemon; the app talks to it over a Unix socket (`auto` / `rpm N` / `status`). Only
the `F0md` and `F0Tg` keys are ever written. Apple Silicon firmware reverts one-off fan
commands within ~1 second, so the daemon rewrites the target once per second, and if the
app goes quiet for 30 seconds the fan returns to system control.

**Uninstall:** `sudo ./uninstall-helper.sh` for fan control only, or see the Turkish
section above for a full removal.

Provided as-is, without warranty. Changing fan behaviour is at your own risk.

## Nasıl yazıldı

FullMod yapay zeka yardımıyla yazıldı. Fikir, yön ve testler benden, kodun büyük kısmı
yapay zekayla birlikte çıktı. Bunu saklamaya gerek görmüyorum; nasıl yazıldığından çok
ne yaptığı ve ne yapmadığı önemli, o yüzden kaynak kodun tamamı burada. İncele, değiştir,
kendin derle.

*Written with the help of AI. Direction and testing mine, most of the code came out of
working with an AI assistant. The full source is here; read it, change it, build it
yourself.*

---

MIT lisanslı · [mywebshelter.com](https://mywebshelter.com)
