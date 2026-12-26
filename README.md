<div align="center">

<img src="assets/logo/icon-master-1024.png" width="128" alt="Nabız icon">

# Nabız

**Your Mac and your Android phone, on each other's screen.**

A native macOS menu bar app and an Android companion. See each other's CPU, memory, storage, battery and network live, handle your phone's **calls and notifications** from the Mac, and keep an eye on your **Claude, Codex and Cursor limits** on both.
Local network only. No cloud, no account, end‑to‑end encrypted.

[Website](https://nabiz-site.pages.dev) · [English](#english) · [Türkçe](#türkçe)

By **Abdulkadir Serdar**. The interface is Turkish for now (English UI is planned). / Arayüz şimdilik Türkçe.

![CI](https://github.com/serdarabdulkadir/nabiz/actions/workflows/ci.yml/badge.svg)
![License: MIT](https://img.shields.io/badge/license-MIT-black.svg)
![macOS 14+](https://img.shields.io/badge/macOS-14%2B-black.svg)
![Android 8+](https://img.shields.io/badge/Android-8%2B-black.svg)

<br>

<img src="assets/screenshots/mac-panel.png" width="300" alt="Nabız menu bar panel on macOS">

</div>

---

## Quick install

**macOS** (14+, Apple Silicon & Intel) — paste into Terminal:

```bash
curl -fsSL https://raw.githubusercontent.com/serdarabdulkadir/nabiz/main/scripts/install-mac.sh | bash
```

The script verifies the release `Nabiz-mac.zip.sha256` and the code signature (`codesign --verify --deep --strict`, Team ID `2D7AB2FL8C`; ad-hoc builds print a warning) before installing, and stops if either check fails.

**Android** (8+) — download **`Nabiz.apk`** from the [latest release](https://github.com/serdarabdulkadir/nabiz/releases/latest) and open it on your phone.
For automatic updates, add `https://github.com/serdarabdulkadir/nabiz` to [Obtainium](https://obtainium.imranr.dev).

**Windows** (10 and 11, 64-bit) *(beta)* — download [**`Nabiz-windows.exe`**](https://github.com/serdarabdulkadir/nabiz/releases/latest/download/Nabiz-windows.exe) and open it. No administrator rights needed.
The installer is not code-signed yet, so SmartScreen may warn: choose *More info → Run anyway*. When Windows Firewall asks, allow **private networks**, or the phone cannot find the PC.
The interface is in Turkish for now. The first Windows version shows device status and shares files, clipboard and links with the phone. Calls, notifications, remote control and the remote room are not there yet.

**iPhone / iPad** — there is no app yet, and nothing to install: on the Mac open Panel → *Aktar* → *Tarayıcıdan bağlan*, scan the QR code with the iPhone camera and send files from Safari.

**Homebrew** (once the tap repo exists; see `dist/homebrew/README.md`): `brew install --cask serdarabdulkadir/nabiz/nabiz`

Open Nabız on both devices on the same Wi‑Fi and confirm the 6‑digit code. Full walkthrough: [Setup, step by step](#setup-step-by-step).

---

## English

### What it does

| | On the Mac | On the phone |
|---|---|---|
| **Own stats** | CPU (performance / efficiency cores), GPU, memory + pressure, disk, network ↑↓, battery health & cycles, uptime, CPU temperature & fans, top 5 processes, Bluetooth device batteries, 10‑minute history graphs | Battery (level, charging, temperature), memory, storage, network, thermal status, 10‑minute history graphs |
| **The other device** | *Phone* tab in the menu bar panel | Mac card as a **Live Update** notification (Android 16 `ProgressStyle`; status bar chip / Xiaomi HyperOS *Super Island*) |
| **Calls** *(new in 0.4)* | Floating call bubble: answer, decline, hang up, live timer. Recent & missed calls, contacts, dial pad — click any number to call from the phone | Shares call state, contacts and call history — only if you turn it on |
| **Notifications** *(new in 0.4)* | Phone notifications in the panel, in a Phone window and as macOS banners. **Reply** inline or from the banner, dismiss one, or clear all | Shares notifications — only if you turn it on |
| **AI limits** *(new in 0.5)* | Claude, Codex and Cursor usage: 5‑hour and weekly limits, "full in 33 min at this pace", alerts at 75 % / 90 % and on reset, several accounts per tool, an **AI** column and 4 icon styles in the menu bar | The same cards in an **AI** tab (only percentages travel to the phone, never tokens) |
| **Aktar — file transfer** *(new in 0.6)* | Drop files on the **Aktar** tab, or pick them; accept incoming files from a notification. Saved to `~/Downloads/Nabız` | Share from Gallery or any app → **Nabız**; photos/videos land in the Gallery, other files in `Download/Nabız` |
| **Remote actions** | — | Refresh, lock screen, sleep, wake display; Quick Settings tile |
| **Alerts** | Battery, charging, storage, CPU, memory, thermal and connection alerts with per‑device thresholds, hysteresis and cool‑down | Same alert engine, shown on the phone |
| **Look** | SwiftUI `MenuBarExtra`, Liquid Glass on macOS 26 (material fallback before 26), 6 menu bar styles | Jetpack Compose, light + dark, 5 notification designs |

Honest numbers only: anything that can't be read is shown as `--`. Android 8+ doesn't expose CPU usage, so the phone has no CPU tile.

### Platforms

| Platform | Status |
|---|---|
| macOS 14+ (Apple Silicon & Intel) | ✅ Menu bar app |
| Android 8+ (Live Update on Android 16+) | ✅ App + live notification |
| Windows 10 / 11 (64-bit) | 🧪 Beta: status, files, clipboard, links |
| iOS | 🌐 File transfer from Safari with a Mac; app planned — see [Roadmap](#roadmap) |

### Setup, step by step

**1. Install on the Mac**

1. Paste the [Quick install](#quick-install) command into Terminal. It downloads the latest `Nabiz-mac.zip`, copies `Nabız.app` to `/Applications` and opens it.
2. The Nabız icon appears in the menu bar. Click it to open the panel.
3. Allow **Local Network** and **Notifications** when macOS asks. If you denied notifications once, Nabız shows a shortcut to *System Settings → Notifications → Nabız*.

> The app is ad‑hoc signed, not notarized, so the script removes the download quarantine flag. Prefer doing it by hand? Download the zip from [Releases](https://github.com/serdarabdulkadir/nabiz/releases/latest), move the app to Applications, then right‑click → *Open* on first launch.

**2. Install on the phone**

1. Download `Nabiz.apk` from the [latest release](https://github.com/serdarabdulkadir/nabiz/releases/latest) and open it. Allow "install unknown apps" for your browser or file manager when asked.
2. Open Nabız and allow notifications (needed for the Mac card).
3. **Xiaomi / HyperOS / MIUI:** turn on *Autostart* and set battery to *No restrictions*, or the system will stop the live card. The app links you to both settings.

**3. Pair**

1. Keep both devices on the same Wi‑Fi (or the same hotspot).
2. The phone finds the Mac by itself. Both screens show a **6‑digit code**.
3. If the codes match, tap **Onayla** (Confirm) on both. Pairing is remembered; next time they reconnect on their own.

**4. Turn on calls & notifications** *(optional)*

On the phone: **Ayarlar → Mac ile paylaş** (*Settings → Share with Mac*; the app's interface is in Turkish). Everything here is **off by default**; turn on only what you want.

| Switch | What the Mac gets | What Android asks for |
|---|---|---|
| **Bildirimler** (Notifications) | Your notifications; reply, dismiss, clear all | *Notification access* (opens the system page — enable Nabız) |
| **Aramaları yönet** (Manage calls) | Incoming / ongoing call, answer, decline, hang up, dial | Phone, answer calls, make calls, call log (call log is needed on Android 9+ to see the caller's number) |
| **Kişiler** (Contacts) | Contact names and numbers (search, caller names) | Contacts |
| **Arama geçmişi** (Call history) | Recent and missed calls | Call log |

> **Xiaomi / HyperOS:** if *Notification access* is greyed out ("Restricted setting"), open *Settings → Apps → Nabız*, tap **⋮ → Allow restricted settings**, then try again.

The panel only shows a tile for what you turned on. You can hide the *Phone notifications* and *Phone calls* tiles in Mac **Settings → Modules**, and switch off Mac banners or the call bubble in **Settings → Phone**.

**5. Away from home** *(optional)*

Put both devices on the same [Tailscale](https://tailscale.com) network and enter the Mac's Tailscale address on the phone (**Ayarlar → Uzak adres**). The Mac shows its own Tailscale address in Settings. Pairing itself still only happens on the local network.

### How it works

```
 ┌──────────── Mac (server) ────────────┐        ┌────────── Android (client) ──────────┐
 │ Menu bar panel · Phone window        │        │ Live Update card · Quick Settings    │
 │ Call bubble · macOS banners          │        │ Foreground service                   │
 │                                      │        │  ├─ stats sampler                    │
 │ Bonjour  _nabiz._tcp  :47821  ◀──────┼─ Wi‑Fi ┼──┤  ├─ call listener (TelephonyCallback)│
 │                                      │  TCP   │  ├─ contacts / call log reader       │
 │ ECDH P‑256 → HKDF → AES‑256‑GCM  ◀───┼────────┼──┘  └─ NotificationListenerService   │
 └──────────────────────────────────────┘        └──────────────────────────────────────┘
```

1. **Discovery.** The Mac advertises `_nabiz._tcp` over Bonjour on port `47821`. The phone finds it on the same network.
2. **Pairing.** Each device has a long‑lived P‑256 key. On first contact both derive the same session keys (ECDH + HKDF‑SHA256) and show a 6‑digit code built from them; a man in the middle would produce different codes. After you confirm, each side pins the other's public key.
3. **Messages.** Every message is a small JSON object, encrypted with AES‑256‑GCM, with a counter that rejects replays. Stats flow every 2 s while a screen is open, 10 s otherwise.
4. **Calls.** The phone listens for call state, sends it to the Mac, and runs *answer / decline / hang up / dial* through Android's `TelecomManager` when the Mac asks.
5. **Notifications.** A `NotificationListenerService` forwards new and removed notifications (skipping ongoing, media, call and Nabız's own). *Reply* uses the notification's own reply action, the same as replying from the shade.

Full wire format and test vectors: [`docs/protokol.md`](docs/protokol.md). Both apps' tests read the shared examples in [`docs/fixtures/`](docs/fixtures).

### AI limits

Based on [AI Limit Tracker](https://github.com/bahadirnuroglu/ai_limit_tracker) by Bahadır Nuroğlu (MIT, used with permission — see [`mac/THIRD_PARTY.md`](mac/THIRD_PARTY.md)).

1. On the Mac: **Settings → AI**. Turn on Claude, Codex or Cursor.
2. If you already use Claude Code / Codex CLI / Cursor on this Mac, Nabız reads their existing session — nothing else to do. macOS may ask once for your password to read Claude Code's session: choose **Always Allow**.
3. Not signed in? **Giriş yap** starts the tool's own sign‑in in your browser. Another account (work / personal)? **Hesap ekle** opens a sign‑in window with its own separate cookie store.
4. Pick a menu bar style in **Settings → Menu Bar → AI simgesi**.

Nabız never stores or refreshes these tokens and doesn't use any tool's OAuth client id; it only reads what the tools themselves saved. It reads undocumented usage endpoints, so a provider change can break it.

### Aktar (file transfer)

AirDrop‑style transfer between the Mac and the phone, over the same paired, end‑to‑end encrypted link (data on a separate TCP connection, port 47823).

- **Phone → Mac:** in Gallery (or any app) tap **Share → Nabız**. On the Mac, accept from the notification. Files go to `~/Downloads/Nabız` (change it in **Settings → Phone → Aktar**).
- **Mac → phone:** drop files on the **Aktar** tab of the panel, or tap **Dosya seç**. Photos go to `Pictures/Nabız`, videos to `Movies/Nabız`, everything else to `Download/Nabız`.
- Files are sent byte for byte: no re‑encoding, EXIF and capture date kept, SHA‑256 checked, an interrupted transfer resumes where it stopped.
- Incoming files ask first; **auto‑accept from the paired device** is an option (off by default).
- **Browser (0.7):** for devices without the app (iPhone Safari, Windows, Linux). Panel → Aktar → **Tarayıcıdan bağlan** shows a QR code; the page is served by the Mac, works offline, and file names and contents are encrypted in the browser. Every new browser and every offer is approved on the Mac.
- **Cloud room (Cloudflare):** the same QR now opens a free Cloudflare Workers site, so a phone on mobile data or another Wi‑Fi can still send and receive files. The site only relays bytes live and stores nothing; files, names and the Mac name are end‑to‑end encrypted (P‑256 + AES‑GCM, key in the QR's URL fragment). The local address stays available under **Aynı Wi‑Fi'da**. Source and protocol: `web/`, `docs/protokol.md` section 16.
- **LocalSend (0.9):** the Mac shows up for, and sees, devices running [LocalSend](https://localsend.org) on the same network, in the same device row. Incoming offers are always asked first (no PIN). Turn it off in **Settings → Aktar → LocalSend cihazlarıyla paylaş**. Encryption: Nabız serves HTTPS with its own self‑signed certificate (no cost, no account), so transfers with LocalSend apps are encrypted in both directions; the certificate is checked against the announced fingerprint. Older or unencrypted LocalSend clients still work over plain HTTP on the same port and show as "LocalSend · şifresiz"; turn on **Yalnız şifreli bağlantı kabul et** to refuse them. Nabız ↔ Nabız and the browser path are always encrypted.
- **Quick Share receive:** Android phones can send files, text and links to the Mac from the built-in **Share → Quick Share** menu, without Nabız on the phone. Receive only, same Wi-Fi only, visibility "Everyone". Every incoming share is asked first and shows the 4-digit PIN the phone displays. Turn it off in **Settings → Aktar → Quick Share ile alma**. Built only from Google's Apache-2.0 sources (google/nearby, google/ukey2).
- **Remote room (0.10):** once paired, the phone and the Mac find each other anywhere, with no Tailscale and no QR: both meet in the same Cloudflare relay room, whose name and token are derived from the paired keys. The usual encrypted Nabız channel runs on top, so stats, notifications, calls, AI and Aktar all work remotely. The relay sees no content. Turn it off in **Settings → Remote access** (on by default). Protocol: `docs/protokol.md` section 17.
- **Daily conveniences:** shared clipboard (text and images; password-manager items are never sent), open a link on the other device (Services menu "Telefonda aç" on the Mac, panel link field), screenshots sent to the other device automatically (off by default), **Find my phone** (rings at full volume even in silent mode), and a "Now playing" tile with media keys and volume for the phone. Each one has a switch in Settings. Protocol: `docs/protokol.md` section 18.
- **Smart media keys:** volume, play and next / previous keys control whichever device is playing. If both are playing, keys stay on their own device; hold Option on the Mac to always keep them local. Needs Accessibility permission on the Mac and notification access on the phone. The Mac only sends "playing" and the volume level, never what you are listening to. Can be turned off in Settings.
- **Since 0.11:** camera, document scan and remote control of the phone from the Mac; Mac notifications, files and screen on the phone; lock and wake the Mac; phone sensors and location; Android home-screen widget; charge limit alerts. Each has its own switch in Settings, sensitive ones off by default.
- **Phone files, photo backup, SMS (Mac side, wave 2):** a **Dosyalar** tab in the Phone window to browse the phone's storage and download selected items (the phone sends them through Aktar, accepted without asking); **Settings → Fotoğraf yedekleme** to accept the phone's photo backup into `~/Pictures/Nabız Yedek/YYYY/MM` (off by default, same name and size is skipped); a **Mesajlar** tab to read and send SMS, with a new-message banner and inline reply. Every switch is off by default on the phone; nothing is written to disk except files you download and backed-up photos. Protocol: `docs/protokol.md` section 19.

### Privacy

- No servers, no accounts, no analytics. Data only travels between your own two paired devices, encrypted.
- Calls, contacts, call history and notifications are **off by default** and each needs its own switch plus the Android permission.
- The Mac keeps phone data **in memory only**: it's dropped when the phone disconnects or you turn a switch off. (macOS itself keeps the banners it showed in Notification Center, like any app.)
- While the Mac is locked or its display is off, banners show only the app name, never the message.
- Pairing keys: Mac in `~/Library/Application Support/Nabiz/` (mode `0600`), phone in a Keystore‑wrapped store.
- Call audio stays on the phone or your earbuds. Nabız never records or routes audio.

### Troubleshooting

| Problem | Fix |
|---|---|
| Phone can't find the Mac | Same Wi‑Fi? On the Mac: *System Settings → Privacy & Security → Local Network → Nabız* on. Guest / office networks often block device‑to‑device traffic; a phone hotspot works. |
| "Pairing key changed" | You reinstalled one side. Remove the pairing in Settings on both and pair again. |
| Live card disappears on Xiaomi | Autostart on, battery *No restrictions*, and lock Nabız in the recent‑apps screen. |
| No notifications on the Mac | Phone: *Mac ile paylaş → Bildirimler* on and *Notification access* granted. Mac: *Settings → Telefon → Telefon bildirimlerini Mac'te göster* on, and macOS notifications allowed for Nabız. |
| Hang up doesn't work | Some Xiaomi builds limit ending calls from other apps. Answer / decline usually still works. |
| "Different version" message | Update both apps to the same release. |

### Build from source

```bash
# macOS (Xcode 26 / Swift 6 toolchain)
cd mac
swift build && swift test
scripts/paketle.sh --ac                 # ~/Applications/Nabız.app, opens it
UNIVERSAL=1 scripts/paketle.sh          # Intel + Apple Silicon build

# Android (JDK 17): two flavors, "tam" (full, GitHub/Obtainium) and "play" (Google Play, see docs/play-surumu.md)
cd android
./gradlew assembleTamDebug testTamDebugUnitTest testPlayDebugUnitTest
adb install -r app/build/outputs/apk/tam/debug/app-tam-debug.apk
# Release signing: create android/keystore.properties (storeFile, storePassword, keyAlias, keyPassword)
```

Version lives in one place: the root `VERSION` file (line 1 = version, line 2 = build number). Run `scripts/surum-esitle.sh` after changing it.

### Maintainers: release key backup

The Android release keystore and `android/keystore.properties` never go into git. Keep at least two encrypted copies in different places (password manager + encrypted offline drive) and store the passwords separately. If the key is lost, existing users cannot update in place. For Play, enrol in Play App Signing so Google holds the app signing key. Details: `docs/play-surumu.md`.

### Project layout

```
mac/        Swift 6 package: NabizCore (sampling, protocol, contacts, alerts — unit tested) + Nabiz (SwiftUI app)
android/    Kotlin + Compose app: stats, peer link, phone (calls/contacts), notif (listener), service, live card
docs/       wire protocol, design language, alert rules, shared test fixtures
assets/     logo sources, screenshots
```

### Roadmap

- **iOS companion** — a SwiftUI app sharing `NabizCore` that shows the Mac (with a Live Activity). iOS doesn't allow an always‑on background connection, so it needs its own design.
- Windows: calls, notifications, remote control, code signing; Linux packages; F-Droid build without Google services (`dist/fdroid/NOTLAR.md`), Homebrew tap (`dist/homebrew/`).
- Notarized macOS builds (needs a Developer ID certificate).

### Contributing

Issues and pull requests are welcome. Keep the rules in mind: no invented metrics (`--` when unknown), no new dependencies without a reason, logic in `NabizCore` / plain Kotlin with unit tests, UI only draws, sensitive phone features off by default.
Run `swift test` and `./gradlew testDebugUnitTest` before opening a PR. A wire‑format change on one side breaks the other side's fixture tests — that's on purpose.

### License

[MIT](LICENSE)

---

## Türkçe

**Nabız**, Mac ile Android telefonu birbirinin ekranına taşıyan açık kaynak bir uygulama çiftidir. İki cihaz birbirinin CPU, bellek, depolama, pil ve ağ durumunu canlı görür. Telefonun **aramalarını ve bildirimlerini** de Mac'ten yönetirsin. Yalnız yerel ağ: bulut yok, hesap yok, uçtan uca şifreli.

### Neler var

- **Mac (menü çubuğu):** kendi durumu (P/E çekirdekli CPU, GPU, bellek ve basınç, disk, ağ, pil sağlığı, sıcaklık ve fan, ilk 5 süreç, Bluetooth cihaz pilleri, 10 dakikalık grafikler) ve **Telefon** sekmesi.
- **Android:** telefonun kendi durumu ve Mac kartı. Kart, kalıcı canlı bildirimdir (Android 16 Live Update, HyperOS'ta Super Island). Karttan ya da Hızlı Ayarlar kutucuğundan yenile, kilitle, uyut, ekranı uyandır.
- **Aramalar (0.4'te yeni):** gelen aramada Mac'te yüzen baloncuk çıkar; Yanıtla, Reddet, Bitir ve süre sayacı vardır. Son ve cevapsız aramalar, kişiler ve tuş takımı da Mac'te. Bir numaraya tıklayınca arama telefondan başlar.
- **Bildirimler (0.4'te yeni):** telefon bildirimleri panelde, Telefon penceresinde ve macOS bildirimi olarak görünür. Satır içinden ya da bildirimden **yanıt verebilir**, tek tek kapatabilir ya da tümünü kapatabilirsin.
- **AI limitleri (0.5'te yeni):** Claude, Codex ve Cursor için 5 saatlik ve haftalık limitler, "bu hızla 33 dakikada tükenir" tahmini, %75/%90 ve sıfırlanma bildirimleri, araç başına birden çok hesap, menü çubuğunda AI sütunu ve 4 simge stili. Telefonda **AI** sekmesi. Mac'te **Ayarlar → AI**'dan açılır. [Bahadır Nuroğlu'nun AI Limit Tracker](https://github.com/bahadirnuroglu/ai_limit_tracker)'ından uyarlandı (MIT, izinli). Token'lar saklanmaz, telefona yalnız yüzdeler gider.
- **Aktar (0.6'da yeni):** AirDrop gibi dosya aktarımı. Telefonda Galeri'den **Paylaş → Nabız**, Mac'te panelin **Aktar** sekmesine sürükle. Dosya bayt bayt aynı gider (sıkıştırma yok, EXIF ve çekim tarihi korunur), kopunca kaldığı yerden sürer. Mac'te `~/Downloads/Nabız`, telefonda fotoğraf/video Galeri'ye, diğerleri `Download/Nabız`. Gelen dosya önce sorulur; eşleşmiş cihazdan otomatik kabul isteğe bağlı.
- **0.11'den beri:** telefonun kamerası, belge tarama ve uzaktan kumandası Mac'ten; telefonda Mac bildirimleri, dosyaları ve ekranı; Mac'i kilitle ve uyandır; telefon sensörleri ve konum; Android ana ekran widget'ı; şarj sınırı uyarıları. Hepsinin Ayarlar'da anahtarı var, hassas olanlar varsayılan kapalı.
- **Telefon dosyaları, foto yedekleme, SMS (2. dalga, Mac tarafı):** Telefon penceresinde **Dosyalar** sekmesi telefonun depolamasına göz atar, seçilenleri indirir (telefon Aktar ile yollar, sormadan kabul edilir); **Ayarlar → Fotoğraf yedekleme** telefonun foto yedeğini `~/Pictures/Nabız Yedek/YYYY/AA` altına alır (varsayılan kapalı, aynı ad ve boyut atlanır); **Mesajlar** sekmesi SMS okur ve gönderir, yeni mesaj bildirimi ve satır içi yanıtla. Telefonda her anahtar varsayılan kapalıdır; indirdiğin dosyalar ve yedek fotoğraflar dışında diske bir şey yazılmaz. Protokol: `docs/protokol.md` bölüm 19.
- **Tarayıcı (0.7):** uygulaması olmayan cihazlar için (iPhone Safari, Windows, Linux). Panel → Aktar → **Tarayıcıdan bağlan** QR kod gösterir; sayfayı Mac sunar, çevrimdışı çalışır, dosya adı ve içeriği tarayıcıda şifrelenir. Her yeni tarayıcı ve her teklif Mac'te onaylanır.
- **Bulut oda (Cloudflare):** aynı QR artık ücretsiz bir Cloudflare Workers sitesini açar; telefon mobil veride ya da başka Wi‑Fi'dayken de dosya alıp gönderir. Site yalnız baytları canlı aktarır, hiçbir şey saklamaz; dosya, ad ve Mac adı uçtan uca şifrelidir (P‑256 + AES‑GCM, anahtar QR adresinin # kısmında). Yerel adres **Aynı Wi‑Fi'da** seçeneğinde kalır. Kaynak ve protokol: `web/`, `docs/protokol.md` bölüm 16.
- **LocalSend (0.9):** Mac, aynı ağdaki [LocalSend](https://localsend.org) cihazlarına görünür ve onları aynı cihaz sırasında görür. Gelen teklif her zaman sorulur (PIN yok). **Ayarlar → Aktar → LocalSend cihazlarıyla paylaş** ile kapatılır. Şifreleme: Nabız kendi ürettiği sertifikayla HTTPS sunar (ücretsiz, hesap gerekmez); LocalSend uygulamalarıyla aktarım iki yönde de şifrelidir, sertifika duyurulan parmak iziyle doğrulanır. Eski ya da şifresiz LocalSend istemcileri aynı portta düz HTTP ile çalışmaya devam eder ve "LocalSend · şifresiz" görünür; **Yalnız şifreli bağlantı kabul et** ile reddedilir. Nabız ↔ Nabız ve tarayıcı yolu her zaman şifreli.
- **Quick Share ile alma:** Android telefonlar yerleşik **Paylaş → Quick Share** menüsünden, telefonda Nabız olmadan Mac'e dosya, metin ve bağlantı gönderebilir. Yalnız alma, yalnız aynı Wi-Fi, görünürlük "Herkes". Gelen her paylaşım sorulur ve telefonda görünen 4 haneli PIN gösterilir. **Ayarlar → Aktar → Quick Share ile alma** ile kapatılır. Yalnız Google'ın Apache-2.0 kaynaklarından (google/nearby, google/ukey2) yazıldı.
- **Uzak oda (0.10):** eşleştikten sonra telefon ve Mac, Tailscale ya da QR olmadan her yerden birbirini bulur: ikisi de adı ve anahtarı eşleşme anahtarlarından türetilen aynı Cloudflare oda rölesinde buluşur. Üstünde her zamanki şifreli Nabız kanalı çalışır; durum, bildirim, arama, AI ve Aktar uzaktan da çalışır. Röle içeriği göremez. **Ayarlar → Uzaktan erişim** ile kapatılır (varsayılan açık). Protokol: `docs/protokol.md` bölüm 17.
- **Günlük kolaylıklar:** ortak pano (metin ve resim; parola yöneticisi içerikleri asla gönderilmez), linki öbür cihazda aç (Mac'te Hizmetler menüsü "Telefonda aç", panelde link alanı), ekran görüntülerini otomatik karşıya gönder (varsayılan kapalı), **Telefonu bul** (sessiz modda bile tam sesle çalar) ve telefon için medya tuşları ve ses içeren "Şimdi çalıyor" karosu. Hepsinin Ayarlar'da anahtarı var. Protokol: `docs/protokol.md` bölüm 18.
- **Akıllı medya tuşları:** medya hangi cihazda çalıyorsa öbürünün ses, oynat ve ileri / geri tuşları onu yönetir. İkisi de çalıyorsa tuşlar kendi cihazında kalır; Mac'te Option basılıyken hep yereldir. Mac için Erişilebilirlik izni, telefonda çalanı görmek için bildirim erişimi gerekir. Mac telefona yalnız "çalıyor" bilgisini ve ses düzeyini yollar, ne dinlediğini yollamaz. Ayarlardan kapatılabilir.
- **Uyarılar:** pil, şarj, depolama, CPU, bellek, ısınma ve bağlantı için cihaz başına eşik.

Uydurma değer yoktur: okunamayan her şey `--` görünür. Android 8 ve sonrası CPU kullanımını vermediği için telefonda CPU karosu yoktur.

### Kurulum adımları

**1. Mac**

1. Terminal'e şu komutu yapıştır:
   ```bash
   curl -fsSL https://raw.githubusercontent.com/serdarabdulkadir/nabiz/main/scripts/install-mac.sh | bash
   ```
   Komut son sürümü indirir, `Nabiz-mac.zip.sha256` ile SHA-256'yı ve `codesign --verify --deep --strict` ile imzayı (Team ID `2D7AB2FL8C`; ad-hoc imzada uyarı) doğrular, `Nabız.app`'i `/Applications` klasörüne koyar ve açar. Doğrulama geçmezse kurulum durur.
   Yayın yapan için: `mac/scripts/paketle.sh --zip` zip ile birlikte `.sha256` dosyasını `dist/` altına üretir; ikisi de sürüme eklenmelidir.
2. Menü çubuğunda Nabız simgesi çıkar. Tıklayınca panel açılır.
3. macOS **Yerel Ağ** ve **Bildirimler** izni sorduğunda izin ver.

> Uygulama notarize edilmediği için komut indirme karantinasını kaldırır. Elle kurmak istersen [Releases](https://github.com/serdarabdulkadir/nabiz/releases/latest) sayfasından zip'i indir, uygulamayı Uygulamalar klasörüne taşı ve ilk açılışta sağ tık → *Aç* de.

**Windows bilgisayar (10 ve 11, 64 bit, deneme sürümü)**

1. [`Nabiz-windows.exe`](https://github.com/serdarabdulkadir/nabiz/releases/latest/download/Nabiz-windows.exe) dosyasını indirip aç. Yönetici izni istemez.
2. Dosya henüz imzalı olmadığı için SmartScreen uyarabilir: *Ek bilgi → Yine de çalıştır*.
3. Windows Güvenlik Duvarı sorarsa **özel ağlara** izin ver; yoksa telefon bilgisayarı bulamaz.

İlk Windows sürümü cihaz durumunu gösterir; telefonla dosya, pano ve bağlantı paylaşır. Arama, bildirim, kumanda ve uzak oda henüz yok.

**iPhone / iPad:** Henüz uygulaması yok, kurulacak bir şey de yok. Mac'te Panel → **Aktar** → **Tarayıcıdan bağlan**'a bas, QR kodu iPhone kamerasıyla okut, dosyayı Safari'den gönder.

**2. Telefon**

1. [Son sürümden](https://github.com/serdarabdulkadir/nabiz/releases/latest) `Nabiz.apk` dosyasını indirip aç. "Bilinmeyen uygulamaları yükle" izni sorulursa ver.
2. Nabız'ı aç ve bildirim izni ver (Mac kartı için gerekli).
3. **Xiaomi / HyperOS:** *Otomatik başlatma*yı aç ve pil tasarrufunu *Kısıtlama yok* yap. Yoksa sistem canlı kartı kapatır. Uygulama iki ayara da yönlendirir.

**3. Eşleşme**

1. İki cihaz aynı Wi‑Fi'da (ya da aynı hotspot'ta) olsun.
2. Telefon Mac'i kendisi bulur. İki ekranda **6 haneli kod** çıkar.
3. Kodlar aynıysa ikisinde de **Onayla**'ya bas. Eşleşme hatırlanır; sonraki seferlerde kendiliğinden bağlanır.

**4. Aramalar ve bildirimler** *(isteğe bağlı)*

Telefonda **Ayarlar → Mac ile paylaş** bölümünü aç. Buradaki her şey **varsayılan olarak kapalıdır**; yalnız istediğini aç.

| Anahtar | Mac ne görür | Android ne ister |
|---|---|---|
| **Bildirimler** | Bildirimler; yanıtla, kapat, tümünü kapat | *Bildirim erişimi* (sistem sayfası açılır, Nabız'ı etkinleştir) |
| **Aramaları yönet** | Gelen ve süren arama; yanıtla, reddet, bitir, ara | Telefon, arama yanıtlama, arama yapma, arama kaydı (Android 9+'ta arayanın numarası için gerekli) |
| **Kişiler** | Kişi adları ve numaraları | Kişiler |
| **Arama geçmişi** | Son ve cevapsız aramalar | Arama kaydı |

> **Xiaomi / HyperOS:** *Bildirim erişimi* gri ve "Kısıtlı ayar" diyorsa *Ayarlar → Uygulamalar → Nabız*'a gir, sağ üstte **⋮ → Kısıtlı ayarlara izin ver**'e bas ve tekrar dene.

Mac panelinde yalnız açtığın özelliğin karosu görünür. *Telefon bildirimleri* ve *Telefon aramaları* karolarını Mac'te **Ayarlar → Modüller**'den gizleyebilir, macOS bildirimlerini ya da arama baloncuğunu **Ayarlar → Telefon**'dan kapatabilirsin.

**5. Evden uzakta** *(isteğe bağlı)*

İki cihazı aynı [Tailscale](https://tailscale.com) ağına al ve telefonda **Ayarlar → Uzak adres** alanına Mac'in Tailscale adresini yaz. Mac kendi adresini Ayarlar'da gösterir. İlk eşleşme yine yalnız yerel ağda yapılır.

### Sistem nasıl çalışır

1. **Bulma:** Mac, Bonjour ile `_nabiz._tcp` servisini `47821` portunda duyurur. Telefon aynı ağda onu bulur ve bağlanır. Mac sunucu, telefon istemcidir.
2. **Eşleşme:** her cihazın kalıcı bir P‑256 anahtarı vardır. İlk bağlantıda iki taraf ECDH + HKDF‑SHA256 ile aynı oturum anahtarlarını türetir ve bunlardan 6 haneli kodu üretir. Araya giren biri farklı kod üreteceği için kodları karşılaştırmak bu saldırıyı önler. Onaydan sonra iki taraf da karşının açık anahtarını sabitler.
3. **Mesajlar:** her mesaj küçük bir JSON nesnesidir ve AES‑256‑GCM ile şifrelenir. Sayaç sayesinde tekrar gönderilen paket reddedilir. Durum bilgisi ekran açıkken 2 sn'de, kapalıyken 10 sn'de bir gider.
4. **Aramalar:** telefon arama durumunu dinler ve Mac'e bildirir. Mac *yanıtla / reddet / bitir / ara* dediğinde telefon bunu Android'in `TelecomManager` servisiyle yapar.
5. **Bildirimler:** `NotificationListenerService` yeni ve kapanan bildirimleri Mac'e iletir. Süren, medya, arama ve Nabız'ın kendi bildirimleri gönderilmez. *Yanıtla*, bildirimin kendi yanıt eylemini kullanır; bildirim panelinden yanıt vermekle aynıdır.

Protokolün tamamı: [`docs/protokol.md`](docs/protokol.md).

### Gizlilik

- Sunucu, hesap ve analitik yok. Veri yalnız eşleşmiş iki cihazın arasında, şifreli gider.
- Aramalar, kişiler, arama geçmişi ve bildirimler **varsayılan kapalıdır**. Her biri ayrı anahtar ve Android izni ister.
- Mac telefon verisini **yalnız bellekte** tutar. Bağlantı kopunca ya da anahtarı kapatınca silinir. (macOS, gösterdiği bildirimleri her uygulamada olduğu gibi kendi Bildirim Merkezi'nde tutar.)
- Mac kilitliyken ya da ekranı kapalıyken bildirimde yalnız uygulama adı görünür, mesaj içeriği görünmez.
- Arama sesi telefonda ya da kulaklıkta kalır. Nabız sesi kaydetmez ve aktarmaz.

### Sorun giderme

| Sorun | Çözüm |
|---|---|
| Telefon Mac'i bulamıyor | Aynı Wi‑Fi'da mısınız? Mac'te *Sistem Ayarları → Gizlilik ve Güvenlik → Yerel Ağ → Nabız* açık olmalı. Misafir ve ofis ağları cihazlar arası trafiği engelleyebilir; telefon hotspot'u çalışır. |
| "Eşleşme anahtarı değişti" | Bir taraf yeniden kurulmuş. İki cihazda da Ayarlar'dan eşleşmeyi kaldırıp yeniden eşle. |
| Xiaomi'de canlı kart kayboluyor | Otomatik başlatma açık, pil *Kısıtlama yok* olsun ve Nabız'ı son uygulamalar ekranında kilitle. |
| Mac'e bildirim gelmiyor | Telefonda *Mac ile paylaş → Bildirimler* açık ve *Bildirim erişimi* verilmiş olmalı. Mac'te *Ayarlar → Telefon → Telefon bildirimlerini Mac'te göster* açık ve macOS bildirim izni verilmiş olmalı. |
| Aramayı bitir çalışmıyor | Bazı Xiaomi sürümleri başka uygulamanın aramayı bitirmesini kısıtlar. Yanıtla ve reddet genelde çalışır. |
| "Farklı sürüm" uyarısı | İki uygulamayı da aynı sürüme güncelle. |

Geliştirici: **Abdulkadir Serdar**. Arayüz şimdilik yalnız Türkçe; İngilizce arayüz planlanıyor.

Kaynaktan derleme, sürüm numarası ve imza anahtarı yedeği için yukarıdaki İngilizce bölüme bak. Lisans: MIT.
