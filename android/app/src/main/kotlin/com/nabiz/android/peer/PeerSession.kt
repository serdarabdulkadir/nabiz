package com.nabiz.android.peer

import java.security.PrivateKey
import java.util.Base64

enum class PeerRole(val wire: String) { MAC("mac"), TELEFON("telefon") }

/**
 * MAC_ESKI: pinsiz telefon taahhutlu (v2) eslesme istedi, karsi v1 yanitladi; TAAHHUTSUZ: pinsiz telefon v1 ile geldi (bolum 25).
 * QR_MISMATCH: hs.pub QR `pk` ile ayni degil; QR_REJECTED: Mac `error esles_red` dondu (bolum 24.2).
 */
enum class CloseReason { PROTOCOL, VERSION, ROLE, KEY_CHANGED, CRYPTO, SAS_REJECTED, LOCAL, QR_MISMATCH, QR_REJECTED, MAC_ESKI, TAAHHUTSUZ }

sealed interface PeerEvent {
    /** Karsiya yazilacak cerceveli bayt. */
    class Send(val bytes: ByteArray) : PeerEvent
    class SasRequired(val code: String) : PeerEvent
    /** Kullanici SAS'i onayladi: uygulama karsi anahtari kalici sabitlemeli. */
    class Paired(val peerPub: ByteArray, val peerName: String) : PeerEvent
    data object Ready : PeerEvent
    class Received(val message: PeerMessage) : PeerEvent
    class Closed(val reason: CloseReason) : PeerEvent
}

/**
 * Kanal durum makinesi (docs/protokol.md bolum 3-6): bayt girer, cerceveli bayt ve olay cikar. Aga bagli degil, tek iplik kullanimli.
 * Zaman asimlarini (el sikisma 10 sn, SAS 60 sn, bosta 45 sn) cagiran uygular.
 */
class PeerSession(
    val role: PeerRole,
    private val ownPrivate: PrivateKey,
    private val ownPublic: ByteArray,
    private val ownName: String,
    private val pinnedPeer: ByteArray?,
    private val ownNonce: ByteArray,
    private val hello: PeerMessage.Hello,
    /** Dolu ise QR eslesmesi (bolum 24): SAS yerine `esles.qr` kaniti yollanir, `esles.tamam` beklenir. */
    private val qr: QrBaglam? = null,
    /** Dinleyen rol, bolum 26: pinli eslerin acik anahtarlari. `pinnedPeer` ile birlesir; bos ve `pinnedPeer` yok = pinsiz. */
    pinliKume: List<ByteArray> = emptyList(),
    /**
     * Dinleyen rol: kumede olmayan anahtar yeni es olarak kabul edilir mi (kod / QR akisi). Varsayilan eski davranis:
     * `pinnedPeer` ya da `pinliKume` doluysa false (baska anahtar KEY_CHANGED), ikisi de bossa true. Esles ekrani kapaliyken cagiran false verir.
     */
    private val yeniEsKabul: Boolean = pinnedPeer == null && pinliKume.isEmpty(),
) {
    companion object {
        /** SAS 60 sn surebilir; pinli Mac bu sirada 2 sn'de bir stats yollayabilir. */
        const val BEKLEYEN_ADET = 64
        const val BEKLEYEN_BAYT = 4 shl 20
    }

    enum class Phase { HANDSHAKE, AWAIT_SAS, AWAIT_QR, READY, CLOSED }

    var phase = Phase.HANDSHAKE
        private set
    var peerName: String = ""
        private set
    /** Karsinin `hs.v` degeri (surum uyumsuzlugunda kullaniciya gosterilir); okunamadiysa null. */
    var peerVersion: Int? = null
        private set

    /** Oturumun okm[0..64) degeri (Aktar veri anahtarlari bundan turetilir, bolum 13); el sikismadan once null. */
    var sessionKeyMaterial: ByteArray? = null
        private set

    private val frames = PeerFrameBuffer()
    private var sealer: PeerSealer? = null
    private var opener: PeerOpener? = null
    private var peerPub: ByteArray? = null
    /** El sikismada alinan karsi acik anahtar (coklu es: oturumun hangi ese ait oldugu); once null. */
    val peerKey: ByteArray? get() = peerPub?.copyOf()
    private val pending = ArrayList<PeerMessage>()
    private var pendingBytes = 0

    /** Taahhutlu el sikisma: telefon pinsiz ve QR'siz ise zorunlu. */
    private val v2 = role == PeerRole.TELEFON && pinnedPeer == null && pinliKume.isEmpty() && qr == null
    private val kume: List<ByteArray> = listOfNotNull(pinnedPeer) + pinliKume
    /** Karsinin anahtari pinli mi: telefon rolunde baslangicta, dinleyen rolde el sikismada belli olur. */
    private var pinli = pinnedPeer != null
    private class Bekleyen(val pub: ByteArray, val taahhut: ByteArray, val ad: String)
    /** Mac rolu: v2 hs geldi, telefonun `hs.ac`'i bekleniyor. */
    private var bekleyenTaahhut: Bekleyen? = null
    private val b64 = Base64.getEncoder()

    /** Telefon hs'ini yollar. Mac rolu hicbir durumda once yollamaz (bolum 25): telefonun hs'ine yanit verir. */
    fun start(): List<PeerEvent> {
        if (role == PeerRole.MAC) return emptyList()
        if (!v2) return listOf(duz(hsNonceli(1)))
        return listOf(duz(mapOf(
            "t" to "hs", "v" to 2, "rol" to role.wire, "pub" to b64.encodeToString(ownPublic),
            "taahhut" to b64.encodeToString(PeerTaahhut.hesapla(ownPublic, ownNonce)), "ad" to ownName,
        )))
    }

    private fun hsNonceli(v: Int) = mapOf(
        "t" to "hs", "v" to v, "rol" to role.wire,
        "pub" to b64.encodeToString(ownPublic), "nonce" to b64.encodeToString(ownNonce), "ad" to ownName,
    )

    /** El sikisma cercevesi (sifresiz). */
    private fun duz(m: Map<String, Any?>) = PeerEvent.Send(PeerFraming.encode(PeerJson.write(m).toByteArray(Charsets.UTF_8)))

    fun receive(bytes: ByteArray): List<PeerEvent> {
        if (phase == Phase.CLOSED) return emptyList()
        val events = ArrayList<PeerEvent>()
        val list = try {
            frames.append(bytes)
        } catch (e: PeerProtocolException) {
            close(CloseReason.PROTOCOL, events)
            return events
        }
        for (f in list) {
            if (phase == Phase.CLOSED) break
            if (phase == Phase.HANDSHAKE) onHandshake(f, events) else onEncrypted(f, events)
        }
        return events
    }

    fun confirmSas(accepted: Boolean): List<PeerEvent> {
        if (phase != Phase.AWAIT_SAS) return emptyList()
        val events = ArrayList<PeerEvent>()
        if (!accepted) {
            pending.clear()
            close(CloseReason.SAS_REJECTED, events)
            return events
        }
        events += PeerEvent.Paired(peerPub!!, peerName)
        ready(events)
        pending.forEach { events += PeerEvent.Received(it) }
        pending.clear()
        return events
    }

    fun send(message: PeerMessage): List<PeerEvent> {
        if (phase != Phase.READY) return emptyList()
        return listOf(encrypted(message))
    }

    fun close(): List<PeerEvent> {
        if (phase == Phase.CLOSED) return emptyList()
        val events = ArrayList<PeerEvent>()
        close(CloseReason.LOCAL, events)
        return events
    }

    private fun encrypted(m: PeerMessage): PeerEvent.Send =
        PeerEvent.Send(PeerFraming.encode(sealer!!.seal(PeerCodec.encode(m).toByteArray(Charsets.UTF_8))))

    private fun ready(events: MutableList<PeerEvent>) {
        phase = Phase.READY
        events += PeerEvent.Ready
        events += encrypted(hello)
    }

    private fun close(reason: CloseReason, events: MutableList<PeerEvent>) {
        phase = Phase.CLOSED
        events += PeerEvent.Closed(reason)
    }

    private fun onHandshake(frame: ByteArray, events: MutableList<PeerEvent>) {
        try {
            val m = PeerJson.parse(String(frame, Charsets.UTF_8)) as? Map<*, *> ?: return close(CloseReason.PROTOCOL, events)
            val bekleyen = bekleyenTaahhut
            if (bekleyen != null) return onAc(m, bekleyen, events)
            if (m["t"] != "hs") return close(CloseReason.PROTOCOL, events)
            val v = (m["v"] as? Number)?.toInt()
            peerVersion = v
            if (role == PeerRole.TELEFON) {
                // v2 isteyen telefon sessizce v1'e DUSMEZ (bolum 25).
                if (v2 && v == 1) return close(CloseReason.MAC_ESKI, events)
                if (v != (if (v2) 2 else 1)) return close(CloseReason.VERSION, events)
            } else if (v != 1 && v != 2) return close(CloseReason.VERSION, events)
            if (m["rol"] != (if (role == PeerRole.MAC) PeerRole.TELEFON else PeerRole.MAC).wire) return close(CloseReason.ROLE, events)
            val pub = Base64.getDecoder().decode(m["pub"] as? String ?: return close(CloseReason.PROTOCOL, events))
            if (!P256.isValidPoint(pub)) return close(CloseReason.PROTOCOL, events)
            // Yalniz v2 telefonun hs'i taahhut tasir; digerleri nonce. Ikisi birden ya da eksigi: protokol hatasi.
            val taahhutlu = role == PeerRole.MAC && v == 2
            if (m.containsKey("nonce") == taahhutlu || m.containsKey("taahhut") != taahhutlu) return close(CloseReason.PROTOCOL, events)
            val deger = Base64.getDecoder().decode(m[if (taahhutlu) "taahhut" else "nonce"] as? String ?: return close(CloseReason.PROTOCOL, events))
            if (deger.size != (if (taahhutlu) 32 else 16)) return close(CloseReason.PROTOCOL, events)
            pinli = kume.any { it.contentEquals(pub) }
            // Dinleyen rol: yeni es kabulu kapaliysa (kume bos olsa bile, ornegin esles ekrani kapali) bilinmeyen anahtar
            // KEY_CHANGED ile kapanir; ayri bir neden yok, uygulama kapanisi yeniEsKabul'e bakarak aciklar.
            // Dinleyen rol: kumede olmayan anahtar yalniz yeni es kabulu aciksa gecer; baglanan rol: beklenen anahtardan baskasi kapanir.
            if (!pinli && (if (role == PeerRole.MAC) !yeniEsKabul else kume.isNotEmpty())) return close(CloseReason.KEY_CHANGED, events)
            if (qr != null && !qr.pk.contentEquals(pub)) return close(CloseReason.QR_MISMATCH, events)
            val ad = m["ad"] as? String ?: ""

            if (role == PeerRole.TELEFON) {
                if (v2) events += duz(mapOf("t" to "hs.ac", "nonce" to b64.encodeToString(ownNonce)))
                return kur(pub, ad, deger, events)
            }
            // Pinsiz telefon taahhutsuz geldi: kod akisi baslamaz (masaustunde QR eslesme yok).
            if (!taahhutlu && !pinli) return close(CloseReason.TAAHHUTSUZ, events)
            events += duz(hsNonceli(v!!))
            if (taahhutlu) bekleyenTaahhut = Bekleyen(pub, deger, ad) else kur(pub, ad, deger, events)
        } catch (e: PeerProtocolException) {
            close(CloseReason.PROTOCOL, events)
        } catch (e: IllegalArgumentException) {
            close(CloseReason.PROTOCOL, events)
        } catch (e: java.security.GeneralSecurityException) {
            close(CloseReason.CRYPTO, events)
        } catch (e: PeerCryptoException) {
            close(CloseReason.CRYPTO, events)
        }
    }

    /** Mac rolu: telefon nonce'unu acar; taahhut tutmazsa kod gosterilmeden kapanir. */
    private fun onAc(m: Map<*, *>, b: Bekleyen, events: MutableList<PeerEvent>) {
        if (m["t"] != "hs.ac" || m.containsKey("pub") || m.containsKey("taahhut")) return close(CloseReason.PROTOCOL, events)
        val nonce = Base64.getDecoder().decode(m["nonce"] as? String ?: return close(CloseReason.PROTOCOL, events))
        if (nonce.size != 16) return close(CloseReason.PROTOCOL, events)
        if (!PeerTaahhut.uyuyor(b.taahhut, b.pub, nonce)) return close(CloseReason.CRYPTO, events)
        bekleyenTaahhut = null
        kur(b.pub, b.ad, nonce, events)
    }

    /** Anahtarlari turetir ve el sikismayi bitirir (bolum 4). */
    private fun kur(pub: ByteArray, ad: String, peerNonce: ByteArray, events: MutableList<PeerEvent>) {
        peerPub = pub
        peerName = ad
        val secret = P256.ecdh(ownPrivate, P256.publicFromX963(pub))
        val keys = if (role == PeerRole.MAC) {
            PeerKdf.derive(secret, ownPublic, pub, ownNonce, peerNonce)
        } else {
            PeerKdf.derive(secret, pub, ownPublic, peerNonce, ownNonce)
        }
        sessionKeyMaterial = AktarCrypto.sessionMaterial(keys)
        if (role == PeerRole.MAC) {
            sealer = PeerSealer(keys.macToPhone); opener = PeerOpener(keys.phoneToMac)
        } else {
            sealer = PeerSealer(keys.phoneToMac); opener = PeerOpener(keys.macToPhone)
        }
        if (pinli) {
            ready(events)
        } else if (qr != null) {
            // SAS beklenmez: ilk sifreli mesaj kanit; Mac dogrularsa esles.tamam yollar.
            phase = Phase.AWAIT_QR
            events += encrypted(EslesQrKanit(EslesKanit.hesapla(qr.jeton, ownPublic, pub)))
        } else {
            phase = Phase.AWAIT_SAS
            events += PeerEvent.SasRequired(keys.sas)
        }
    }

    /** Onay beklerken gelen mesaj tutulur; tavan asilirsa oturum kapanir (onaysiz karsi taraf bellegi sisiremesin). */
    private fun beklet(m: PeerMessage, bayt: Int, events: MutableList<PeerEvent>) {
        pendingBytes += bayt
        if (pending.size >= BEKLEYEN_ADET || pendingBytes > BEKLEYEN_BAYT) { pending.clear(); return close(CloseReason.PROTOCOL, events) }
        pending += m
    }

    private fun onEncrypted(frame: ByteArray, events: MutableList<PeerEvent>) {
        val plain = try {
            opener!!.open(frame)
        } catch (e: PeerCryptoException) {
            return close(CloseReason.CRYPTO, events)
        }
        val msg = try {
            PeerCodec.decode(String(plain, Charsets.UTF_8))
        } catch (e: PeerProtocolException) {
            return close(CloseReason.PROTOCOL, events)
        }
        if (phase == Phase.AWAIT_QR) {
            when {
                msg is EslesTamam -> {
                    events += PeerEvent.Paired(peerPub!!, peerName)
                    ready(events)
                    pending.forEach { events += PeerEvent.Received(it) }
                    pending.clear()
                }
                msg is PeerMessage.Err && msg.kod == "esles_red" -> { pending.clear(); close(CloseReason.QR_REJECTED, events) }
                else -> beklet(msg, plain.size, events)
            }
            return
        }
        if (phase == Phase.AWAIT_SAS) beklet(msg, plain.size, events) else events += PeerEvent.Received(msg)
    }
}
