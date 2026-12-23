package com.nabiz.android.localsend

import com.nabiz.android.peer.toHexLower
import java.io.ByteArrayInputStream
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.security.KeyFactory
import java.security.KeyStore
import java.security.PrivateKey
import java.security.SecureRandom
import java.security.cert.CertificateFactory
import java.security.cert.X509Certificate
import java.security.spec.PKCS8EncodedKeySpec
import javax.net.ssl.KeyManagerFactory
import javax.net.ssl.SSLContext

/** Cihazin kalici LocalSend TLS kimligi. `fingerprint`: sertifika DER SHA-256, BUYUK harf hex. */
class LsIdentity(val privateKey: PrivateKey, val certificate: X509Certificate) {
    val fingerprint: String = LsTls.fingerprint(certificate.encoded).uppercase()

    /** Sunucu tarafi TLS baglami (istemci sertifikasi istenmez). */
    fun serverContext(): SSLContext {
        val pw = CharArray(0)
        val ks = KeyStore.getInstance("PKCS12").apply {
            load(null, null)
            setKeyEntry(LsIdentityStore.ENTRY, privateKey, pw, arrayOf(certificate))
        }
        val kmf = KeyManagerFactory.getInstance(KeyManagerFactory.getDefaultAlgorithm()).apply { init(ks, pw) }
        return SSLContext.getInstance("TLS").apply { init(kmf.keyManagers, null, null) }
    }
}

/**
 * Kimligi `dir` altinda PKCS12 olarak saklar; rastgele parola `wrap` ile (Android Keystore) sarilip yanina yazilir.
 * Varsa yeniden uretilmez (parmak izi sabit). Dosya bozuksa ya da parola cozulemiyorsa yeniden uretilir.
 * Engelleyicidir: ana is parcacigindan cagirma.
 */
class LsIdentityStore(
    private val dir: File,
    private val wrap: (ByteArray) -> ByteArray,
    private val unwrap: (ByteArray) -> ByteArray,
    private val commonName: () -> String = { "Nabiz" },
) {
    private val storeFile = File(dir, "ls_kimlik.p12")
    private val passFile = File(dir, "ls_kimlik.parola")
    @Volatile private var cached: LsIdentity? = null

    /** Uretilemez / kaydedilemezse hata firlatir (cagiran http'ye duser). */
    @Synchronized fun loadOrCreate(): LsIdentity =
        cached ?: (load() ?: create()).also { cached = it }

    private fun load(): LsIdentity? {
        if (!storeFile.isFile || !passFile.isFile) return null
        return try {
            val pw = unwrap(passFile.readBytes()).toString(Charsets.US_ASCII).toCharArray()
            val ks = KeyStore.getInstance("PKCS12")
            storeFile.inputStream().use { ks.load(it, pw) }
            val key = ks.getKey(ENTRY, pw) as PrivateKey
            val cert = ks.getCertificate(ENTRY) as X509Certificate
            // Depo saglayicisinin anahtar nesnesi yerine varsayilan saglayicininki (TLS yigini ile uyumlu).
            LsIdentity(KeyFactory.getInstance("EC").generatePrivate(PKCS8EncodedKeySpec(key.encoded)), cert)
        } catch (_: Exception) { null }
    }

    private fun create(): LsIdentity {
        val pair = LsCert.generate(commonName())
        val cert = CertificateFactory.getInstance("X.509").generateCertificate(ByteArrayInputStream(pair.der)) as X509Certificate
        cert.verify(pair.keys.public)
        val secret = ByteArray(32).also { SecureRandom().nextBytes(it) }.toHexLower()
        val pw = secret.toCharArray()
        val ks = KeyStore.getInstance("PKCS12").apply {
            load(null, null)
            setKeyEntry(ENTRY, pair.keys.private, pw, arrayOf(cert))
        }
        if (!dir.isDirectory && !dir.mkdirs()) throw IOException("kimlik klasoru acilamadi")
        val storeTmp = File(dir, storeFile.name + ".tmp")
        val passTmp = File(dir, passFile.name + ".tmp")
        try {
            FileOutputStream(storeTmp).use { ks.store(it, pw); it.flush(); it.fd.sync() }
            val wrapped = wrap(secret.toByteArray(Charsets.US_ASCII))
            FileOutputStream(passTmp).use { it.write(wrapped); it.flush(); it.fd.sync() }
            // Iki ad degistirme arasinda kesilirse parola uymaz ve sonraki acilista yeniden uretilir.
            if (!passTmp.renameTo(passFile) || !storeTmp.renameTo(storeFile)) throw IOException("kimlik kaydedilemedi")
        } finally {
            storeTmp.delete()
            passTmp.delete()
        }
        return LsIdentity(pair.keys.private, cert)
    }

    internal companion object {
        const val ENTRY = "nabiz-ls"
    }
}
