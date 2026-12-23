package com.nabiz.android.localsend

import com.nabiz.android.peer.toHexLower
import java.net.HttpURLConnection
import java.net.URL
import java.security.MessageDigest
import java.security.cert.CertificateException
import java.security.cert.X509Certificate
import javax.net.ssl.HttpsURLConnection
import javax.net.ssl.SSLContext
import javax.net.ssl.SSLSocketFactory
import javax.net.ssl.X509TrustManager

/**
 * LocalSend https hedefleri kendinden imzali sertifika kullanir: sertifika zinciri dogrulanmaz, ama ilk (yaprak) sertifikanin
 * SHA-256 (DER) degeri cihazin duyurdugu `fingerprint` ile eslesmelidir (hex, buyuk/kucuk harf duyarsiz). Eslesmezse baglanilmaz.
 */
object LsTls {
    fun fingerprint(der: ByteArray): String = MessageDigest.getInstance("SHA-256").digest(der).toHexLower()

    fun matches(expected: String, der: ByteArray): Boolean {
        val e = expected.trim().replace(":", "")
        return e.isNotEmpty() && e.equals(fingerprint(der), ignoreCase = true)
    }

    private class PinTrust(private val expected: String) : X509TrustManager {
        override fun checkClientTrusted(chain: Array<X509Certificate>?, authType: String?) { throw CertificateException("istemci sertifikasi beklenmiyor") }
        override fun checkServerTrusted(chain: Array<X509Certificate>?, authType: String?) {
            val leaf = chain?.firstOrNull() ?: throw CertificateException("sertifika yok")
            if (!matches(expected, leaf.encoded)) throw CertificateException("parmak izi uyusmuyor")
        }
        override fun getAcceptedIssuers(): Array<X509Certificate> = emptyArray()
    }

    fun socketFactory(expectedFingerprint: String): SSLSocketFactory {
        val ctx = SSLContext.getInstance("TLS")
        ctx.init(null, arrayOf(PinTrust(expectedFingerprint)), null)
        return ctx.socketFactory
    }

    /**
     * URL'ye baglanti acar; https ise parmak izi sabitlenir. Duz http yalniz yerel ag adresine (LsYerelAg) ve ham soket
     * istemcisiyle (platform cleartext politikasi kapali); yerel degilse IOException.
     */
    fun open(url: URL, expectedFingerprint: String): HttpURLConnection {
        if (url.protocol.equals("http", ignoreCase = true)) {
            if (!LsYerelAg.yerelMi(url.host)) throw java.io.IOException("yerel ag disi sifresiz hedef reddedildi")
            return LsDuzHttpConnection(url).apply { instanceFollowRedirects = false }
        }
        if (!url.protocol.equals("https", ignoreCase = true)) throw java.io.IOException("desteklenmeyen sema")
        val c = url.openConnection() as HttpURLConnection
        c.instanceFollowRedirects = false   // yonlendirme pinlenen hedeften (ve https'ten) cikaramasin
        if (c is HttpsURLConnection) {
            c.sslSocketFactory = socketFactory(expectedFingerprint)
            c.hostnameVerifier = javax.net.ssl.HostnameVerifier { _, _ -> true }   // adres IP; kimlik parmak iziyle dogrulanir
        }
        return c
    }
}
