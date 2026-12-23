package com.nabiz.android.localsend

import java.io.ByteArrayOutputStream
import java.math.BigInteger
import java.security.KeyPair
import java.security.KeyPairGenerator
import java.security.SecureRandom
import java.security.Signature
import java.security.spec.ECGenParameterSpec
import java.time.Instant
import java.time.ZoneOffset
import java.time.format.DateTimeFormatter
import java.util.Locale

/** Elle DER kodlama (yalniz sertifika icin gereken turler). */
internal object LsDer {
    fun tlv(tag: Int, content: ByteArray): ByteArray {
        val out = ByteArrayOutputStream(content.size + 6)
        out.write(tag)
        val n = content.size
        if (n < 128) {
            out.write(n)
        } else {
            val len = BigInteger.valueOf(n.toLong()).toByteArray().dropWhile { it == 0.toByte() }
            out.write(0x80 or len.size)
            len.forEach { out.write(it.toInt()) }
        }
        out.write(content)
        return out.toByteArray()
    }

    private fun join(parts: Array<out ByteArray>): ByteArray {
        val out = ByteArrayOutputStream()
        parts.forEach { out.write(it) }
        return out.toByteArray()
    }

    fun seq(vararg parts: ByteArray): ByteArray = tlv(0x30, join(parts))
    fun set(vararg parts: ByteArray): ByteArray = tlv(0x31, join(parts))
    fun integer(v: BigInteger): ByteArray = tlv(0x02, v.toByteArray())
    fun utf8(s: String): ByteArray = tlv(0x0C, s.toByteArray(Charsets.UTF_8))
    fun bitString(b: ByteArray): ByteArray = tlv(0x03, byteArrayOf(0) + b)

    fun oid(dotted: String): ByteArray {
        val arcs = dotted.split('.').map { it.toLong() }
        val out = ByteArrayOutputStream()
        fun base128(v: Long) {
            var shift = 0
            while (v ushr (shift + 7) != 0L) shift += 7
            while (shift > 0) { out.write(((v ushr shift) and 0x7F).toInt() or 0x80); shift -= 7 }
            out.write((v and 0x7F).toInt())
        }
        base128(arcs[0] * 40 + arcs[1])
        arcs.drop(2).forEach { base128(it) }
        return tlv(0x06, out.toByteArray())
    }

    /** RFC 5280: 2049 ve oncesi UTCTime, 2050 ve sonrasi GeneralizedTime. */
    fun time(t: Instant): ByteArray {
        val z = t.atZone(ZoneOffset.UTC)
        val utc = z.year <= 2049
        val f = DateTimeFormatter.ofPattern(if (utc) "yyMMddHHmmss'Z'" else "yyyyMMddHHmmss'Z'", Locale.ROOT)
        return tlv(if (utc) 0x17 else 0x18, f.format(z).toByteArray(Charsets.US_ASCII))
    }
}

class LsCertPair(val keys: KeyPair, val der: ByteArray)

/** LocalSend icin kendinden imzali X.509 v3 sertifika (EC P-256, ecdsa-with-SHA256, 10 yil). Saf JVM. */
object LsCert {
    private const val OID_ECDSA_SHA256 = "1.2.840.10045.4.3.2"
    private const val OID_CN = "2.5.4.3"
    private const val YEARS = 10L

    fun generate(commonName: String, now: Instant = Instant.now(), random: SecureRandom = SecureRandom()): LsCertPair {
        val keys = KeyPairGenerator.getInstance("EC").apply { initialize(ECGenParameterSpec("secp256r1"), random) }.generateKeyPair()
        var cn = commonName.trim().take(64)                      // X.520 ust siniri
        if (cn.isNotEmpty() && cn.last().isHighSurrogate()) cn = cn.dropLast(1)
        val name = LsDer.seq(LsDer.set(LsDer.seq(LsDer.oid(OID_CN), LsDer.utf8(cn.ifEmpty { "Nabiz" }))))
        val alg = LsDer.seq(LsDer.oid(OID_ECDSA_SHA256))         // parametresiz
        val from = now.minusSeconds(86_400)                      // karsi cihazin saati geride olabilir
        val to = now.atZone(ZoneOffset.UTC).plusYears(YEARS).toInstant()
        val serial = BigInteger(126, random).add(BigInteger.ONE)  // pozitif
        val tbs = LsDer.seq(
            LsDer.tlv(0xA0, LsDer.integer(BigInteger.valueOf(2))),   // v3
            LsDer.integer(serial),
            alg,
            name,
            LsDer.seq(LsDer.time(from), LsDer.time(to)),
            name,
            keys.public.encoded,                                 // SubjectPublicKeyInfo
        )
        val sig = Signature.getInstance("SHA256withECDSA").run {
            initSign(keys.private, random)
            update(tbs)
            sign()
        }
        return LsCertPair(keys, LsDer.seq(tbs, alg, LsDer.bitString(sig)))
    }
}
