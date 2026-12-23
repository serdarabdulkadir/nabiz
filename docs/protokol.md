# Mac <-> Android kanali (Nabiz, v1)

Swift (Mac) ve Kotlin (Android) tarafinin birebir uygulayacagi TEK KAYNAK.
ORBIO'nun (`~/Library/bt-ekosistem/docs/telefon-kanali.md`) cihazda calistigi dogrulanmis kanalidir; bolum 2-6 ve 8 oradan aynen alindi.
Kripto sabitleri (`"BTEKO1"`, `"btekosistem/v1"`) bilerek DEGISTIRILMEDI: bolum 8'deki test vektorleri gecerli kalsin diye. Servis tipi farkli oldugu icin iki uygulama karismaz.
Referans kod (yalniz okunur, sadelestirerek tasinabilir): Swift `~/Library/bt-ekosistem/Sources/EkosistemCore/Peer{Session,Crypto,Framing,Message}.swift`, Kotlin `~/Library/bt-ekosistem/Android/app/src/main/kotlin/com/btekosistem/android/peer/Peer{Session,Crypto,Framing,Json,Message,Store}.kt`, `MacDiscovery.kt`, `ReconnectBackoff.kt`.

## 1. Roller ve kesif

- **Mac = sunucu** (`rol: "mac"`): TCP'de dinler, Bonjour ile yayin yapar. **Telefon = istemci** (`rol: "telefon"`): kesfeder, baglanir.
- Coklu cihaz (bolum 26): bir cihaz birden cok esle eslesebilir; roller ayni kalir, anlami genisler. Asagidaki "tek telefon" kurallari yalniz eski (tek esli) surumler icin gecerlidir.
- Servis tipi: `_nabiz._tcp` (Android NSD: `_nabiz._tcp.`). Port sistemden.
- TXT: `ad`, `surum` (`1`), `id` (kalici rastgele UUID).
- Mac ayni anda tek telefonla oturum tutar. Eslesmis telefon disindan gelen ikinci baglanti reddedilir.
- Mac sabit portta dinler: 47821 (doluysa sistemin verdigi port; Bonjour ikisini de duyurur).
- **Uzak baglanti** (ev disi): Tailscale benzeri ozel ag uzerinden. Telefon ayarinda "Uzak adres" (`host` ya da `host:port`, varsayilan port 47821). Telefon once NSD dener; bulamazsa ve Mac pinliyse uzak adrese baglanir. Ilk eslesme (SAS) YALNIZ yerel agda: pinsiz Mac'e uzak adresten baglanilmaz.
- Bluetooth yedek kanali yok (v1).

## 2. Tasima

TCP. Her cerceve: `uzunluk (4 bayt, big-endian, imzasiz) || yuk`. Yuk uzunlugu 1..1 048 576 bayt; 0 veya fazlasi protokol hatasidir, baglanti kapatilir. TCP akisi parcali gelebilir: alici tam cerceve olana dek tamponlar.

- El sikisma cerceveleri (bolum 3) duz JSON'dur.
- El sikismadan sonra her cerceve yuku bolum 5'teki sifreli pakettir.

## 3. El sikisma (duz metin)

Baglanti kurulunca iki taraf da hemen birer `hs` cercevesi gonderir (UTF-8 JSON):

```json
{"t":"hs","v":1,"rol":"mac","pub":"<base64>","nonce":"<base64>","ad":"MacBook"}
```

- `v`: protokol surumu (1). Farkliysa kapat.
- `rol`: `mac` veya `telefon`. Iki taraf ayni rolde ise kapat.
- `pub`: uzun omurlu P-256 acik anahtar, **X9.63 sikistirilmamis nokta, 65 bayt** (`04 || X(32) || Y(32)`), standart base64 (dolgulu).
- `nonce`: 16 rastgele bayt, standart base64.
- `ad`: gorunen ad.
- Alinan `hs` gecersizse (JSON, uzunluklar, gecersiz egri noktasi) kapat.

## 4. Anahtar turetme

Her cihazin kalici bir P-256 kimlik anahtari vardir (Mac: `~/Library/Application Support/Nabiz/` altinda 0600 dosya, Keychain KULLANILMAZ [ORBIO'da donma yapti]; Android: Keystore ile sarili sifreli depo; ham ozel anahtar 32 bayt). Oturum anahtari bu kimlik anahtarlariyla ECDH'dan turetilir (ileri gizlilik yok; nonce'lar her oturumu ayirir).

1. `secret` = ECDH(kendi ozel, karsi acik) -> **32 bayt x koordinati** (CryptoKit `sharedSecretFromKeyAgreement`; Android `KeyAgreement("ECDH").generateSecret()`).
2. `transcript` = `"BTEKO1"` (ASCII, 6 bayt) `|| macPub(65) || telefonPub(65) || macNonce(16) || telefonNonce(16)` (Mac ve telefon sirasi sabit, kimin gonderdigine gore degil role gore).
3. `salt` = SHA-256(`transcript`) (32 bayt).
4. `okm` = HKDF-SHA256(ikm = `secret`, salt = `salt`, info = `"btekosistem/v1"` ASCII, L = 68).
5. Bolme: `okm[0..32)` = mac->telefon AES anahtari; `okm[32..64)` = telefon->mac AES anahtari; `okm[64..68)` = SAS ham degeri.
6. **SAS** = `uint32_big_endian(okm[64..68)) mod 1 000 000`, 6 haneye soldan `0` ile doldurulmus ondalik metin.

Android'de HKDF elle (RFC 5869) yapilir: `PRK = HMAC-SHA256(key=salt, msg=ikm)`; `T(i) = HMAC-SHA256(key=PRK, msg=T(i-1) || info || i)` (i tek bayt, 1'den; T(0) bos); `okm` = T(1)||T(2)||T(3) ilk 68 bayt.

## 5. Sifreli paket

AES-256-GCM. Her yonun kendi anahtari ve sayaci vardir (mac gonderirken `mac->telefon` anahtari, telefon gonderirken `telefon->mac`).

- Gonderen sayac 1'den baslar, her pakette 1 artar (uint64).
- `sayac8` = sayac, 8 bayt big-endian. `nonce` (12 bayt) = `00 00 00 00 || sayac8`. AAD = `sayac8`. Etiket 16 bayt.
- Paket = `sayac8 || sifreliMetin || etiket(16)`; en az 24 bayt. Bu paket cerceve yukudur.
- Alici: once sayaci okur; **sayac <= son kabul edilen sayac ise tekrardir, reddedilir**. Etiket dogrulanirsa son sayaci ilerletir. Dogrulanamayan paket sayaci ilerletmez.
- Etiket dogrulama hatasi, tekrar, kisa paket: **olumcul**, baglanti kapatilir.
- Yazilan acik metin: tek bir JSON mesaji (bolum 7).

## 6. Eslesme (ilk baglanti) ve pin

- Karsi tarafin acik anahtari daha once **sabitlenmemisse** (ilk eslesme): anahtarlar turetilir, iki ekranda ayni 6 haneli SAS gosterilir, kullanici ikisinde de ayni oldugunu onaylar (MITM korumasi: araya giren iki tarafla farkli anahtar kullanacagindan kodlar farkli cikar). Red olursa baglanti kapatilir.
- Onayda: uygulama karsi `pub` degerini kalici saklar (pin: Mac `~/Library/Application Support/Nabiz/` altinda 0600 dosya, telefon sifreli depo / Keystore ile sarili) ve her taraf sifreli `hello` mesajini gonderir. SAS onaylanmadan gelen sifreli mesajlar bekletilir; onaydan sonra islenir, red halinde atilir.
- Anahtar **sabitlenmisse**: `hs.pub` sabitlenen anahtara esit olmali, degilse baglanti kapatilir (kullaniciya "eslesme anahtari degisti" uyarisi; yalniz kullanici eslesmeyi silip yeniden eslestirerek asilabilir). Sabitlenmis anahtarda SAS gosterilmez; oturum dogrudan kurulur. Anahtar sahipligi kanitini, ilk sifreli mesajin dogrulanmasi verir (ozel anahtari olmayan dogru anahtari turetemez).
- Eslemeyi silmek: iki taraf da pini siler.

## 7. Mesajlar

Her mesaj tek JSON nesnesi, UTF-8: `{"t":"<tip>","id":n,...}`. `id` istege bagli; yanit istegin `id`sini tasir. Bilinmeyen ek alanlar yok sayilir. Bozuk JSON olumcul; bilinmeyen `t` olumcul degil, `error` {kod:"bilinmeyen_tip"} ile yanitlanir. `null` alan yazilmaz.

| `t` | Yon | Alanlar |
|---|---|---|
| `hello` | iki yon | `ad`, `surum` (uygulama), `protokol` (1), `cihazId`, `platform` (`mac`/`android`), `model` (opsiyonel, or. "MacBook Air (M4)", "Redmi Note 13 Pro") |
| `ping` / `pong` | iki yon | yok |
| `stats` | iki yon | `snap`: asagidaki Snapshot nesnesi |
| `sub` | iki yon | `aralikSn` (tam sayi, 1..60): karsi taraf `stats`i bu siklikta yollasin |
| `cmd` | tel->mac | `eylem`: `yenile` / `kilitle` / `uyut` / `uyandir` (ekrani uyandirir; Mac uyaniksa ve ekran kapaliysa) |
| `mac.state` | mac->tel | `kilitli` (bool), `ekranKapali` (bool), `uykuyaGidiyor` (bool, yalniz uyumadan hemen once true) |
| `cmd.result` | mac->tel | `eylem`, `sonuc`: `tamam` / `kapali` (ayarlardan kapatilmis) / `hata` |
| `error` | iki yon | `kod`, `mesaj` |

**Snapshot** (Swift `NabizCore/Snapshot.swift` ile birebir; Kotlin ayni adlarla). Tum alanlar opsiyonel (okunamayan yazilmaz), `ts` zorunlu:

```
ts: epoch sn (Int)
cpu:     { total: 0-100, cores: [0-100], perfCores?: Int, effCores?: Int }      (Android YAZMAZ; cores sirasi: once effCores adet E, sonra perfCores adet P)
mem:     { used: bayt, total: bayt, pressure?: "normal"|"warn"|"critical" }
disk:    { used: bayt, total: bayt }
battery: { level: 0-100, charging: Bool, health?: %, cycles?: Int, minutes?: dk, temp?: santigrat (Double, Android) }
net:     { up: B/s, down: B/s }
gpu:     0-100        (yalniz Mac)
uptime:  sn
thermal?: "normal"|"warn"|"critical"   (Android PowerManager termal durumu; Mac yazmaz)
sensor?:  { sicaklik?: santigrat (Double, Mac'in en yuksek CPU/GPU/SoC sicakligi), fanRpm?: [Int] (fansiz Mac'te alan yok), gucW?: Double (sistem watt) }   (yalniz Mac yazar; okunamayan alt alan yazilmaz, okuyan taraf yoksa "--" gosterir; 2026-11-27)
```

Kurallar:
- Oturum kurulunca iki taraf `hello`, ardindan `sub` (kendi istedigi aralik) ve hemen bir `stats` gonderir.
- Varsayilan aralik: telefon ekrani acik ya da Mac paneli acikken 2 sn; aksi halde 10 sn. Kosul degisince yeni `sub` yollanir.
- `cmd` eylemleri Mac Ayarlar'da tek anahtarla (varsayilan ACIK: yenile; KAPALI: kilitle, uyut) kapatilabilir; kapaliysa `cmd.result` `kapali`.
- `mac.state`: oturum kurulunca bir kez, sonra her degisimde. Mac kilit durumunu `com.apple.screenIsLocked` / `screenIsUnlocked` dagitik bildirimlerinden, ekrani `NSWorkspace.screensDidSleep/WakeNotification`dan, uykuyu `willSleepNotification`dan okur; uyumadan once `uykuyaGidiyor:true` gonderir (bildirim gec kalabilir, telefon ayrica baglanti kopunca "son gorulme" gosterir). `cmd uyut` gelince Mac `pmset sleepnow` ONCESI `uykuyaGidiyor:true` yollar, sonra `cmd.result`. Acilista ve uyanista kilit `CGSessionCopyCurrentDictionary`, ekran uykusu `CGDisplayIsAsleep` ile yeniden okunur.
- Telefonda butonlar `mac.state`e gore: kilitliyse "Kilitle" pasif; ekran kapaliysa "Uyandir" gorunur; `uykuyaGidiyor` sonrasi kopus "Mac uykuda" olarak gosterilir.
- Kilit acma YOK (macOS ucuncu parti uygulamaya izin vermez; parola saklamak guvensiz).
- `ping` en az 15 sn'de bir; 45 sn mesaj gelmezse oturum olu, telefon yeniden baglanir (geri cekilme: bolum 11, 1/2/5/10/30 sn).
- **Gecikme (2026-11-18):** `ping` artik `id` tasir (gonderene ozel artan sayi); karsi taraf ayni `id` ile `pong` doner. Gonderen, monoton saatle gonderim-yanit farkini **RTT (ms)** olarak olcer; son 5 olcumun ortancasi arayuzde "Gecikme" olarak gosterilir. Oturum kurulunca hemen bir `ping` atilir. `id`siz eski `pong` yok sayilir (olcum yapilmaz). Kablo uzerinde yeni alan yok, eski surumlerle uyumlu.
- **Surum uyumsuzlugu (2026-11-18):** `hs.v` farkliysa baglanti yine kapatilir ama once iki taraf da kullaniciya acik bir neden gosterir: Mac "Telefondaki Nabiz farkli protokol surumunde (v{X}). Iki uygulamayi da guncelleyin."; Android `LinkReason.VERSION` -> "Mac'teki Nabiz farkli surumde (v{X}). Iki uygulamayi da guncelleyin." Bu durumda telefon hizli yeniden deneme dongusune girmez (en uzun geri cekilme). `hello.protokol` da `hs.v` ile karsilastirilir.
- **Ortak ornekler:** `docs/fixtures/messages.json` (mesajlar) ve `docs/fixtures/vectors.json` (bolum 8). Iki platformun testleri bu dosyalari OKUR; bu dosyalar ile bu belge tek kaynaktir.

## 8. Test vektorleri

Iki platform bu degerleri uretebildigini dogrulamalidir. Hex kucuk harf.

**HKDF (RFC 5869 test 1):** ikm = `0b` x22, salt = `00..0c`, info = `f0..f9`, L=42 ->
`3cb25f25faacd57a90434f64d0362f2a2d2d0a90cf1a5a4c5db02d56ecc4c5bf34007208d5b887185865`

**Anahtar turetme (sabit girdiler):**

- mac ozel anahtari (ham 32 bayt): `01 02 .. 20` (1'den 32'ye)
- telefon ozel anahtari: `21 22 .. 40` (33'ten 64'e)
- macNonce: `a0 a1 .. af`; telefonNonce: `b0 b1 .. bf`
- macPub: `04515c3d6eb9e396b904d3feca7f54fdcd0cc1e997bf375dca515ad0a6c3b4035f4536be3a50f318fbf9a5475902a221502bef0d57e08c53b2cc0a56f17d9f9354`
- telefonPub: `041f140146bfb1b251f84f4ddbe0d4cdcfd77afd984a9520e35794021f8312bb9eec995a08b1fa7704df3dcc0b50a9665263fb7711f95f9f8a449c5096e47c892b`
- ECDH secret: `4fe243908f378aa1c2a69538822e6ed908c3225d8692575507c649901245150a`
- salt (transcript SHA-256): `ba69f2c2355561d031c3e7fe8c06b0c274daab2afb207059ab9334abd561879a`
- mac->telefon anahtari: `3e7994371738fd367f8393c81893a0371df27a71ed52fdd4142ec49917eccef0`
- telefon->mac anahtari: `cbe20cf9b684bdb2a428ae219e708ce69a45856684940b59a7a0165e3df6aaf8`
- SAS: `538801`

(Not: 1..32 ve 33..64 ham degerleri gecerli P-256 skalerleridir. Android'de ham skalerden anahtar uretmek icin `ECPrivateKeySpec(BigInteger(1, bytes), secp256r1)` kullanin; X9.63 acik anahtari `04 || X || Y` olarak 32 bayta sola sifir doldurarak seri hale getirin.)

**AES-256-GCM:** anahtar = `00 01 .. 1f`, sayac = 1, acik metin = `{"id":1,"t":"ping"}` (UTF-8, 19 bayt) -> paket:
`00000000000000016ef4d69866ce01322c5a7303ced6539972bd6149d15d86aae12692f305fb8fdc1a15c0`
(8 bayt sayac + 19 bayt sifreli metin + 16 bayt etiket.)

**Cerceve:** yuk `01 02 03` -> `00 00 00 03 01 02 03`.

**JSON ornekleri** (alan sirasi onemsiz, referans kodlayici anahtarlari siralar):
`{"id":2,"numara":"555","t":"call.dial"}`, `{"durum":"bosta","t":"call.state"}`,
`{"aramaGecmisi":false,"cagriYonetimi":false,"kisiler":false,"t":"perm.state"}`.

## 9. Uygulama notlari

- Swift: aga bagli olmayan `PeerSession` durum makinesi + `PeerCrypto`/`PeerCipher`/`PeerFrameBuffer`/`PeerCodec` NabizCore'da (birim testli, bolum 8 vektorleri). Ag kabugu (NWListener + Bonjour) Nabiz hedefinde.
- Kotlin: ayni durum makinesi bire bir, ayni vektorlerle JVM testi.
- Zaman asimi: el sikisma 10 sn, SAS onayi 60 sn.

## 10. Telefon: aramalar, kisiler, bildirimler (2026-11-19)

Arama ve kisi mesajlari ORBIO'dan (`~/Library/bt-ekosistem/docs/telefon-kanali.md` bolum 7 + `docs/kisiler-protokolu.md`) **aynen** alindi; bildirim mesajlari yeni (ORBIO'da yalniz Figma M7 tasarimi var). Protokol surumu 1 kalir: eski surum bilinmeyen `t` icin `error` {kod:"bilinmeyen_tip"} doner, olumcul degil.

**Izinler** (telefonda Ayarlar > "Mac ile paylas" anahtarlari, **hepsi varsayilan KAPALI**): `bildirimler` (Bildirim erisimi, sistem ayari), `cagriYonetimi` (READ_PHONE_STATE + ANSWER_PHONE_CALLS + CALL_PHONE), `kisiler` (READ_CONTACTS), `aramaGecmisi` (READ_CALL_LOG). Anahtar acik VE sistem izni verilmisse `true`. Izin yokken gelen istek islenmez; ayni `id` ile `error` {kod:"izin_yok", mesaj:"<izin anahtari>"}. Mac izni kapali ozelligi gostermez. Mac bu verileri diske YAZMAZ; kopunca ve izin kapaninca bellekten siler.

| `t` | Yon | Alanlar |
|---|---|---|
| `perm.state` | tel->mac | `bildirimler`, `cagriYonetimi`, `kisiler`, `aramaGecmisi` (bool) |
| `call.state` | tel->mac | `durum`: `bosta`/`caliyor`/`acik`/`araniyor`; `yon`: `gelen`/`giden` (bostayken yok); `numara?`, `kisiAdi?`, `sureSn?` |
| `call.answer` / `call.reject` / `call.hangup` | mac->tel | yok |
| `call.dial` | mac->tel | `numara` |
| `contacts.sync` | mac->tel | `ofset`, `adet?` (varsayilan 40, en cok 100) |
| `contacts.page` | tel->mac | `ofset`, `toplam`, `son`, `kisiler`: `[{kid, ad, numaralar:[{no, tur: cep/ev/is/diger}], favori, gruplar:[metin], foto?}]` |
| `contacts.changed` | tel->mac | yok |
| `calllog.sync` | mac->tel | `ofset`, `adet?` (varsayilan 100, en cok 200) |
| `calllog.page` | tel->mac | `ofset`, `toplam`, `son`, `kayitlar`: `[{numara, kisiAdi?, yon: gelen/giden/cevapsiz, zaman (epoch sn), sureSn}]` |
| `calllog.changed` | tel->mac | yok |
| `notif.list` | tel->mac | `bildirimler`: `[Bildirim]` (tum guncel liste, en yeni once, en cok 50) |
| `notif.posted` | tel->mac | `bildirim`: `Bildirim` (yeni ya da guncellenen; ayni `anahtar` yerini alir) |
| `notif.removed` | tel->mac | `anahtar` |
| `notif.dismiss` | mac->tel | `anahtar` (telefonda kapatir; sonra telefon `notif.removed` yollar) |
| `notif.clear` | mac->tel | yok (kapatilabilir tum bildirimleri kapatir) |
| `notif.reply` | mac->tel | `anahtar`, `metin` (bildirimin RemoteInput yanit eylemiyle gonderilir) |
| `notif.result` | tel->mac | `anahtar`, `sonuc`: `tamam`/`bulunamadi`/`desteklenmiyor`/`hata` (yalniz `notif.reply` icin, istek `id`siyle) |

**Bildirim** nesnesi: `anahtar` (StatusBarNotification.key), `paket`, `uygulama` (gorunen ad), `baslik?`, `metin?`, `zaman` (epoch sn), `yanitlanabilir` (bool), `kapatilabilir` (bool), `ikon?` (uygulama ikonu, en cok 64 px PNG, standart base64, en cok 6 KB; Mac pakete gore onbellekte tutar, telefon ayni paketi oturumda bir kez ikonlu yollayabilir).

Kurallar:
- Oturum kurulunca telefon `hello`dan sonra `perm.state`, `call.state` (bosta degilse) ve `bildirimler` acikse `notif.list` yollar. Izin degisince `perm.state` (ve bildirim acildiysa `notif.list`) yeniden.
- Telefon su bildirimleri YOLLAMAZ: kendi paketi, `FLAG_ONGOING_EVENT`/`isOngoing`, grup ozeti (`FLAG_GROUP_SUMMARY`), `CATEGORY_CALL` (arama kendi kanalinda), `CATEGORY_TRANSPORT` (medya), baslik ve metni bos olanlar. Metin en cok 400 karakter (kesilir).
- Ayni `anahtar` saniyede 1'den sik `notif.posted` olmaz (son hali gonderilir).
- `call.state` sureSn yalniz `acik`ta; Mac sayaci kendisi yurutur.
- Mac'te gosterilen macOS banner'lari sistemin Bildirim Merkezi'nde kalir (macOS kendi diskine yazar; uygulama yazmaz). Mac kilitli ya da ekran kapaliyken banner yalniz uygulama adini gosterir, icerik yok.
- Sayfa/foto kurallari ORBIO `kisiler-protokolu.md` ile ayni: foto en cok 96 px JPEG 8 KB; yalniz numarali kisiler; Mac sira disi `ofset`i yoksayar, `ofset 0` listeyi sifirlar; son arama en cok 300 kayit.
- Ornekler `docs/fixtures/messages.json` icinde `perm-state`, `call-*`, `contacts-*`, `calllog-*`, `notif-*` adlariyla.

## 11. Hizli baglanti (2026-11-19)

Sorun: ilk baglanti yavas (saniyeler), RTT ~500 ms (ping 3 ms iken), telefon hotspot'unda NSD Mac'i bulamiyor, kopus sonrasi takilma.

- **TCP_NODELAY zorunlu** (iki taraf): Android `Socket.tcpNoDelay = true`; Mac `NWProtocolTCP.Options().noDelay = true` (listener parametreleri). Her cerceve tek `write`/`send` ile gider (uzunluk + yuk birlesik).
- **Son adres:** telefon, basarili oturum kuran Mac'in `host:port`unu pinle birlikte saklar. Aramaya baslarken ONCE bunu dener (baglanti zaman asimi 1,5 sn), paralelde NSD ve UDP kesif calisir; ilk dogru sonuc kazanir.
- **UDP kesif** (NSD'ye ek; hotspot ve multicast kisitli aglar icin): Mac UDP `47822`de dinler. Telefon, ayakta olan her IPv4 arayuzunun yonlendirilmis yayin adresine (or. `10.171.49.255`) ve `255.255.255.255`e `{"t":"kesif","v":1}` yollar: ilk 5 sn saniyede bir, sonra arama surdukce 10 sn'de bir. Mac gonderene unicast yanit: `{"t":"kesif.yanit","v":1,"id":"<cihazId>","ad":"<ad>","port":<tcp portu>}`. Duz metin (Bonjour TXT ile ayni bilgi). Gecersiz/bilinmeyen paket yok sayilir. Mac UDP portu acamazsa yalniz NSD kalir.
- **Bulunan Mac listesi:** telefon NSD + UDP + son adres sonuclarini `id` ile birlestirir (kaynak ve son gorulme zamaniyla); kesif yeniden baslasa da liste silinmez, 60 sn gorulmeyen dusurulur.
- **Mac tek oturum kurali** (bolum 26'da es basina oturuma genisler; ayni esin eski oturumu dusurulur): yeni baglanti eski oturumu hemen DUSURMEZ. Yeni baglanti el sikismaya alinir (en cok 1 aday); `hs.pub` sabitlenmis telefon anahtarina esitse (ya da hic eslesme yoksa ve SAS onaylanirsa) eski oturum kapatilir, aday aktif olur. Aday 10 sn icinde dogrulanmazsa kapatilir. Reddedilen baglanti HEMEN kapatilir (beklemede birakilmaz).
- **Yeniden deneme:** geri cekilme 1/2/5/10/30 sn; ag degisince (ConnectivityManager / hotspot istemcisi degisimi) geri cekilme sifirlanir ve hemen denenir.

## 12. AI limitleri (2026-11-19)

Kaynak: Bahadir Nuroglu'nun AI Limit Tracker'i (MIT, izinli; `~/Downloads/ai_limit_tracker-main`, YALNIZ OKUNUR). Veri Mac'te okunur (Claude: Claude Code oturumu / claude.ai web oturumu; Codex: `~/.codex/auth.json`; Cursor: Cursor uygulamasi). Telefon yalniz gosterir. Token'lar Mac'ten CIKMAZ.

| `t` | Yon | Alanlar |
|---|---|---|
| `ai.state` | mac->tel | `saglayicilar`: `[Saglayici]` (bos dizi = AI kapali ya da hicbiri bagli degil) |
| `ai.sync` | tel->mac | `zorla?` (bool, varsayilan false) |

**Saglayici:** `id` (`claude`/`codex`/`cursor`), `hesapId` (hesap basina benzersiz; yerel hesapta saglayici adi, ek hesapta UUID), `hesap?` (kullanicinin verdigi hesap adi; tek hesapta yok), `ad`, `plan?`, `not?` (or. Cursor "$15,60 / $20"), `sorun?` (veri alinamadiysa kisa metin), `guncel?` (son basarili okuma, epoch sn), `limitler`: `[Limit]`.
**Limit:** `id`, `ad` (or. "5 saat", "Haftalik", "Opus"), `yuzde` (0-100 tam sayi), `sifirlanma?` (epoch sn), `genel` (bool: model==nil; on yuzde yalniz genel limitler + %90+ olanlar), `tukenme?` (bu hizla dolmasina kalan sn).

- Mac `ai.state`i oturum kurulunca bir kez ve veri degisince yollar (ilk degisim hemen, art arda degisimler en sik 10 sn'de bir). Mac Ayarlar > AI > "Telefonda goster" (varsayilan ACIK) kapaliysa bos dizi yollar.
- **`ai.sync` (2026-11-26):** telefon AI sekmesini acinca / gorunur kalirken 60 sn'de bir (`zorla` yok), sekmede asagi cekince `zorla:true` yollar. Mac `zorla` yoksa `refreshIfStale()` mantigiyla (veri 60 sn'den eskiyse) yeniler; `zorla:true` ise en cok 15 sn'de bir gercek yenileme yapar (daha sik gelirse mevcut veriyle yanitlar). Yenileme bitince (gerekmediyse hemen) `ai.state` yollar; bu yanit 10 sn kisitina takilmaz ve icerik ayniysa da yollanir. Veri degisince `ai.state` ilk degisimde hemen gider, art arda degisimler 10 sn'de birlestirilir. Eski Mac `error bilinmeyen_tip` doner; telefon sessizce yok sayar.
- Ornekler `docs/fixtures/messages.json` icinde `ai-state`, `ai-state-bos`, `ai-sync`, `ai-sync-zorla`.
- **Coklu hesap:** her hesap `saglayicilar` icinde AYRI bir oge (ayni `id`, farkli `hesapId`). Ek hesaplar web girisiyle eklenir (her hesap ayri `WKWebsiteDataStore(forIdentifier:)` cerez kutusu). Nabiz hicbir aracin OAuth client id'sini KULLANMAZ ve token yenilemez: yerel hesap aracin kendi kaydindan okunur (Claude Code Anahtar Zinciri, `~/.codex/auth.json`, Cursor), oturum duserse "Giris yap" aracin kendi girisini (`claude auth login`, `codex login`) baslatir ya da web girisini acar.

## 13. Aktar: dosya aktarimi (2026-11-26)

AirDrop tarzi Mac <-> Android dosya aktarimi. Kontrol mevcut sifreli kanaldan, veri ayri TCP baglantisindan akar. Protokol surumu 1 kalir (bilinmeyen `t` olumcul degil, bolum 7).

**Kontrol mesajlari** (bolum 5'teki sifreli kanal):

| `t` | Yon | Alanlar |
|---|---|---|
| `aktar.teklif` | iki yon (gonderen) | `aid` (UUID metin), `dosyalar`: `[{fid (0'dan sira), ad, boyut (bayt), tur (MIME), degisme? (epoch sn)}]`, `toplam` (bayt), `port?`, `oto?` (`"ekran"`: otomatik ekran goruntusu, bolum 18.3; `"istek"`: Mac'in `dosya.iste` istegine yanit, bolum 19.1, Mac sormadan kabul eder; `"yedek"`: foto yedekleme, bolum 19.2, alici ayari aciksa sormadan kabul eder) |
| `aktar.yanit` | alici | `aid`, `kabul` (bool), `neden?` (`reddedildi`/`yer_yok`/`kapali`), `port?`, `atla?`: `[fid]` (alicida zaten var, gonderilmez; bolum 19.2) |
| `aktar.iptal` | iki yon | `aid` |
| `aktar.bitti` | alici | `aid`, `sonuc`: `tamam`/`hata`, `hatali?`: `[fid]` |

- Alici Aktar kapaliysa `aktar.yanit` `kabul:false neden:kapali`; yer yetmiyorsa `yer_yok`; kullanici reddederse `reddedildi`.
- Teklif 2 dk icinde yanitlanmazsa gonderen `aktar.iptal` yollar.
- `fid`'ler 0'dan ardisik; `ad` yalniz dosya adi (yol ayiricisi, `..` yok; alici temizler); `tur` bilinmiyorsa `application/octet-stream`.

**Veri baglantisi:** yon ne olursa olsun TELEFON, oturumun kurulu oldugu Mac adresine `47823` portundan baglanir. Port doluysa Mac sistem portu acar ve `aktar.teklif` (Mac gonderiyorsa) ya da `aktar.yanit` (Mac aliciysa) icine `port` koyar; telefon o portu kullanir. TCP_NODELAY KAPALI (toplu yazim), buyuk gonderme tamponu.
- Ilk cerceve duz JSON: `{"t":"aktar.baglan","aid":"..."}`. Mac, `aid` kabul edilmis bir aktarim degilse ya da baglanan aktif oturumun telefonu degilse kapatir.
- **Anahtar:** HKDF-SHA256(ikm = bu oturumun `okm[0..64)` (bolum 4), salt = SHA-256(UTF-8 `aid`), info = `"nabiz/aktar/v1"`, L = 64). `[0..32)` gonderen->alici, `[32..64)` alici->gonderen (gonderen = `aktar.teklif`'i yollayan). Paket bicimi bolum 5 ile ayni (sayac 1'den, nonce, AAD, tekrar reddi); sayaclar bu baglantiya ozel.
- **Cerceve** bolum 2 ile ayni (4 bayt uzunluk, yuk en cok 1 048 576). Sifreli acik metnin ilk bayti tur: `0x01` JSON kontrol, `0x02` veri = `fid(uint16 BE) || ofset(uint64 BE) || bayt` (en cok 512 KiB).
- **Akis:** alici -> gonderen ilk mesaj `{"t":"devam","ofsetler":{"<fid>":n}}` (yarim dosya varsa kaldigi yer; yoksa bos). Gonderen her dosya bitince `{"t":"dosya.son","fid":n,"sha256":"<hex>"}`; alici akisla SHA-256 hesaplar, uymazsa `{"t":"dosya.hata","fid":n}` yollar ve dosyayi bastan ister (gonderen o `fid`'i ofset 0'dan yeniden yollar). Tum dosyalar bitince alici KONTROL kanalindan `aktar.bitti` yollar.
- **Kopma:** yarim dosya `.nabizpart` uzantisiyla kalir; ayni `aid` 10 dk icinde yeniden baglanabilir (`devam` ile surer). 10 dk sonra yarim dosyalar silinir.
- **Dosya BAYT BAYT ayni:** yeniden kodlama, kucultme yok; ad ve `degisme` zamani korunur. Alici ayni ad varsa " (2)" ekler.
- **Test vektoru:** `docs/fixtures/vectors.json` `aktar` bolumu (sabit okm + aid ile turetilen iki anahtar ve bir veri paketi); mesaj ornekleri `messages.json` icinde `aktar-*`. Iki platformun testi bu dosyalari OKUR.


## 14. Tarayici: uygulamasiz cihazla dosya aktarimi (2026-11-26)

Uygulamasi olmayan cihaz (iPhone Safari, Windows/Linux tarayici) Mac ile iki yonlu dosya alisverisi yapar. Mac'te yerel HTTP sunucusu calisir; sayfa ve tum JS Mac'ten gelir (CDN yok, cevrimdisi calisir). Yalniz Mac tarafi yazildi; Android bu kanala katilmaz.

**Oturum:** Panel > Aktar > "Tarayicidan baglan". Mac rastgele 32 bayt anahtar `k` ve oturum kimligi `s` (8 bayt hex) uretir, QR/adres: `http://<Mac LAN IPv4>:<port>/#k=<base64url k>&s=<s>`. Anahtar URL parcasinda oldugu icin sunucuya GITMEZ. Port `47824`, doluysa sistem portu. Oturum son yetkili istekten 15 dk sonra ya da Mac "Baglantiyi kes" diyene dek gecerlidir. Ayarlar > Aktar > "Tarayicidan baglanmaya izin ver" (varsayilan ACIK) kapaliysa sunucu calismaz.

**Izin:** tarayici sayfa acilisinda rastgele `cid` uretir (`sessionStorage`). Mac, bir `cid`'den ilk gecerli `/api/merhaba` istegini gorunce bildirim + panel satiri ile "Bu tarayiciya izin ver?" sorar. Izin verilene dek `/api/gelen` disindaki uclar `403`. Dosya teklifleri HER ZAMAN Mac'te Kabul et / Reddet ister; Ayarlar'daki "izinli tarayicidan gelen dosyalari sormadan kaydet" (varsayilan KAPALI) acikken izinli tarayicinin teklifi dogrudan kabul edilir. `cid`'ler `/api/merhaba` ile kaydolur (asagida); en cok 8 tarayici. Izin `cid`'ye baglidir; her tarayicinin kendi anahtari oldugu icin baska tarayicinin `cid`'si ile istek atilamaz.

**Anahtarlar** (tarayicida `crypto.subtle` yok: SHA-256, HMAC, HKDF, X25519 (RFC 7748, BigInt Montgomery merdiveni), ChaCha20-Poly1305 (RFC 8439) sayfaya gomulu saf JS; Mac CryptoKit). Neden: QR'daki `k` tum tarayicilarda ayni; yalniz `k` ile imza/sifreleme yapilirsa QR'i okutan biri agda baska tarayicinin `cid`'sini gorup onun (izinli) adina istek atabilir ve ayni anahtarla sifrelenen veriyi pasif dinleyip cozebilir. Bu yuzden `k` yalniz el sikismayi yetkilendirir, veri her tarayici icin ayri turetilen anahtarla korunur.
- QR anahtari (yalniz `/api/merhaba` icin): `qenc = HMAC-SHA256(k, "nabiz/tarayici/v1/sifre")`, `qmac = HMAC-SHA256(k, "nabiz/tarayici/v1/imza")`.
- **El sikisma** `POST /api/merhaba`: tarayici ilk acilista X25519 anahtar cifti uretir (`crypto.getRandomValues`; ozel anahtar `sessionStorage`'da, yenilemede ayni cift). Govde `{pub: <base64url 32 bayt>, cid}`, `qenc` ile sifreli, `qmac` ile imzali (asagidaki kimlik basliklari). Mac her tarayici icin yeni X25519 cifti uretir, yanitta `{pub}` doner (`qenc` ile sifreli), ozel anahtarini saklamaz. Ayni `cid` ayni `pub` ile tekrar gelirse ayni yanit; farkli `pub` ile `409` (anahtar degistirilemez). Bu istekte `cid` govdedeki ile basliktaki ayni olmali.
- **Tarayici anahtari:** `okm = HKDF-SHA256(ikm = X25519 ortak sir, salt = k (32 bayt), info = UTF-8 "nabiz/tarayici/v1|" + cid, L = 64)`; `enc = okm[0..32]`, `mac = okm[32..64]`. Mac tarafi `BrowserKeys(shared:master:cid:)`, tarayici `NabizCrypto.tkeys`.
- `/api/merhaba` disindaki TUM uclar (gelen, teklif, parca, bitti, indir) yalniz o `cid`'nin `mac`/`enc` anahtariyla calisir; QR anahtariyla imzali istek `401`, merhaba yapmamis `cid` `401`.

**Kimlik:** her `/api/*` istegi basliklari: `X-Nabiz-Oturum: <s>`, `X-Nabiz-Tarayici: <cid>`, `X-Nabiz-Sayac: <n>` (tamsayi, tarayici basina kesin artan; JS `max(onceki+1, Date.now()*1000)`), `X-Nabiz-Imza: hex(HMAC-SHA256(mac, "<YONTEM>|<ham hedef (yol+sorgu)>|<cid>|<n>"))`; `mac` merhaba'da `qmac`, sonrasinda tarayici `mac`'i. `cid` imzaya dahil. Mac gecersiz imza, bilinmeyen oturum, tekrar eden/cok eski sayac (tekrar korumasi `cid` basina; merhaba icin ayri) ya da suresi dolmus oturumda `401` (govdesiz) doner. Sayfa (`GET /`) kimliksizdir, anahtar icermez.

**Sifreleme:**
- Parca (1 MiB = 1 048 576 bayt acik metin, sonuncu daha kisa): govde = sifreli metin || 16 bayt etiket. `nonce = 00000000 || uint32BE((yon<<31)|fid) || uint32BE(parcaNo)`; `yon` 0 = tarayici->Mac, 1 = Mac->tarayici. `fid` Mac tarafindan oturum boyunca benzersiz atanir (31 bit); anahtar tarayici basina oldugundan nonce tekrari olmaz. Anahtar `enc` = o tarayicinin `enc`'i. `AAD = UTF-8 "c|u|<fid>|<n>"` (yukleme) / `"c|d|<fid>|<n>"` (indirme).
- JSON govdeler (istek ve yanit): `nonce(12, rastgele) || sifreli metin || etiket`, anahtar tarayicinin `enc`'i (merhaba'da `qenc`). AAD istekte `"j|<YONTEM>|<ham hedef>|<n>"`, yanitta `"r|<istek sayaci>"`. Dosya adlari bu yuzden agda acik gitmez. Mac adi ve sayfa HTML'i aciktir.

**Uclar** (yanit JSON'lari yukaridaki gibi sifreli; `durum` degerleri Turkce):

| Uc | Govde | Yanit |
|---|---|---|
| `GET /` | yok | HTML sayfa |
| `POST /api/merhaba` | `{pub, cid}` (`qenc`) | `{pub}` (Mac X25519 genel anahtari; `qenc`) |
| `GET /api/gelen` | yok | `{durum: bekliyor/izinli/reddedildi, mac, dosyalar:[{f, ad, boyut, tur, degisme?, parcalar}]}` (Mac'in bu tarayiciya sundugu dosyalar; sayfa 2 sn'de bir sorar) |
| `POST /api/teklif` | `{dosyalar:[{ad, boyut, tur?, degisme?}]}` (en cok 500) | `{aid, durum}` |
| `GET /api/teklif?aid=` | yok | `{durum: bekliyor/kabul/red/yer_yok/iptal, dosyalar?:[{f, ad, boyut}]}` (Mac kararini sayfa 1 sn'de bir sorar; 2 dk sonra vazgecer) |
| `PUT /api/parca?f=&n=` | sifreli parca (ham bayt) | `{alinan}`; pencere disi ya da tampon dolu `409 {beklenen}` (sayfa kisa bekleyip ayni parcayi yeniden yollar); bozuk/boyut uymaz `400` |
| `POST /api/bitti` | `{f, sha256}` | `{durum: tamam/sha/eksik}`; `sha` ise dosya silinir, ayni `f` bastan yuklenir |
| `GET /api/indir?f=&n=` | yok | sifreli parca (ham bayt); yok `404` |

Yukleme sirasi: teklif -> Mac kabul -> her dosya icin parcalar 0,1,2... (tekrar gonderim zararsiz) -> `bitti`. **Boru hatti (2026-11-30):** sayfa ayni anda en cok 4 parcayi yolda tutar (yukleme ve indirme); sifreleme / cozme Web Worker havuzunda (Worker kurulamazsa ana is parcacigi). Mac, beklenen parcadan (`next`) en cok 7 ileride (`BrowserUpload.reorderWindow` = 8) gelen parcayi dogrulayip bellekte bekletir, eksik parca gelince sirayla yazar; tum tarayicilar icin toplam tampon en cok 32 MiB (`BrowserHub.maxReorderBytes`), dolunca / pencere disinda `409`. Tamponda parca varken `bitti` `eksik` doner. Sayfa ve sunucu ayni Mac'ten geldigi icin surum uyumu sorunu yoktur; sirayla yollayan eski sayfa aynen calisir. Not: ChaCha20-Poly1305 WebCrypto'da yok; `isSecureContext` olsa da saf JS kullanilir. Mac gelen parcayi `.nabizpart`'a yazar; govde en cok 1 MiB + 4 KB. Kayit Ayarlar'daki konuma, ayni ad varsa " (2)", `degisme` (lastModified) uygulanir, SHA-256 dogrulanir (bolum 13 `AktarDosyaYazici`). Indirmede sayfa parcalari cozup `Blob`la birlestirir (cok buyuk dosyada tarayici bellegi sinirlidir, sayfa 800 MB ustunde uyarir; Blob indirmede `degisme` uygulanamaz).

**HTTP:** elle HTTP/1.1, keep-alive, `Content-Length` (chunked yok), tek seri kuyruk. **Testler:** `mac/Tests/NabizCoreTests/BrowserTests.swift` (RFC 8439 vektoru, RFC 7748 5.2 / 6.1 X25519 vektorleri JS + Swift, HKDF tarayici anahtari JS == Swift, baska `cid` anahtariyla / QR anahtariyla veri ucuna istek `401`, JS (JavaScriptCore) == Swift ayni cikti, HTTP ayristirici, HMAC (`cid` dahil) + tekrar korumasi, parca birlestirme, hub uctan uca akis).


## 15. LocalSend uyumu (2026-11-26)

Nabiz, LocalSend protokol v2 (v2.2) ile konusur; telefon (Android) ve Mac ayni davranisi uygular. Nabiz<->Nabiz yolu (bolum 13) ve tarayici yolu (bolum 14) degismez. Ayarlar > Aktar > "LocalSend cihazlariyla paylas" (varsayilan ACIK) kapaliyken UDP ve HTTP kapalidir. PIN yok (`pin` parametresi yok sayilir).

- **Kesif:** UDP coklu yayin `224.0.0.167:53317`; acilista ve 10 sn'de bir `{alias, version "2.0", deviceModel, deviceType, fingerprint, port 53317, protocol, download false, announce true}`. `announce:true` alinca once HTTP `POST /api/localsend/v2/register` ile yanit; olmazsa `announce:false` coklu yayin. Kendi `fingerprint`'imiz yok sayilir; 60 sn gorulmeyen cihaz listeden duser. Mac'te BSD soket (macOS'ta multicast entitlement gerekmez, yerel ag izni sorulabilir).
- **Sunucu:** TCP `53317`, `protocol:"http"` duyurulur; `fingerprint` kalici rastgele 32 hex. Port doluysa (baska bir LocalSend acik) kullaniciya uyari, sunucu calismaz. Ucler: `POST /prepare-upload` (her teklif Mac'te / telefonda Kabul et - Reddet ile sorulur, otomatik kabul yok; 200 `{sessionId, files:{fid:token}}`, 204 dosya yok, 400 bozuk, 403 reddedildi, 409 baska oturum, 500 yer yok), `POST /upload?sessionId&fileId&token` (HAM govde, bellekte biriktirilmeden `.nabizpart`'a akisla; `sha256` varsa dogrulanir, uyusmazsa 422; Content-Length boyutla ayni degilse 400; token / IP yanlissa 403; ayni dosya zaten aliniyorsa 409; `Transfer-Encoding: chunked` desteklenir), `POST /cancel?sessionId`, `GET /info`, `POST /register`. Ayni anda tek oturum (409); hareketsiz oturum 5 dk sonra yarida kalmis sayilir. `metadata.modified` (ISO-8601) degisme tarihi olarak uygulanir. Ayni ad varsa " (2)".
- **Istemci:** LocalSend cihazlari cihaz sirasinda "LocalSend" alt yazisiyla gorunur (glif `deviceType`'a gore). `prepare-upload` sonra dosya basina HAM govdeli `upload`, en cok 3 paralel (Mac: `URLSession` `uploadTask(fromFile:)`, Android: `HttpURLConnection` sabit uzunluklu akis). Hedef `https` ise kendinden imzali sertifika kabul edilir ama yaprak sertifikanin DER SHA-256 degeri (hex) duyurulan `fingerprint` ile esit olmalidir; eslesmezse baglanilmaz. Hedef `http` ise sifresiz.
- **Sifreleme (2026-11-26, 0.9):** Nabiz cihaz basina kalici kendinden imzali sertifika uretir (Mac: `/usr/bin/openssl` + PKCS#12, `SecPKCS12Import`, Keychain yok; Android: elle DER X.509, EC P-256, PKCS12 uygulama ici) ve `protocol:"https"` duyurur; `fingerprint` = sertifika DER SHA-256 (hex). Tek port 53317: ilk bayt `0x16` ise TLS (yalniz 127.0.0.1'deki ic TLS dinleyicisine koprulenir), degilse duz HTTP (eski/sifresiz istemciler). "Yalniz sifreli baglanti kabul et" (varsayilan KAPALI) acikken duz HTTP istekleri 403. Sertifika uretilemezse `http`ye dusulur ve arayuzde uyari. Sifresiz hedefler arayuzde "LocalSend · sifresiz". Nabiz<->Nabiz ve tarayici yolu ayrica sifreli. PIN yok; gelen her teklif sorulur.
- **Cift avatar onleme:** bilgi JSON'una bilinmeyen ek alan `"nabizId"` (kalici Nabiz cihazId'si, `hello.cihazId` ile ayni) yazilir ve okunur (resmi LocalSend yok sayar). Aktif Nabiz oturumundaki esin `nabizId`'sine sahip LocalSend girdisi cihaz sirasinda gizlenir; `nabizId` yoksa IP ve alias ayniysa gizlenir; oturum yoksa gorunur kalir.
- **Testler:** `mac/Tests/NabizCoreTests/LocalSendTests.swift` (JSON ornekleri Android `LocalSendTest.kt` ile ayni, sunucu dallari 204/403/409/422, parmak izi, chunked, port bekleme).

**Aktar port hazirligi (2026-11-26):** Mac, bolum 13'teki `port` alanini yazmadan once dinleyici portunun hazir olmasini en cok 2 sn bekler; hazir degilse teklif / kabul gonderilmez ve kayit "Hazir degil, tekrar dene" hatasiyla biter.



## 16. Bulut oda (Cloudflare) (2026-11-26)

Bolum 14'teki yerel tarayici yolu yalniz ayni agda calisir. Uygulamasiz cihaz baska agdayken (mobil veri, baska Wi-Fi) Mac ile ucretsiz Cloudflare Workers sitesi (`web/`) uzerinden bulusur. Site hicbir seyi saklamaz; iki uc arasinda canli bayt aktarir. Icerik uctan uca sifrelidir. Panel > Aktar > "Tarayicidan baglan" QR'i varsayilan olarak bu adresi gosterir; yerel adres "Ayni Wi-Fi'da" secenegiyle yedek kalir. Ayni Ayarlar anahtarlari gecerlidir (`browser.on`, `browser.autoAccept`). Site adresi `BulutOda.varsayilanSite` (Mac, `BrowserModel.swift`), `defaults` anahtari `bulut.site` ile degistirilebilir.

**Adres:** `https://<site>/#o=<odaId>&k=<base64url 32 bayt>`. Mac her oturumda yeni `odaId` (16 rastgele bayt, 22 karakter base64url), `k` (32 bayt) ve `hostToken` (32 bayt) uretir. `k` URL parcasinda oldugu icin siteye GITMEZ; sayfa onu `sessionStorage`'a alip adres cubugundan siler.

**Uclar (Worker):**
- `GET /` statik sayfa (`web/public/index.html`, tek dosya; Workers Static Assets).
- `GET /ws/<odaId>?r=h&t=<hostToken>`: Mac (host) WebSocket. `GET /ws/<odaId>?r=g`: tarayici (misafir).
- `odaId` 22-64 karakter base64url degilse `400`; `r` gecersizse `400`; host token 22-128 karakter base64url degilse `400`; Upgrade yoksa `426`.
- Oda = Durable Object `Oda` (SQLite tabanli; ucretsiz plan sarti), hibernation API (`ctx.acceptWebSocket`, `webSocketMessage`). Ilk host baglantisi `SHA-256(hostToken)` degerini depolamaya yazar; sonraki host ayni token'i vermezse `403`. Yeni host eski host soketini kapatir (yeniden baglanma). Depolamada yalniz token ozeti, host nesli ve son misafir numarasi vardir. 30 dk bos (bagli soket yok) kalan oda alarmla tamamen silinir.
- Misafir en cok 8 (`429`). Her misafire 1'den artan `uint32` numara verilir.

**Role cercevesi:** misafir -> host ikili mesajin onune `misafirNo (uint32 BE)` eklenir. Host -> misafir ikili mesajin ilk 4 bayti hedef misafir no (`0xFFFFFFFF` = hepsi); oda onu soyup iletir. Ikili mesaj en cok 1 MiB (asarsa soket `1009` ile kapanir). Metin mesajlari yalniz kontrol: odadan `{"t":"katildi","no":n}` (host'a: yeni misafir; misafire: kendi numarasi), `{"t":"ayrildi","no":n}` (host'a), `{"t":"host-var"}` / `{"t":"host-yok"}` (misafire). Host baglaninca oda her bagli misafir icin `katildi` yollar ve misafirlere `host-var` der. Uctan gelen `"ping"` metnine calisma zamani `"pong"` der (DO uyanmaz); Mac 30 sn'de bir ping atar. Host bagli degilken misafirin ikili mesaji dusurulur ve misafire `host-yok` doner.

**El sikisma (misafir basina):** misafir `host-var` alinca duz JSON'u ikili mesaj olarak yollar (ilk bayt `{` = 0x7B; sifreli paketin ilk bayti sayacin yuksek bayti = 0x00, karismaz):
- misafir: `{"t":"merhaba","pub":<base64url 65 bayt P-256 sikistirilmamis>,"mac":<base64url HMAC-SHA256(k, "g" || pub)>}`
- host: `{"t":"merhaba","pub":<host gecici pub>,"mac":<HMAC-SHA256(k, "h" || misafirPub || hostPub)>}`
- Anahtar: `okm = HKDF-SHA256(ikm = ECDH P-256 ortak sir (x, 32 bayt), salt = k, info = "nabiz/oda/v1", L = 64)`; `gh = okm[0..32)` misafir->host, `hg = okm[32..64)` host->misafir (AES-256-GCM).
- Host her merhaba'da yeni gecici anahtar uretir; sayaclar sifirlanir. Misafir anahtar ciftini `sessionStorage`'da tutar (yenilemede ayni `pub`); kimlik `cid = "o-" + hex(SHA-256(pub)[0..8))`, izin bu `cid`'ye baglidir (yeniden baglanan izinli misafir tekrar sorulmaz; yeni sekme yeni `pub` = yeni izin).
- Mac `k`'yi bilmeyen birinin merhaba'sini yok sayar; `k`'yi bilen (QR'i goren) herkes yine Mac'te "Bu tarayiciya izin ver?" onayindan gecer (bolum 14 izin akisi, bildirim + panel satiri).

**Sifreli paket:** `sayac (uint64 BE) || AES-256-GCM(nonce = 4 bayt sifir || sayac, AAD = sayac) || etiket(16)`. Sayac yon basina 1'den kesin artar; alici sonuncudan kucuk / esit sayaci reddeder (tekrar ve geri sayac). Acik metnin ilk bayti tur: `0x01` JSON kontrol, `0x02` parca = `fid (uint32 BE) || ofset (uint64 BE) || bayt` (en cok 512 KiB; bolum 13 bicimine yakin).

**Kontrol mesajlari (sifreli JSON):**

| `t` | Yon | Alanlar |
|---|---|---|
| `selam` | misafir | `ua` (el sikismadan hemen sonra; ad / glif tahmini) |
| `durum` | host | `durum`: `bekliyor`/`izinli`/`reddedildi`, `mac` (Mac adi) |
| `gelen` | host | `dosyalar: [{fid, ad, boyut, tur, degisme?}]` (Mac'in bu misafire sundugu tam liste) |
| `teklif` | misafir | `aid` (misafir uretir), `dosyalar: [{ad, boyut, tur?, degisme? (epoch sn)}]` (en cok 500) |
| `yanit` | host | `aid`, `kabul`, `neden?` (`reddedildi`/`yer_yok`), `fidler: [fid]` (dosya sirasiyla) |
| `dosya.son` | gonderen | `fid` (son parcadan sonra; bos dosyada tek mesaj) |
| `bitti` | host | `fid`, `sonuc`: `tamam`/`hata` (yuklenen dosya kaydedildi mi) |
| `indir` | misafir | `fid` |
| `tamam` | alici | `fid`, `ofset` (akis onayi) |
| `iptal` | iki yon | `aid` (teklif / yukleme) ya da `fid` (indirme) |

Izin verilmeden yalniz `selam` islenir. Teklif her zaman Mac'te Kabul et / Reddet ister (`browser.autoAccept` acikken izinli misafir icin dogrudan kabul). Misafir 2 dk yanit alamazsa `iptal` yollar.

**Akis kontrolu:** alici her 8 MiB'da bir `{t:"tamam",fid,ofset}` yollar; gonderen alicinin son onayindan en cok 16 MiB onde gider. Yuklemede misafir ayrica `WebSocket.bufferedAmount` 8 MiB'i asarken 8 ms aralikla bekler (2026-11-30; eskiden 2 MiB / 250 ms tik, en kotu ~8 MiB/sn) ve role sinirini asip 1008 ile kapanmamak icin kendini saniyede 48 parca / 40 MiB ile sinirlar. Android bulut oda host'u role giden kuyrugu 8 MiB altindayken pompalar (100 ms tik). Indirmede misafir son parcadan sonra `tamam` (ofset = boyut) yollar; Mac aktarimi o zaman bitti sayar. Dosyalar sirayla yuklenir (`bitti` beklenir).

**Butunluk karari:** ayri SHA-256 YOK. Her parca AES-GCM etiketiyle dogrulanir, sayac tekrar / sira bozulmasini, ardisik `ofset` kontrolu bosluk / ust uste yazmayi, `dosya.son`'da tam boyut kontrolu eksik dosyayi yakalar. Tarayicida buyuk dosyanin SHA-256'si (WebCrypto `digest` tek seferlik, artimli yok) bellek ve zaman acisindan agir oldugu icin alinmadi. Mac tarafi yine `AktarDosyaYazici` ile `.nabizpart`'a akisla yazar, ayni ad varsa " (2)", `degisme` tarihini uygular.

**Indirme (tarayici):** "Indir" ile parcalar gelir. 256 MiB ve ustunde, `showSaveFilePicker` varsa (masaustu Chromium) akisla diske; yoksa `Blob`'da birlesir (800 MB ustunde uyari).

**Kopma:** Mac baglantisi koparsa 1/2/5/10 sn geri cekilmeyle yeniden baglanir; oda misafirlere `host-yok` / `host-var` der, misafirler yeniden el sikisir. Yarida kalan aktarimlar iki tarafta "Baglanti koptu" ile biter (devam yok; yarim `.nabizpart` silinir). Oturum, bagli misafir yokken son etkinlikten 15 dk sonra (yerel yolla birlikte) ya da "Baglantiyi kes" ile kapanir.

**Sinirlar (Cloudflare ucretsiz plan, yaklasik; guncel degerler Cloudflare belgelerinde):** gunluk 100 000 Worker istegi; Durable Object istekleri gunluk 100 000 (WebSocket mesajlari 20:1 oranla sayilir), gunluk 13 000 GB-sn sure (hibernation bos odada sure yazmaz), SQLite DO zorunlu. Mesaj basina 1 MiB. 512 KiB parcalarla bu, gunde onlarca GB aktarima yeter.

**Gizlilik:** site / Cloudflare icerigi, dosya adlarini, Mac adini goremez (hepsi sifreli). Gordugu: IP adresleri, oda kimligi, host token (URL'de), mesaj boyutlari ve zamanlari, sayfa acan tarayicinin HTTP basliklari. `k` URL parcasinda oldugu icin sunucuya gitmez. Not: site sayfayi sundugu icin kotu niyetli bir site degisik JS verebilir (her web uygulamasinda oldugu gibi); site kodu acik kaynaktir (`web/`).

**Testler:** `web/test/vektor.json` (sabit P-256 anahtarlari, HMAC, HKDF, iki paket; `node web/test/vektor-uret.mjs` ile sayfa kriptosundan uretilir) = `mac/Tests/NabizCoreTests/BulutOdaTests.swift`. Worker: `cd web && npm test` (role cerceve yardimcilari + sayfa kriptosu, wrangler gerekmez); yerel: `npx wrangler dev` + `node test/oda-dene.mjs` (sayfa, 400/403, iki yonlu role, hepsi, 512 KiB, host-yok, host yeniden baglanma). Swift: el sikisma vektoru, sayac reddi, cerceveler, hub uctan uca (izin, yukleme, 20 MiB indirme penceresi, kopma).

**Bulut oda sağlamlık kuralları (2026-11-26):** AES-GCM çözme hatası, sayaç tekrarı/geri gitmesi ve kısa paket ÖLÜMCÜL: tarayıcı soketi kapatıp yeniden el sıkışır; Mac o misafirin anahtarını ve aktarımlarını siler. Teklif boyutu taşmaya karşı denetlenir (tek dosya en çok 1 TB). Röle hız sınırı: misafir başına saniyede 64 mesaj ve 48 MiB (aşımda 1008), oda başına dakikada 30 katılım (aşımda 429); sayaçlar DO belleğindedir (hibernation sıfırlar). Misafir no 32-bit sarması ya da aktif no çakışması: oda 1013 ile kapanır. Tarayıcıda indirme: dosya kaydetme seçicisi (showSaveFilePicker) varsa her boyutta akışla diske; yoksa en çok 512 MiB Blob, üstü indirilmez ve uyarı gösterilir.


## 17. Uzak oda (2026-11-26)

### 17.1 Amaç
Eşleşmiş Mac ve telefon aynı ağda değilken, ek kurulum olmadan (Tailscale yok, QR yok) bulut oda rölesi (bölüm 16, https://nabiz.nabiz-bulut-oda.workers.dev) üzerinden buluşur. Röle yalnız bayt taşır; üstünde AYNEN mevcut Nabız kanalı çalışır (bölüm 3-7 el sıkışma + şifreli paketler, pin kontrolü dahil). Böylece stats, bildirim, arama, AI, Aktar dahil her özellik uzaktan çalışır.

### 17.2 Oda kimliği (iki tarafta aynı türetilir)
- `ortak` = ECDH(kendi kalıcı özel anahtar, karşının SABİTLENMİŞ açık anahtarı) -> 32 bayt (bölüm 4 adım 1 ile aynı).
- `okm` = HKDF-SHA256(ikm = ortak, salt = SHA-256("nabiz/uzak-oda/v1"), info = macPub(65) || telefonPub(65), L = 64).
- `odaId` = base64url(okm[0..18)) dolgusuz (24 karakter).
- `hostToken` = base64url(okm[18..50)) dolgusuz.
- Yalnız SAS onaylanmış (pinli) eşleşmede türetilir. Eşleşme silinince oda bırakılır.
- Test vektörü: sabit iki P-256 özel anahtarla (bölüm 8'deki vektör anahtarlarını kullan) `odaId` ve `hostToken` -> docs/fixtures/vectors.json `uzakOda` anahtarı. İki platform testi okur.

### 17.3 Roller ve bağlantı
- Mac = host: Ayarlar "Uzaktan erişim" (varsayılan AÇIK) açık ve pinli telefon varken `wss://<site>/ws/<odaId>?r=h&t=<hostToken>` bağlantısını SÜREKLİ açık tutar (30 sn ping, kopunca 1/2/5/10/30 sn geri çekilme, ağ değişince sıfırla).
- Telefon = misafir: `wss://<site>/ws/<odaId>?r=g`. Ne zaman: yerel keşif (NSD + UDP + son adres, bölüm 11) 8 sn içinde oturum kuramazsa VE ağ var ise; ya da Wi-Fi yoksa (mobil veri) hemen. Oda bağlıyken yerel keşif arka planda sürer; yerel oturum kurulursa uzak oturum KAPATILIR (yerel tercih edilir). Telefon da Ayarlar'da "Uzaktan erişim" (AÇIK).
- Bölüm 16 röle çerçevesi: misafir->host mesajın başına DO 4 bayt misafir no ekler; host->misafir ilk 4 bayt hedef no.

### 17.4 Sanal bağlantılar (Mac tarafında misafir no = bir TCP bağlantısı)
- Telefon kontrol kanalı için BİR misafir soketi açar, veri (Aktar) için her aktarımda AYRI bir misafir soketi açar (DO en çok 8 misafir).
- Her misafir soketi bir sanal TCP akışıdır: her WS ikili mesajı = mevcut bölüm 2 çerçevesinin YÜKÜ (4 bayt uzunluk ÖNEKİ YOK; WS mesaj sınırı çerçeve sınırıdır). Yük ≤ 1 048 576.
- Mac, bir misafirden gelen İLK mesaja bakar: düz JSON `{"t":"hs",...}` ise Nabız oturumu (PeerServer'a yeni aday bağlantı olarak verilir, bölüm 11 tek-oturum kuralı aynen; pin zorunlu: pinsiz/yanlış pub -> kapat); `{"t":"aktar.baglan",...}` ise Aktar veri kanalı (bölüm 13 aynen). Başka -> o misafiri yok say.
- Kapatma: Mac bir sanal bağlantıyı kapatmak için o misafire metin değil ikili tek bayt `0x00` gönderemez (yük olur); bunun yerine host->misafir hedefli kontrol: ikili mesaj = hedef no || `0xFF 0x00` (2 bayt) "kapat". Misafir bunu alınca soketi kapatır. Misafir kapatırsa DO `ayrildi` metni host'a gider -> Mac o sanal bağlantıyı kapatır. (Normal Nabız yükü asla 0xFF 0x00 ile başlayan 2 baytlık mesaj olmaz: el sıkışma JSON'dur `{`, şifreli paket ≥ 24 bayt.)
- Aktar veri kanalında port alanı yok sayılır (uzakta port anlamsız).

### 17.5 Arayüz
- Telefonda Mac kartı / üst bilgi: bağlantı türü "Yerel" ya da "Uzak" (uzakta gecikme gösterimi aynen), Aktar hız satırında "Uzak · internet hızı" notu.
- Mac panelinde Telefon sekmesi başlığında "Uzak" rozeti.
- Ayarlar'da "Uzaktan erişim" anahtarı + kısa açıklama: "Aynı ağda değilken Nabız bulut odası üzerinden uçtan uca şifreli bağlanır. Cloudflare içeriği göremez."

### 17.6 Güvenlik
- Oda kimliği yalnız iki eşleşmiş cihazda türetilebilir (ECDH). Röle üstündeki Nabız oturumu zaten pinli anahtarla kimlik doğrular ve şifreler; röleyi bilen biri bile oturum kuramaz (bölüm 6).
- hostToken başkasının Mac yerine host olmasını engeller.
- Hız sınırı (bölüm 16, misafir başına 64 msg/sn, 48 MiB/sn) Aktar için yeterli; aşılmasın diye Aktar uzakta en çok 32 MiB/sn ile kendini sınırlar.

## 18. Günlük kolaylıklar (2026-11-26)

Mesajlar mevcut şifreli Nabız kanalında (bölüm 7 kuralları: bilinmeyen `t` ölümcül değil; eski sürüm `error bilinmeyen_tip` döner, sessizce yok say). Yerel ve uzak oturumda (bölüm 17) aynen çalışır. Örnekler: `docs/fixtures/messages.json` (`pano-*`, `link-ac`, `bul*`, `medya-*`, `aktar-teklif-ekran`).

### 18.1 Ortak pano
| `t` | Yön | Alanlar |
|---|---|---|
| `pano` | iki yön | `tur`: `metin` / `resim`; `metin?` (≤ 1 MiB UTF-8); `resim?` (base64 PNG, ham ≤ 700 KiB; büyükse gönderilmez); `ts` (epoch ms) |
- Mac: NSPasteboard changeCount 0,5 sn'de bir yoklanır; değişince gönderilir. GÖNDERİLMEZ: `org.nspasteboard.ConcealedType` ya da `org.nspasteboard.TransientType` ya da `com.agilebits.onepassword` türü varsa (parola yöneticileri). Gelen pano yazılır ve aynı içerik geri yollanmasın diye son yazılan içerik özeti (SHA-256) tutulur.
- Android: arka planda panoyu OKUYAMAZ (Android 10+). Yollar: (a) uygulama ön plandayken pano değişimi dinlenir ve gönderilir; (b) Hızlı Ayarlar kutucuğu "Panoyu Mac'e gönder" ve kalıcı Nabız bildirimine eylem: yarı saydam etkinlik açılıp panoyu okur, gönderir, kapanır (pencere odağı gerekir: `onWindowFocusChanged(true)` sonrası oku). `ClipDescription.EXTRA_IS_SENSITIVE` (Android 13+) işaretliyse gönderilmez. Gelen pano: arka planda `setPrimaryClip` (Android yazmaya izin verir); kısa sessiz bildirim "Mac'ten pano" (2 sn sonra kalkar).
- Ayar: iki tarafta "Ortak pano" (varsayılan AÇIK).

### 18.2 Linki öbür cihazda aç
| `t` | Yön | Alanlar |
|---|---|---|
| `link.ac` | iki yön | `url` (http/https, ≤ 4096 karakter; başka şema reddedilir) |
- Android: ikinci paylaş hedefi "Mac'te aç" (ACTION_SEND text/plain içinden URL ayıklanır; URL yoksa metin pano olarak gider). Mac `NSWorkspace.open`. Mac kilitliyse yine açılır (kullanıcı açınca görür).
- Mac -> telefon: Mac'te Hizmetler (Services) menüsü "Telefonda aç" + panel Aktar sekmesinde link alanı + Safari/Chrome için kısa yol: menü çubuğu öğesine URL bırakmak. Telefon: uygulama ön plandaysa doğrudan açar, değilse bildirim "Mac'ten link · Aç" (dokununca ACTION_VIEW).

### 18.3 Ekran görüntüsü karşıya
- Mac: ekran görüntüsü klasörü (`defaults read com.apple.screencapture location`, yoksa Masaüstü) izlenir (DispatchSource/FSEvents); yeni dosya adı ekran görüntüsü kalıbına uyarsa (macOS dilinden bağımsız: dosya `kMDItemIsScreenCapture`=1 ya da ad "Screenshot"/"Ekran Resmi"/"Bildschirmfoto" ile başlar) Aktar ile telefona teklif edilir (`aktar.teklif`e `oto:"ekran"` alanı; alıcı ayarı açıksa sormadan kabul eder).
- Android: MediaStore ContentObserver, `RELATIVE_PATH` içinde `Screenshots` olan yeni görsel -> Mac'e aynı şekilde (`oto:"ekran"`).
- Ayar: iki tarafta "Ekran görüntülerini karşıya gönder" (varsayılan KAPALI) ve alıcıda "Gelen ekran görüntülerini sormadan kaydet" (varsayılan AÇIK, yalnız `oto:"ekran"` için). Bölüm 13'e `oto?` alanı eklenir.

### 18.4 Telefonu bul
| `t` | Yön | Alanlar |
|---|---|---|
| `bul` | mac->tel | `sure?` (sn, varsayılan 30, en çok 120) |
| `bul.dur` | iki yön | yok |
- Android: sessiz/titreşim modunda bile çalar: `AudioAttributes.USAGE_ALARM`, alarm akışı sesi geçici en yükseğe (sonra eski değere), fener yanıp söner (varsa, CameraManager.setTorchMode), tam ekran öncelikli bildirim "Mac telefonunu arıyor · Durdur". Herhangi bir tuş/dokunuş ya da `bul.dur` durdurur; durunca `bul.dur` Mac'e gönderilir.
- Mac: Telefon sekmesinde "Telefonu bul" düğmesi (çalarken "Durdur").

### 18.5 Medya kontrolü
| `t` | Yön | Alanlar |
|---|---|---|
| `medya.durum` | tel->mac | `uygulama`, `baslik?`, `sanatci?`, `caliyor` (bool), `sureMs?`, `konumMs?`, `kapak?` (base64 JPEG ≤ 48 KiB, 128 px) ; çalan yoksa `{"t":"medya.durum"}` boş |
| `medya.komut` | iki yön | `eylem`: `oynat` / `duraklat` / `degistir` / `sonraki` / `onceki` / `ses+` / `ses-` |
- Android: bildirim erişimi (mevcut "Mac ile paylaş > Bildirimler" izni) ile `MediaSessionManager.getActiveSessions`, değişince ve çalarken 5 sn'de bir `medya.durum`. Gelen `medya.komut` -> TransportControls / AudioManager.
- Mac: Telefon sekmesinde "Şimdi çalıyor" karosu (kapak, başlık, oynat/duraklat, ileri/geri, ses). Telefon -> Mac komutu: Mac medya tuşu olayı (NX_KEYTYPE_PLAY/NEXT/PREVIOUS, CGEvent systemDefined) ve ses (`NSAppleScript "set volume output volume"`), Mac'te bilgi yok (macOS genel "şimdi çalıyor" API'si üçüncü partiye kapalı). Telefonda Mac sekmesinde "Mac medya" küçük kumanda satırı.
- Ayar: Mac'te "Telefondan medya kontrolüne izin ver" (AÇIK).

### 18.6 Ortak kurallar
- Her özellik ayarla kapatılabilir; kapalı özellik mesajına `error {kod:"kapali"}`.
- Hiçbir pano/link/medya içeriği diske yazılmaz ve günlüğe (log) basılmaz.

### 18.7 Akıllı medya tuşları (2026-12-23)
Medya hangi cihazda çalıyorsa öbür cihazın ses / oynat / ileri / geri tuşları onu yönetir. Uyum: eski sürüm yeni alanı ve mac->tel `medya.durum`u yok sayar.

| `t` | Yön | Ek |
|---|---|---|
| `medya.durum` | artık iki yön | mac->tel yalnız `caliyor` (bool), `ses?` (0-100), `sessiz?` (bool). Mac uygulama adı / başlık YOLLAMAZ. tel->mac'e de `ses?` eklenir |
| `medya.komut` | iki yön | yeni `eylem`: `sessiz` (sesi kapat / aç) |

**Kim yönetilir (saf işlev, iki tarafta aynı, testli):**
1. Bu cihaz çalıyorsa: yerel (ikisi de çalıyorsa da yerel).
2. Yalnız karşı çalıyorsa: bütün medya ve ses tuşları karşıya.
3. İkisi de çalmıyorsa: karşı son 60 sn içinde çalıyorduysa oynat / ileri / geri karşıya (uzaktan duraklatılanı sürdürebilmek için), ses tuşları yerel. Bu sürede yerelde çalma başlarsa hak düşer.
4. Oturum yoksa, ayar kapalıysa ya da izin yoksa: yerel.

**Mac çalıyor mu:** ses çıkışı veren süreç var mı (Core Audio süreç nesneleri; yoksa varsayılan çıkış aygıtı çalışıyor mu). Nabız'ın kendi süreci sayılmaz. Kısa sistem sesleri için 1,5 sn kesintisiz çıkıştan sonra `true`, 2 sn sessizlikten sonra `false`. Mac değişince yollar; çalarken 5 sn'de bir yineler. Telefon 15 sn haber alamazsa ya da oturum koparsa "çalmıyor" sayar; Mac de telefon için aynısını yapar.

**Döngü yasağı:** `medya.komut` ile gelen komut asla geri yönlendirilmez. Mac'in kendi ürettiği medya tuşu olayı işaretlenir (`eventSourceUserData`) ve tuş yakalayıcı onu dokunmadan geçirir. Telefon kendi "Mac" medya oturumunu (kendi paketi) `medya.durum`a katmaz.

- Mac: etkin `CGEventTap` (Erişilebilirlik izni; izin yoksa sessizce kapalı, açılışta kendiliğinden sorulmaz). Yalnız sistem tanımlı medya tuşları (alt tür 8) incelenir; klavye metni dinlenmez. Yutulan basışın bırakma olayı da yutulur. Option basılıysa tuş hep yereldir. Zaman aşımıyla kapanan yakalayıcı yeniden açılır.
- Android: kural 2 / 3 sürdükçe `MediaSession` + `setPlaybackToRemote(VolumeProvider)` ve MediaStyle bildirimi ("Mac'te çalıyor"); telefonda medya başlayınca ya da hak düşünce oturum bırakılır.
- Ayar (iki tarafta): "Medya tuşları çalan cihazı yönetsin" (AÇIK). Kapalıysa tuşlar hep yereldir; 18.5 karosu ve kumandası çalışmayı sürdürür.


## 19. Dosyalar, yedekleme, SMS (2026-11-26)

Mesajlar mevcut şifreli Nabız kanalında (bölüm 7 kuralları: bilinmeyen `t` ölümcül değil; eski sürüm `error bilinmeyen_tip` döner). Yerel ve uzak oturumda (bölüm 17) aynen çalışır. Telefon izinleri bölüm 10 modeliyle: "Mac ile paylaş" anahtarları, hepsi varsayılan KAPALI; kapalı ya da izinsizse istek `id`siyle `error {kod:"izin_yok", mesaj:"<anahtar>"}` (`dosyalar` / `sms`). Mac bu içerikleri diske yazmaz (yalnız kullanıcının indirdiği dosyalar ve yedek fotoğraflar kaydedilir). Örnekler: `docs/fixtures/messages.json` (`dosya-*`, `yedek-*`, `sms-*`, `aktar-teklif-istek`, `aktar-teklif-yedek`, `aktar-yanit-atla`).

### 19.1 Telefonun dosyalarına göz at (anahtar: `dosyalar`)
Android: `MANAGE_EXTERNAL_STORAGE` ("Tüm dosyalara erişim", sideload uygulama; anahtar açılınca sistem ayarına yönlendir). Kök = paylaşılan depolama (`/storage/emulated/0`). `Android/data`, `Android/obb` ve `..` yolları reddedilir (`error {kod:"yol_gecersiz"}`). Mac de göndermeden önce aynı kuralla yolu doğrular.

| `t` | Yön | Alanlar |
|---|---|---|
| `dosya.liste` | mac->tel | `yol` (kökten göreli, "" = kök), `ofset?` (0), `adet?` (200, en çok 500) |
| `dosya.sayfa` | tel->mac | `yol`, `ofset`, `toplam`, `son` (bool), `ogeler`: `[{ad, klasor (bool), boyut?, degisme (epoch sn), tur?}]` (klasörler önce, ada göre) |
| `dosya.iste` | mac->tel | `yollar`: [göreli yol] (en çok 200; klasör verilirse içindeki dosyalar özyinelemeli, en çok 2000) |
| `dosya.kucuk` | mac->tel / tel->mac | istek: `yol`; yanıt: `yol`, `jpeg?` (base64, ≤ 32 KiB, 160 px; görsel/video değilse yok) |

- `dosya.iste` alınca telefon normal Aktar akışı başlatır: `aktar.teklif` + `oto:"istek"`; Mac kendi isteği olduğu için sormadan kabul eder (bölüm 13 `oto` değerine `istek` eklenir). Mac yalnız kendi `dosya.iste`sinden sonraki kısa süre (60 sn) içinde gelen `oto:"istek"` teklifini sormadan kabul eder; bekleyen istek yokken gelen `istek` normal onay ister.
- Mac arayüzü: Telefon penceresinde "Dosyalar" sekmesi: Finder benzeri liste (simge/küçük resim, ad, boyut, tarih), yol çubuğu, çift tık klasöre gir, seç + "İndir" (Mac'in Aktar konumuna). Küçük resimler yalnız bellekte önbelleklenir.

### 19.2 Fotoğraf yedekleme (Android ayarı: Ayarlar > Fotoğraf yedekleme, varsayılan KAPALI)
- Android: WorkManager periyodik iş (15 dk) + kısıtlar: şarjda, ölçülmeyen ağ (Wi-Fi), oturum YEREL (bölüm 17 uzak değil). Seçenekler: "Yalnız şarjdayken" (AÇIK), "Videoları da yedekle" (AÇIK). İmleç: son yedeklenen `DATE_ADDED` + `_ID` (yeniden kurulumda baştan başlamaz: ilk açılışta "Bugünden itibaren / Tümünü yedekle" sorusu).
- Gönderim: orijinal (setRequireOriginal, ACCESS_MEDIA_LOCATION) Aktar akışı, `aktar.teklif` + `oto:"yedek"`, teklif başına en çok 50 dosya; `degisme` = çekim zamanı (epoch sn).
- Mac: `oto:"yedek"` teklifi, Ayarlar > Fotoğraf yedekleme > "Telefon yedeklerini kabul et" AÇIK iken sormadan kabul edilir (kapalıysa `neden:"kapali"`). Hedef klasör (varsayılan `~/Pictures/Nabız Yedek`) altında `YYYY/MM/` (`degisme` zamanına göre, Mac yerel saat dilimi). Aynı ad + aynı boyut hedefte varsa dosya ATLANIR: `aktar.yanit` içine `atla: [fid]` yazılır (bölüm 13). Gönderen atlananları başarılı sayar ve verisini göndermez. Hepsi atlanırsa yanıt `kabul:true`, `port` yok, `atla` tüm `fid`ler: veri bağlantısı açılmaz.
- Durum: tel->mac `yedek.durum` {`bekleyen`, `toplam`, `son?` (epoch sn), `calisiyor` (bool)}; Mac Ayarlar'da ve telefonda "Son yedek: 5 dk önce · 12 bekliyor". Telefon yedek açıkken ve her değişimde (en çok 5 sn'de bir) yollar.

| `t` | Yön | Alanlar |
|---|---|---|
| `yedek.durum` | tel->mac | `bekleyen` (Int), `toplam` (Int), `son?` (epoch sn), `calisiyor` (bool) |

### 19.3 SMS (anahtar: `sms`; READ_SMS + SEND_SMS + RECEIVE_SMS; Play dışı dağıtım için)
| `t` | Yön | Alanlar |
|---|---|---|
| `sms.konusmalar` | mac->tel | `ofset?`, `adet?` (50) |
| `sms.konusmaSayfa` | tel->mac | `ofset`, `toplam`, `son`, `konusmalar`: `[{kid (thread_id), numara, kisiAdi?, son: metin (≤ 200), zaman, okunmamis}]` |
| `sms.mesajlar` | mac->tel | `kid`, `once?` (zaman, sayfalama), `adet?` (50) |
| `sms.mesajSayfa` | tel->mac | `kid`, `mesajlar`: `[{mid, gelen (bool), metin, zaman, durum?: gonderildi/basarisiz/bekliyor}]`, `son` |
| `sms.gelen` | tel->mac | `kid`, `numara`, `kisiAdi?`, `mesaj`: {mid, gelen:true, metin, zaman} |
| `sms.gonder` | mac->tel | `istekId`, `numara`, `metin` (≤ 1600) |
| `sms.sonuc` | tel->mac | `istekId`, `durum`: `gonderildi` / `basarisiz`, `mid?` |

- `okunmamis`: Int (okunmamış mesaj sayısı; 0 = hepsi okunmuş). `zaman`: epoch sn. `sms.mesajSayfa` en yeni önce; `once` verilirse ondan eski mesajlar, `son:true` = daha eski yok.
- Android: gönderim SmsManager (çok parçalı); gelen için BroadcastReceiver SMS_RECEIVED; varsayılan SMS uygulaması OLMADAN okuma/gönderme yapılır (gönderilen mesaj Android 4.4+ kuralı gereği sağlayıcıya otomatik yazılmayabilir: gönderdikten sonra Sent kutusuna yazmayı dene, olmazsa yalnız bellekte göster).
- Mac: Telefon penceresinde "Mesajlar" sekmesi: solda konuşmalar, sağda balonlar (gelen gri, giden mavi), altta yazma alanı (Enter gönder, Shift+Enter satır). Yeni SMS macOS bildirimi + "Yanıtla" satır içi (mevcut bildirim yanıtı kalıbı). İçerik diske yazılmaz, günlüğe basılmaz.

### 19.4 Ortak
- Bütün listeler sayfalı; yanıt boyutu ≤ 900 KiB (çerçeve sınırı 1 MiB).
- Kapalı/izinsiz: `error izin_yok`; Mac ilgili sekmede "Telefonda Ayarlar > Mac ile paylaş > X'i aç" boş durumu.

## 20. Quick Share alma (2026-11-27)

Android'in yerleşik "Paylaş > Quick Share" menüsünden, telefonda Nabız olmadan Mac'e alma. Yalnız ALMA, yalnız Wi-Fi LAN (BLE / Wi-Fi Direct / bant yükseltme yok). Kod: `mac/Sources/NabizCore/QuickShare/` (ağsız, testli), `mac/Sources/Nabiz/QuickShare/` (NWListener + model). Kaynak yalnız google/nearby ve google/ukey2 (Apache-2.0); .proto kopyaları `mac/Sources/NabizCore/QuickShare/proto/`, kaynak listesi `mac/THIRD_PARTY.md`.

- **Duyuru:** Bonjour `_FC9F5ED42C8A._tcp` (SHA256("NearbySharing") ilk 6 bayt). Servis adı web-güvenli base64 (dolgusuz): `0x23` (sürüm 1, PCP P2P_POINT_TO_POINT) + 4 karakter endpoint kimliği + SHA256("NearbySharing")[0..3] + `00 00`. TXT `n` = endpoint info base64: `[tür(laptop=3)<<1]` + 16 rastgele bayt (tuz + şifreli anahtar özeti; sertifika yok) + ad boyu + ad.
- **Çerçeve:** 4 bayt büyük sonlu uzunluk + gövde. Sıra: düz `OfflineFrame` ConnectionRequest → UKEY2 ClientInit / ServerInit / ClientFinished (çıplak `Ukey2Message`) → iki taraf düz ConnectionResponse (ACCEPT, os APPLE) → sonrası D2D şifreli.
- **UKEY2:** P256_SHA512, next_protocol `AES_256_CBC-HMAC_SHA256`. Taahhüt = SHA-512(ham ClientFinished). Gizli = SHA-256(ECDH x). auth = HKDF(gizli, "UKEY2 v1 auth", ClientInit‖ServerInit); next = HKDF(gizli, "UKEY2 v1 next", aynı). client/server anahtarı = HKDF(next, D2D tuzu, "client"/"server"); Mac sunucudur: kodlama "server", çözme "client".
- **D2D:** `DeviceToDeviceMessage{message, sequence_number}` (1'den artan), SecureMessage: AES-256-CBC (anahtar HKDF(k, SHA256("SecureMessage"), "ENC:2"), rastgele IV) + HMAC-SHA256 (HKDF(k, aynı tuz, "SIG:1")) `HeaderAndBody` üzerinde; public_metadata `GcmMetadata{type 13, version 1}`.
- **Sharing:** çerçeveler BYTES payload (veri parçası + boş LAST_CHUNK). PairedKeyEncryption (rastgele 72 bayt imza + 6 bayt özet) → PairedKeyResult UNABLE (os MACOS) → Introduction → kullanıcı kararı → ConnectionResponse ACCEPT / REJECT / NOT_ENOUGH_SPACE / TIMED_OUT. Dosyalar FILE payload olarak `AktarDosyaYazici` ile yazılır (" (2)" adlandırma). Metin panoya kopyalanır; tek http(s) bağlantı kabulle tarayıcıda açılır. KEEP_ALIVE'a ack, 10 sn'de bir kendi keep-alive'ımız.
- **PIN:** auth (32 bayt) üzerinde Java işaretli bayt, `hash = (hash + b*m) % 9973`, `m = m*31 % 9973`, `%04d` mutlak değer; telefonda görünen 4 haneyle aynı olmalı. Teklif kaydında "Ad (PIN 1234)".
- **Görünürlük:** Herkes (sertifika / kişi doğrulaması yok). Ayar: Ayarlar > Aktar > "Quick Share ile alma" (varsayılan açık, Aktar kapalıyken çalışmaz).

## 21. Telefon kontrolü (2026-11-27)

Mac telefonu kontrol eder: kilitle, ekranı uyandır, zil modu. Mesajlar mevcut şifreli kanalda (bölüm 7 kuralları: bilinmeyen `t` ölümcül değil). Örnekler: `docs/fixtures/messages.json` (`tel-cmd-*`, `tel-cmd-result-*`, `tel-state`).

| `t` | Yön | Alanlar |
|---|---|---|
| `tel.cmd` | mac->tel | `eylem`: `kilitle` (ekranı kapat + kilitle), `uyandir` (ekranı aç, kilit ekranı görünür), `sessiz` / `titresim` / `sesli` (zil modu) |
| `tel.cmd.result` | tel->mac | `eylem`, `sonuc`: `tamam` / `izin_yok` / `kapali` / `hata` (istek `id`siyle) |
| `tel.state` | tel->mac | `kilitli` (bool), `ekranAcik` (bool), `zilModu`: `sesli` / `titresim` / `sessiz` |

Kurallar:
- `tel.state`: oturum kurulunca bir kez, sonra her değişimde (ekran açılıp kapanınca, kilit açılınca, zil modu değişince). Android `KeyguardManager.isKeyguardLocked`, `PowerManager.isInteractive`, `AudioManager.ringerMode` okur.
- Android izni: Ayarlar > "Mac ile paylaş" altında "Mac telefonu kilitleyebilsin" (varsayılan KAPALI). Açınca `ACTION_ADD_DEVICE_ADMIN` (yalnız `force-lock` politikası) ile cihaz yöneticisi etkinleştirilir. Kapalıysa ya da yönetici etkin değilse `kilitle` -> `sonuc:"izin_yok"`. `kilitle` = `DevicePolicyManager.lockNow()`.
- `uyandir`: ekranı kısa süre (3 sn) açar (`ACQUIRE_CAUSES_WAKEUP`); kilit açılmaz, kilit ekranı görünür. Cihaz yöneticisi izni gerekmez.
- Zil modu: `AudioManager.ringerMode`. `sessiz` için Rahatsız Etmeyin erişimi (`NotificationManager.isNotificationPolicyAccessGranted`) gerekebilir; yoksa `izin_yok` döner ve telefon Ayarlar'dan ilgili ekrana (`ACTION_NOTIFICATION_POLICY_ACCESS_SETTINGS`) yönlendirir. `titresim` ve `sesli` izin gerektirmez.
- Kilit AÇMA YOK (Android üçüncü parti uygulamaya izin vermez). Alternatif: Android Ayarlar > Güvenlik > Smart Lock / Güvenilir cihazlar (telefon Ayarlar'ında bu ekranı açan kart vardır). Protokolde karşılığı yok.
- Mac: Telefon sekmesinde "Kilitle", "Uyandır" düğmeleri ve zil modu seçici (Sesli / Titreşim / Sessiz); durum `tel.state`ten. `izin_yok` gelirse "Telefonda Ayarlar > Mac ile paylaş > Mac telefonu kilitleyebilsin'i aç" notu.

## 22. Kamera, tarama, kumanda (2026-11-27)

Mesajlar mevcut şifreli kanalda (bölüm 7: bilinmeyen `t` ölümcül değil). Yerel ve uzak oda (bölüm 17) aynen. Örnekler: `docs/fixtures/messages.json` (`kamera-*`, `tara-*`, `kumanda-*`); anahtar ve çerçeve vektörü `docs/fixtures/vectors.json` `kamera`. İki platformun testi bu dosyaları OKUR.

### 22.0 Onay bekleme animasyonu (mesaj yok)
Aktar avatarı ilerleme halkasında, aktarım "onay bekliyor" ya da "bağlanıyor" iken: halka izinde yaklaşık 60° vurgu renkli yay, 1,6 sn/tur yumuşak dönüş, uçları solarak. Onay gelince yay o anki açısından ilerleme değerine yay (spring) animasyonuyla kesintisiz geçer. Reduce motion: dönme yok, yay %40-%100 opaklıkta 1,2 sn nefes. Android: paylaş sayfası + Aktar sekmesi + baloncuk; Mac: Aktar sekmesi + baloncuk.

### 22.1 Telefon kamerası (Mac'te pencere; sanal kamera eklentisi YOK)

| `t` | Yön | Alanlar |
|---|---|---|
| `kamera.ac` | mac->tel | `lens`: `arka`/`on`, `boy`: 720/1080, `fps`: 30/60 |
| `kamera.durum` | tel->mac | `acik` (bool), `lens?`, `boy?`, `fps?`, `hata?` (`izin_yok`/`mesgul`/`desteklenmiyor`), `port?` |
| `kamera.ayar` | mac->tel | `lens?`, `zoom?` (1.0 ve üstü), `fener?` (bool), `odak?`: `{x, y}` (0-1, görüntüye göre, sol üst 0,0) |
| `kamera.kapat` | iki yön | yok |
| `kamera.foto` | mac->tel | `istekId` (UUID metin) — telefon tam çözünürlüklü foto çeker ve Aktar `aktar.teklif` + `oto:"istek"` ile yollar (Mac sormadan kabul eder) |

- `kamera.durum` `acik:true` geldikten sonra telefon veri bağlantısını açar; `hata` varsa `acik:false`. Uzakta `boy` en çok 720, `fps` en çok 30 (telefon sınırlar ve `kamera.durum`da gerçek değeri bildirir).
- **Video bağlantısı:** AYRI veri bağlantısı, Aktar veri kanalı kalıbı (bölüm 13): TELEFON, Mac'in oturum adresine `47823` (ya da `kamera.durum.port`) portundan bağlanır; uzak odada ayrı misafir soketi (bölüm 17.4). Mac ilk mesaj `kamera.baglan` olanı kamera akışı sayar. Oturum kimliğini telefon seçer (UUID) ve bağlantıda bildirir.
- İlk çerçeve düz JSON: `{"t":"kamera.baglan","oturum":"<uuid>"}`. Mac, kamera açık değilse ya da bağlanan aktif oturumun telefonu değilse kapatır. Aynı anda tek kamera akışı.
- **Anahtar:** HKDF-SHA256(ikm = oturum `okm[0..64)`, salt = SHA-256(UTF-8 `oturum`), info = `"nabiz/kamera/v1"`, L = 64). `[0..32)` tel->mac (video yönü), `[32..64)` mac->tel. Paket biçimi bölüm 5 (sayaç 1'den, tekrar reddi); sayaçlar bu bağlantıya özel. Dış çerçeve bölüm 2 (4 bayt uzunluk, yük en çok 1 048 576).
- **Açık metin:** ilk bayt tür. `0x01` JSON (ör. `{"t":"cozunurluk","w":1920,"h":1080}`), `0x03` video = `pts_us (uint64 BE) || bayrak (1 bayt; bit0 = anahtar kare) || H.264 Annex-B erişim birimi` (başlangıç kodlu; anahtar karede SPS + PPS + IDR aynı birimde). Erişim birimi en çok 1 048 000 bayt; daha büyükse telefon kareyi atlar.
- **Yön (`0x01` JSON):** `{"t":"yon","derece":0|90|180|270,"ayna":bool}`. Telefon akış başında, cihaz dönüşünde ve lens değişiminde yollar. `derece` = görüntüyü dik göstermek için SAAT YÖNÜNDE döndürme açısı; `ayna:true` = döndürmeden SONRA yatay aynala (ön kamera). Mac görüntüyü buna göre çizer; 90/270'te pencere oranı da döner (`cozunurluk` `w`/`h` kodlanmış karenin boyutudur, dönmez). Mac'in yolladığı `kamera.ayar.odak` koordinatı SENSÖR karesine göredir (Mac tıklamayı yön ve aynayı geri alarak çevirir). Bilinmeyen `derece` yok sayılır. Yön mesajı gelmezse 0 / aynasız.
- Telefon kodlayıcı: H.264, CBR 8 Mbps (1080p) / 4 Mbps (720p ve uzakta en çok), anahtar kare 1 sn. Mac geç kalırsa (gönderme kuyruğu > 3 kare) telefon bir sonraki anahtar kareye kadar kare atlar.
- Kapatma: herhangi taraf `kamera.kapat` yollar ve veri bağlantısı kapanır. Kontrol oturumu düşünce kamera kapanır.
- Mac: "Telefon kamerası" penceresi (yeniden boyutlanır, oran korunur), cam araç çubuğu: lens, 720/1080, 30/60, fener, yakınlaştır, tıkla = odak, "Fotoğraf çek", her zaman önde, tam ekran. VideoToolbox çözme + `AVSampleBufferDisplayLayer`. Telefon sekmesinde "Kamera" karosu. Not: "Zoom/Meet'te kamera olarak kullanmak için OBS sanal kamerasıyla pencereyi paylaşın."
- Android: CameraX + MediaCodec (Surface girişi), ön plan servis türü `camera`, kalıcı bildirim "Mac kameranızı kullanıyor · Durdur".

### 22.2 Belge tarama

| `t` | Yön | Alanlar |
|---|---|---|
| `tara.iste` | mac->tel | yok — telefonda bildirim "Mac belge taraması istiyor · Tara" |

- Telefon taramayı (ML Kit Document Scanner) PDF olarak Aktar ile yollar: Mac istediyse `oto:"istek"` (sormadan kabul), aksi halde normal teklif. GMS yoksa tarayıcı açılamaz; telefon `tara.iste`ye karşılık yanıt yollamaz, kendi ekranında "Bu cihazda desteklenmiyor" der.
- Mac: Telefon sekmesinde "Telefonla tara". Gelen PDF Aktar konumuna kaydedilir; Ayarlar "Taranan belgeyi Önizleme'de aç" (AÇIK) ise tamamlanınca açılır, değilse bildirimde "Aç" eylemi.

### 22.3 Telefon = Mac kumandası

| `t` | Yön | Alanlar |
|---|---|---|
| `kumanda.fare` | tel->mac | `dx`, `dy` (nokta, float; hızlanma telefonda) |
| `kumanda.tik` | tel->mac | `tus`: `sol`/`sag`/`orta`, `cift?` (bool), `basili?` (sürükleme: true = bas, false = bırak; yoksa bas + bırak) |
| `kumanda.kaydir` | tel->mac | `dx`, `dy` (piksel; yön Mac'in doğal kaydırma ayarına göre Mac uygular) |
| `kumanda.klavye` | tel->mac | `metin?` (yazılacak metin) ya da `tus?`: `enter`/`esc`/`sil`/`tab`/`sol`/`sag`/`yukari`/`asagi`/`bosluk`, `ek?`: [`cmd`,`opt`,`ctrl`,`shift`] |
| `kumanda.durum` | mac->tel | `izin` (bool: kumanda kullanılabilir mi: Erişilebilirlik izni VE Mac ayarı açık VE (yerel oturum YA DA uzaktan kumanda ayarı açık) VE bu oturumda "Kes" denmedi) |

- Mac `kumanda.durum`u oturum kurulunca bir kez, sonra izin ya da ayar değişince yollar. `izin:false` iken gelen kumanda mesajları yok sayılır; Mac bir kez açıklamalı istem gösterir ("Telefon kumandası için Erişilebilirlik izni", Sistem Ayarları'na götürür).
- Mac uygulaması CGEvent: fare taşıma (ekran sınırına kırpılır, sürükleme sırasında sürükleme olayı), tık, kaydırma (piksel birimi), klavye (`metin` için `CGEventKeyboardSetUnicodeString`; `tus` sanal tuş kodu + `ek` bayrakları). Bilinmeyen `tus` / `ek` yok sayılır.
- Hız: telefon en çok 60 mesaj/sn yollar (fare ve kaydırma deltalarını biriktirir). Mac de kumanda mesajlarını 120/sn ile sınırlar, fazlası atılır (`tik` ve `klavye` atılmaz).
- Medya (oynat/duraklat, ses ±) kısayolları mevcut `medya.komut` (bölüm 18) ile yollanır; sunum okları `kumanda.klavye` `tus:"sol"/"sag"`.
- Ayar (2026-11-27, güvenlik): Mac Ayarlar > Kumanda "Telefondan kumandaya izin ver" varsayılan **KAPALI**; kayıt yoksa kapalı sayılır.
- Uzak oturum (bölüm 17, internet üzerinden) için ayrı ayar "Uzaktan (internet üzerinden) kumandaya izin ver", varsayılan **KAPALI**; kapalıyken uzak oturumda kumanda yok sayılır ve `izin:false` bildirilir.
- Mac kilitliyken (`mac.state kilitli:true`) fare / tık / kaydırma / klavye / mutlak kumanda yok sayılır; `izin` değişmez (telefon kilidi `mac.state`ten bilir).
- Gösterge: kumanda olayı uygulanınca menü çubuğu simgesinde rozet + ekranın üst ortasında cam kapsül "Telefon kumanda ediyor · Kes". Aynı gösterge `ekran.iste` (bölüm 23, "Telefon ekranını görüntülüyor") ve `macdosya.*` ("Telefon dosyalarına erişiyor") işlenince de çıkar. 2 dk olay gelmezse kalkar. "Kes" bu oturum için o erişimleri kapatır: kumandada `kumanda.durum izin:false` gider; ekran / dosya isteklerine `error izin_yok` döner. Yeni oturumda sıfırlanır. Karar kuralları NabizCore `KumandaKarar` / `UzakGostergePolitika`.

#### 22.3.1 Dokunmatik (mutlak) kumanda, Mac ekranı üzerinde (2026-11-27)

| `t` | Yön | Alanlar |
|---|---|---|
| `kumanda.mutlak` | tel->mac | `x`, `y` (0-1, Mac ANA ekranına göre; ekran görüntüsündeki konum, sol üst köken), `tik?`: `sol`/`sag`/`cift` (yoksa yalnız taşı), `basili?` (sürükleme: true = basılı taşı, false = bırak) |

- Mac: imleci `CGDisplayBounds(CGMainDisplayID())` içinde (minX + x·w, minY + y·h) noktasına taşır (0-1 dışı kırpılır). `tik` varsa önce taşır, sonra o noktada tıklar (`cift` = sol tık sayısı 1 ve 2). `basili:true` ilk mesajda sol tuşa basar, sonrakilerde sürükler; `basili:false` o noktada bırakır. Bilinmeyen `tik` yok sayılır (yalnız taşı).
- Hız: 120/sn (22.3 ile ortak sınırlayıcı). Tıklar ve basma / bırakma geçişleri hiç atılmaz; yalnız tıksız taşıma ve basılı sürükleme hareketi atılabilir.
- İzin ve ayar 22.3 ile aynı (`kumanda.durum`).
- Telefon: Mac ekranı görüntüleyicisinde "Kumanda" açıkken dokun = o noktaya tıkla, uzun bas = sağ tık, sürükle = basılı taşı, iki parmak = kaydır (`kumanda.kaydir`), klavye düğmesi = 22.3 klavye. Kumanda modunda ekran görüntüsü 1 sn'de bir, değişiklikten hemen sonra ek yenileme.

#### 22.3.2 Mac izinleri (tüm bölümler için ortak kural)
- Erişilebilirlik (kumanda), Ekran Kaydı (23.3), Tam Disk Erişimi (23.1), bildirim: verilmişse hiçbir istem yok. Verilmemişse ve kullanıcı ilgili özelliği açtığında / kullandığında YALNIZ BİR KEZ (kalıcı olarak hatırlanır) sistem istemi. Sorulmuş ya da reddedilmişse açılışta pencere / istem yok; yalnız Mac ayar satırında "İzin gerekli · Aç". Tam Disk Erişimi için sistem istemi yoktur, yalnız satır.
- İzinler imzaya bağlıdır; Mac uygulaması sabit imzayla paketlenir (ad-hoc imza her derlemede değiştiği için izin "verilmiş görünüp" geçersiz kalıyordu).

## 23. Mac telefonda (2026-11-27)

Mesajlar mevcut şifreli kanalda (bölüm 7: bilinmeyen `t` ölümcül değil; eski sürüm `error bilinmeyen_tip` döner). Yerel ve uzak oda (bölüm 17) aynen. Örnekler: `docs/fixtures/messages.json` (`mac-notif-*`, `macdosya-*`, `ekran-*`, `konum-*`). Bu bölümün Mac ayarlarının HEPSİ varsayılan KAPALI; kapalı ya da izinsizse istek `id`siyle `error {kod:"izin_yok", mesaj:"<anahtar>"}` (`macbildirim` / `macdosya` / `ekran` / `konum`). Mac bu verileri diske yazmaz; telefon da (yalnız kullanıcının indirdiği dosyalar ve "Kaydet" ile kaydedilen ekran görüntüsü kalıcıdır).

### 23.1 Mac bildirimleri telefonda (Mac ayarı "Mac bildirimlerini telefona gönder", KAPALI)

| `t` | Yön | Alanlar |
|---|---|---|
| `mac.notif` | mac->tel | `anahtar` (metin, Mac kaydının kimliği), `uygulama` (görünen ad), `paket` (bundle id), `baslik?`, `alt?`, `metin?`, `zaman` (epoch sn, Int) |

- macOS üçüncü parti uygulamaya bildirim okuma API'si vermez. Mac, Bildirim Merkezi veritabanını (`~/Library/Group Containers/group.com.apple.usernoted/db2/db`, SQLite) SALT OKUNUR bir geçici kopya üzerinden okur: `record` tablosu (`rec_id`, `app_id`, `data`, `delivered_date`), `app` tablosu (`app_id`, `identifier`); `data` ikili plist (`app` = bundle id, `req.titl`, `req.subt`, `req.body`, `date` = Mac mutlak zamanı, 2001'den sn). Tam Disk Erişimi gerekir; yoksa Mac ayar satırında açıklama + "Sistem Ayarları'nı aç" (Gizlilik > Tam Disk Erişimi).
- Yoklama: 2 sn'de bir `db` + `db-wal` değişme zamanı; değiştiyse kopyala, `rec_id` > son görülen kayıtları işle. İlk açılışta mevcut kayıtlar GÖNDERİLMEZ (yalnız en büyük `rec_id` hatırlanır). Kayıt başına en çok 20 yeni bildirim/yoklama; `metin` en çok 1000 karakter.
- Süzgeç: Mac'te uygulama başına aç/kapa listesi (varsayılan hepsi açık); Nabız'ın kendi bildirimleri her zaman hariç. Başlık, alt başlık ve metnin hepsi boşsa gönderilmez.
- "Yalnız Mac kilitliyken / boştayken ilet" (Mac ayarı, AÇIK): Mac ekranı kilitli DEĞİLSE ve kullanıcı girdisi olmadan geçen süre (CGEventSource) 120 sn'den azsa gönderilmez. Kilitli ya da boştaysa gönderilir. Ayar kapalıysa her zaman gönderilir.
- Android: ayrı bildirim kanalı "Mac bildirimleri" (uygulama adına göre gruplu, başlıkta uygulama adı, küçük simge Nabız), dokununca Nabız Mac sekmesi. Aynı `anahtar` ikinci kez gelirse güncellenir.

### 23.2 Mac'in dosyalarına telefondan göz at (Mac ayarı "Telefondan Mac dosyalarına erişim", KAPALI)

| `t` | Yön | Alanlar |
|---|---|---|
| `macdosya.liste` | tel->mac | `dosya.liste` ile aynı: `yol` (kökten göreli, "" = kök), `ofset?` (0), `adet?` (200, en çok 500) |
| `macdosya.sayfa` | mac->tel | `dosya.sayfa` ile aynı: `yol`, `ofset`, `toplam`, `son`, `ogeler` |
| `macdosya.iste` | tel->mac | `yollar`: [göreli yol] (en çok 200; klasör verilirse içindeki dosyalar özyinelemeli, en çok 2000) |
| `macdosya.kucuk` | tel->mac istek / mac->tel yanıt | `dosya.kucuk` ile aynı: istek `yol`; yanıt `yol`, `jpeg?` (base64, ≤ 32 KiB, 160 px; Mac: QLThumbnailGenerator) |

- Kök: kullanıcı Mac Ayarlar'da seçer (varsayılan ev klasörü). Gizli öğeler (`.` ile başlayan) listelenmez. Kök ev klasörüyse `Library` varsayılan gizli ve erişilemez.
- Yol güvenliği (Mac): mutlak yol, `..`, `.`, boş bileşen, ters bölü, kontrol karakteri, `.` ile başlayan bileşen `error {kod:"yol_gecersiz"}`. Birleştirilmiş yol sembolik bağları çözülerek (realpath) yeniden kök altında mı denetlenir; kök dışına çıkan sembolik bağ da `yol_gecersiz`. Klasör değilse ya da yoksa `yol_gecersiz`.
- `macdosya.iste` alınca Mac normal Aktar akışı başlatır: `aktar.teklif` + `oto:"istek"` (bölüm 13 / 19.1 kuralı: telefon kendi isteğinden sonraki 60 sn içinde gelen `istek` teklifini sormadan kabul eder).
- `macdosya.sayfa` `ogeler[].tur`: MIME türü (biliniyorsa). Klasörler önce, ada göre (yerel karşılaştırma).

| `t` | Yön | Alanlar |
|---|---|---|
| `macdosya.onizle` | tel->mac | `yol` (kökten göreli), `en?` (piksel, uzun kenar; varsayılan 2048, 320-4096) |
| `macdosya.onizleme` | mac->tel | `yol`, `jpeg` (base64, ≤ 900 KiB base64 ÖNCESİ; sığdırma 23.3 algoritması), `w`, `h` (gönderilen görüntünün pikseli), `tur` (MIME), `sayfa?` (PDF sayfa sayısı) |

- Yanıt isteğin `id`siyle. Yol güvenliği yukarıdaki kuralla (`yol_gecersiz`). Ayar kapalıysa `izin_yok` (`mesaj:"macdosya"`).
- Mac: görsel -> ImageIO küçültme (`CGImageSourceCreateThumbnailAtIndex`, yön düzeltmeli); PDF / video / diğer -> `QLThumbnailGenerator` büyük temsil. Üretilemiyorsa `error {kod:"desteklenmiyor"}`.
- Telefon: dosyaya dokununca tam ekran önizleyici (pinch / kaydır, sağa-sola kaydırarak klasördeki önceki / sonraki görsel, üstte ad / boyut / tarih, altta "İndir" ve "Paylaş"); video / PDF önizlemede "Tam dosyayı indir ve aç" (`macdosya.iste`).
- Android: Mac sekmesinde "Mac'in dosyaları": liste/ızgara, yol çubuğu, bulunduğu klasörde ada göre süzme, çoklu seçim + "Telefona indir", küçük resimler; büyük ekranda iki sütun (klasör ağacı + içerik).

### 23.3 Mac ekranını telefonda gör (Mac ayarı "Telefondan Mac ekranını görme", KAPALI; Ekran Kaydı izni)

| `t` | Yön | Alanlar |
|---|---|---|
| `ekran.iste` | tel->mac | `en?` (piksel genişlik, varsayılan 1280, 320-3840), `kalite?` (0-1, varsayılan 0.7) |
| `ekran.goruntu` | mac->tel | `jpeg` (base64), `w`, `h` (gönderilen görüntünün pikseli), `zaman` (epoch sn) |

- Mac: ScreenCaptureKit (`SCScreenshotManager`) ana ekrandan tek kare, en-boy oranı korunarak `en` genişliğe ölçeklenir. JPEG ≤ 900 KiB (921 600 bayt, base64 ÖNCESİ): sığmazsa önce kalite 0.1 adımlarla 0.3'e kadar düşer, yine sığmazsa genişlik %75'e iner ve kalite istenen değerden yeniden denenir; en çok 8 deneme, genişlik en az 320. Sığmazsa `error {kod:"cok_buyuk"}`.
- İzin yoksa `error izin_yok` (`mesaj:"ekran"`) ve Mac'te Ekran Kaydı istemi yalnız hiç sorulmadıysa bir kez (22.3.2). Mac en çok saniyede 1 `ekran.iste` işler; fazlası `error {kod:"mesgul"}`.
- Android: "Mac ekranı" karosu -> tam ekran görüntüleyici (pinch yakınlaştır/kaydır, aşağı çek = yenile, "Canlı" 2 sn'de bir ekran açıkken, "Kumanda" 22.3 ekranına, "Kaydet" galeriye).

### 23.4 Telefon nerede (telefon ayarı "Mac ile paylaş > Konum", KAPALI)

| `t` | Yön | Alanlar |
|---|---|---|
| `konum.iste` | mac->tel | yok |
| `konum` | tel->mac | `lat`, `lon` (derece, Double), `dogruluk` (m, Double), `zaman` (konumun alındığı an, epoch sn), `pil?` (0-100, Int) |

- Android: FusedLocation tek seferlik güncel konum (ACCESS_FINE_LOCATION bağlamda; arka plan konumu İSTENMEZ: yalnız uygulama süreci / ön plan servisi açıkken yanıtla). Kapalı/izinsiz: `error izin_yok` (`mesaj:"konum"`). 30 sn'de konum alınamazsa `error {kod:"zaman_asimi"}`.
- Mac: Telefon sekmesinde "Telefon nerede" karosu: MapKit küçük harita (konum, doğruluk dairesi, "3 dk önce"), "Yenile", "Haritalar'da aç", "Telefonu çaldır" (`bul`, bölüm 18.4). Konum yalnız bellekte, diske yazılmaz.

### 23.5 Yalnız Android (mesaj yok)
- Ana ekran widget'ı (Jetpack Glance): küçük (Mac pili + bağlantı), orta (Mac CPU/RAM/pil halkaları + "Mac'e gönder" + "Pano"); en sık 1 dk'da bir güncellenir.
- Şarj sınırı uyarısı: Android Ayarlar > Uyarılar "Şarj sınırı bildirimi" (KAPALI, eşik %80, 50-100). Mac'te mevcut uyarı motoru `telefon` uyarısı olarak gösterir (yeni mesaj yok; `stats` pil verisinden).

## 24. QR eşleşme ve kurulum (2026-11-27)

Amaç: ilk bağlantıyı tek adıma indirmek (QR okut, bitti). Bölüm 6'daki SAS akışı YEDEK olarak aynen kalır. Örnekler: `docs/fixtures/messages.json` (`esles-qr`, `esles-tamam`, `esles-red`), test vektörü `docs/fixtures/vectors.json` `eslesQr`.

### 24.1 QR içeriği (Mac gösterir)

`nabiz://esles?v=1&id=<macCihazId>&ad=<ad>&pk=<pk>&t=<jeton>&h=<host:port>,<host:port>`

- `id`: Mac cihaz kimliği (Bonjour TXT `id`). `ad`: görünen ad. `pk`: Mac kalıcı P-256 açık anahtarı (65 bayt X9.63), base64url dolgusuz. `t`: 16 rastgele bayt tek kullanımlık jeton, base64url dolgusuz. `h`: virgülle ayrılmış `host:port` listesi: ayakta olan tüm IPv4 arayüzleri (loopback hariç) ve varsa Tailscale adresi, port = Mac'in dinlediği TCP portu (47821).
- Kodlama: her değer UTF-8 yüzde kodlanır, yalnız `A-Z a-z 0-9 - . _ ~` düz kalır (`+` hiç üretilmez; boşluk `%20`). `h` içindeki her `host:port` ayrı kodlanır, ayırıcı virgül düzdür. Çözen taraf önce `&` / `=` ile böler, `h`'yi virgülle böler, sonra her parçayı çözer.
- Geçersiz QR: şema `nabiz://esles` değil, `v` ≠ 1, `pk` 65 bayt değil ya da `04` ile başlamıyor, `t` 16 bayt değil, `h` boş. Telefon açık hata gösterir ("Bu QR Nabız eşleşme kodu değil" / "QR'ın süresi dolmuş, Mac'te yenileyin").
- Jeton 10 dk geçerli, tek kullanımlık, YALNIZ Mac belleğinde. QR ekranı açık kaldıkça 10 dk'da bir yeni jeton üretilir; önceki jeton kendi süresi dolana dek geçerli kalır. Başarılı eşleşme tüm jetonları siler; yanlış kanıt jetonu yakmaz (ağdaki biri ekrandaki QR'ı bozamasın). QR ekranı kapanınca jetonlar silinir.

### 24.2 Akış

1. Telefon QR'ı okur, `h` adreslerine paralel bağlanır (bölüm 11, 1,5 sn zaman aşımı). QR yolu YEREL ağ ister (uzak oda kimliği pin olmadan türetilemez); hiçbiri tutmazsa "Mac'le aynı Wi-Fi'a bağlanın".
2. El sıkışma bölüm 3-4 aynen. Telefon `hs.pub` ≠ QR `pk` ise kapatır ("Bu QR başka bir Mac'e ait"); eşitse Mac kimliği doğrulanmıştır (telefon QR `pk`'yı pin gibi kullanır, SAS göstermez).
3. Telefon, el sıkışmadan hemen sonra İLK şifreli mesaj olarak yollar:

| `t` | Yön | Alanlar |
|---|---|---|
| `esles.qr` | tel->mac | `kanit`: base64url dolgusuz HMAC-SHA256(key = jeton, msg = telefonPub(65) \|\| macPub(65)) |
| `esles.tamam` | mac->tel | yok |

4. Mac pinsiz (ya da QR ekranı açıkken başka anahtarlı) oturumda `esles.qr`'ı jetonlarla sabit zamanlı doğrular. Doğruysa SAS GÖSTERMEDEN telefon anahtarını pinler, `esles.tamam` ve ardından `hello` yollar; telefon `esles.tamam` alınca kendi `hello`sunu yollar, oturum bölüm 7 ile sürer. Yanlışsa (ya da jeton yok / süresi dolmuş) `error {kod:"esles_red"}` yollar ve kapatır; telefon "QR'ın süresi dolmuş ya da geçersiz, Mac'te yenileyin" gösterir.
5. `esles.qr` ilk şifreli mesaj değilse ya da ikinci kez gelirse Mac kapatır. Telefon QR yolunda `esles.tamam` gelmeden başka mesaj yollamaz.
6. Pinsiz bağlantıda `esles.qr` gelmezse SAS akışı (bölüm 6) aynen çalışır. QR ekranı açıkken Mac SAS penceresini 1,5 sn geciktirir (QR kanıtı genelde ilk milisaniyelerde gelir).
7. Tek telefon kuralı (bölüm 26.3 ile değişir: yeni telefon eskisinin yerini almaz, listeye eklenir; eski sürümlerde aşağıdaki davranış sürer): Mac zaten başka bir telefonla eşliyse, QR ekranı AÇIKKEN farklı anahtarlı telefon el sıkışmada reddedilmez, yalnız geçerli `esles.qr` ile kurulabilir (SAS yolu yok); kurulunca eski pin yenisiyle değiştirilir. QR ekranında "Bu, mevcut telefonun (X) yerini alır" uyarısı. QR ekranı kapalıyken bölüm 6 kuralı ("eşleşme anahtarı değişti") aynen geçerlidir.
8. Zaman aşımı: aday oturum bölüm 11'deki gibi 10 sn içinde doğrulanmazsa kapatılır (SAS bekleyen hariç, bölüm 9).

### 24.3 İlk açılış kurulumu

- Mac: ilk açılışta ya da pinli telefon yokken menü paneli açılınca "Nabız'a hoş geldin" penceresi: 1) Telefonunu bağla (QR + Android indirme QR'ı, bekleme göstergesi, başarıda yeşil tik + cihaz adı) 2) "Girişte başlat" (varsayılan AÇIK, `SMAppService.mainApp`) 3) "Bitti". "Daha sonra" ile atlanır (bir kez; Ayarlar > Telefon'da "Yeni telefon bağla (QR)" her zaman var).
- Android: Hoş geldin -> "Mac'i bağla" (QR tarayıcı; altında "QR yok mu? Ağdaki Mac'leri göster" -> keşif + SAS) -> bağlanınca pil kısıtlaması muafiyeti ve (Xiaomi/HyperOS) otomatik başlatma kısayolu -> "Hazır" özeti. İzinler toplu istenmez.

### 24.4 Bağlantı teşhisi (mesaj yok)

Tek satırlık durum + gerekirse çözüm düğmesi: Bağlı · Yerel (gecikme) / Bağlı · Uzak / Bağlanıyor… / Bağlantı yok + neden: Mac uykuda (son görülme) / aynı ağda değil ve uzak erişim kapalı ("Uzaktan erişimi aç") / Wi-Fi kapalı / pil kısıtlaması açık ("Düzelt") / eşleşme anahtarı değişti ("Yeniden bağla (QR)") / sürüm uyumsuz ("Güncelle"). Telefonda ana ekran üstünde, Mac'te panel Telefon sekmesi başında.

## 25. Taahhütlü ilk eşleşme (el sıkışma v2, 2026-12-20)

Amaç: 6 haneli kodu karşılaştırmanın araya giren birine karşı gerçekten koruması. Telefon kendi rastgele sayısını Mac'inkini görmeden **taahhüt eder**, sonra açar; böylece kimse iki ekranda aynı kodu çıkacak değeri arayamaz.

**Sıra (telefonda Mac pini YOKSA ve QR ile gelinmediyse zorunlu):**
1. Telefon: `{"t":"hs","v":2,"rol":"telefon","pub":"<b64>","taahhut":"<b64 32 bayt>","ad":"…"}`. `nonce` alanı YOKTUR. `taahhut = SHA-256(UTF-8 "nabiz/sas/v2" || telefonPub(65) || telefonNonce(16))`.
2. Mac: telefonun `hs`'ini aldıktan SONRA kendi `hs`'ini yollar (`"v":2`, `pub`, `nonce`, `ad`). Mac hiçbir durumda `hs`'i telefondan önce yollamaz.
3. Telefon: `{"t":"hs.ac","nonce":"<b64 16 bayt>"}` (düz metin, aynı çerçeve).
4. Mac taahhüdü sabit zamanlı doğrular; uymazsa oturumu kapatır, kod göstermez. Uyarsa iki taraf anahtarları ve kodu bölüm 4'teki gibi türetir (transcript ve etiket değişmez).

**v1 (`nonce` peşin) yalnız şu hallerde geçerlidir:** karşı anahtar zaten pinli ya da oturum yalnız geçerli `esles.qr` ile kurulabilir (bölüm 24; telefon Mac'i QR `pk` ile doğrular). Pinli telefon ve QR akışı v1 yollar, eski sürümle uyum bozulmaz.
- Mac, pinlemediği bir telefondan v1 alırsa 6 haneli kod akışını BAŞLATMAZ; yalnız `esles.qr` bekler, gelmezse zaman aşımıyla kapatır ve "Telefondaki Nabız'ı güncelle ya da QR ile eşleş" der.
- Telefon v2 yolladığında yanıt `hs`'inde `"v":2` yoksa kapatır ve "Mac'teki Nabız'ı güncelle ya da QR ile eşleş" der. Sessizce v1'e DÜŞÜLMEZ.
- Beklenmeyen sıradaki, ikinci kez gelen ya da hem `nonce` hem `taahhut` taşıyan `hs` / `hs.ac` oturumu kapatır.

Zaman aşımı: el sıkışmanın tamamı 10 sn (bölüm 9). Test vektörü: `docs/fixtures/vectors.json` `sasV2` (`telefonPub`, `telefonNonce`, `taahhut`).

## 26. Çoklu cihaz (2026-12-21)

Amaç: bir cihazın birden çok eşle (birden çok telefon, birden çok bilgisayar, iki bilgisayar arası) eşleşebilmesi. Bu bölüm yalnız **kablo sözleşmesini** tanımlar; eş listesi, oturum yönetimi ve arayüz uygulama işidir. Bölüm 3-5, 7 ve pinli v1 el sıkışma DEĞİŞMEZ. Eşin kimliği açık anahtarıdır (65 bayt); `cihazId` karşının beyanıdır ve yalnız keşif, eşleştirme ve arama sırası için kullanılır. Bir cihaz en çok 8 eş tutar.

Yayın: iki aşamalı. Yayın 1 çok telefon / çok bilgisayar; Yayın 2 bilgisayar-bilgisayar (26.2, 26.3 ve 26.6'nın bilgisayarlar arası kısmı). Yayın 1'de bilgisayar-bilgisayar yolu açılmaz.

### 26.1 Roller

`hs.rol` değerleri değişmez, anlamı genişler: `mac` = dinleyen, `telefon` = bağlanan. Telefon hep bağlanandır. Bölüm 4 türetmesi bu role göre aynen çalışır. Yetki ve mesaj yönü `rol`e göre DEĞİL, `hello.platform` + `ozellikler` + eş iznine göre belirlenir; bilgisayar `rol:"telefon"` yolladı diye telefon sayılmaz.

### 26.2 İki bilgisayarda arama sırası (Yayın 2)

`cihazId`'ler **küçük harfe çevrilip** ASCII sırayla karşılaştırılır (Mac UUID'yi büyük, Java küçük harf yazıyor; çevrilmezse iki taraf farklı sonuç bulur). Küçük id dinler, büyük id arar. Test vektörü: `vectors.json` `cihazSirasi`.
- Yedek: keşifte görünen eşle 20 sn içinde oturum kurulamazsa dinlemesi gereken taraf da arar (Windows güvenlik duvarı geleni kesiyorsa tek yol bu).
- Aynı eşle iki oturum doğarsa: yönleri farklıysa sıradaki arayanın açtığı kalır; aynı yöndeyse yeni doğrulanan eskisini kapatır. İki taraf da aynı sonucu bulur.
- Kendi `cihazId`'si ya da kendi açık anahtarıyla gelen bağlantı kapatılır.

### 26.3 İlk eşleşme (bölüm 25 ile)

Taahhüdü **her zaman bağlanan** verir: iki bilgisayarda, listeden "Bağlan"a basılan bilgisayar `rol:"telefon"`, v2 `taahhut` yollar; dinleyen `hs`'i ondan sonra yollar. İlk eşleşmede 26.2 sırası aranmaz, sonraki oturumlarda geçerlidir. İki kullanıcı aynı anda basarsa 26.2'deki arayanın denemesi kalır. Bilgisayarlar arası yol yalnız 6 haneli koddur (kamera yok).
- Eş listesi doluyken ya da başka eş varken bilinmeyen anahtar yalnız **eşleşme ekranı açıkken** ve yerel ağdan kabul edilir (v2 -> kod, v1 -> yalnız `esles.qr`). Ekran kapalıysa kapatılır; yoksa ağdaki herkes kod penceresi açtırabilir.
- Aynı anda tek kod penceresi. Onay, kodun gösterildiği bağlantı numarasına bağlanır. Kod bekleyen aday yeni bağlantıyla devralınmaz.
- Bölüm 24.2 madde 7 değişir: yeni telefon eskisinin yerini almaz, listeye eklenir (sınır 8). Eski sürümlerde eski davranış sürer.

### 26.4 Alan ve mesaj ekleri

| Yer | Ek | Not |
|---|---|---|
| `hello` | `ozellikler?: [String]` | Yazılım yeteneği. İzin ayrı konudur: kapalıysa yine `error kapali` / `izin_yok`. Alan yoksa yazılmaz |
| Bonjour TXT ve `kesif.yanit` | `oz?: "bilgisayar"` | Yalnız ipucu. Bilgisayar, bunu duyurmayan bilgisayarı ARAMAZ (eski Mac onu telefon sanar) |
| `esles.unut` (iki yön, alansız) | Karşı taraf eşleşmeyi sildi | Alan taraf denemeyi durdurur ve "yeniden eşleştir" gösterir; pini kendiliğinden silmez |

Adlar: `durum, pano, link, aktar, komut, medya, bildirim, arama, kisiler, sms, dosya, kamera, tara, kumanda, ekran, ai, yedek, konum, bul`. Bilinmeyen ad yok sayılır. `ozellikler` alanı yoksa varsayılan: `mac` ve `android` = bugünkü tam küme; `windows` / `linux` = `durum, pano, link, aktar`.

**Yeni eş varsayılanı (kullanıcı kararı):** listeye yeni eklenen her eş için yalnız `durum` ve onaylı `aktar` açıktır; diğer özelliklerin hepsi eş başına açılır ve varsayılan KAPALIDIR (CLAUDE.md hassas izin kuralıyla aynı). Bugünkü eşleşmiş eş, listeye taşınırken mevcut genel ayarlarını aynen alır. Kapalı özellik için gelen istek `error kapali` / `izin_yok` döner.

**Bilgisayar-bilgisayar ilk sürüm:** yalnız `durum, pano, link, aktar`; gerisi `error kapali` (komut, kumanda, ekran, dosya ve benzerleri bilgisayarlar arasında yoktur).

### 26.5 Aktar

"Telefon bağlanır" yerine "kontrol oturumunda bağlanan taraf bağlanır" (47823). Anahtarlar gönderen / alıcıya göre türediği için değişmez. `aid` teklifin geldiği / gittiği eşe bağlıdır; başka eşten gelen aynı `aid`'li `yanit` / `iptal` / `bitti` yok sayılır.

### 26.6 Uzak oda

Eş başına ayrı oda (ECDH çiftten türediği için kimlik zaten ayrı). 17.2'deki `macPub || telefonPub` sırası: telefon varsa aynen; iki bilgisayarda küçük id (26.2 kuralıyla) `macPub` yerinde ve host. Oturumu kimin açtığından bağımsızdır. Odadan gelen `hs` yalnız **o odanın eşinin** anahtarıyla kabul edilir, başka pinli eş bile olsa kapatılır. Test vektörü: `vectors.json` `bilgisayarOdasi`.

### 26.7 Uyum

`hs.v`, `hello.protokol`, bölüm 4-5 ve pinli v1 el sıkışma değişmez. Eski telefon + yeni bilgisayar ve tersi aynen çalışır; eski uygulama kendi tarafında tek eşli kalır. Eski uygulama `ozellikler` alanını ve `esles.unut` mesajını bilinmeyen sayıp yok sayar. Örnekler: `messages.json` `hello-ozellikler`, `esles-unut`.
