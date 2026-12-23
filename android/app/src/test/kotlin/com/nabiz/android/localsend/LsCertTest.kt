package com.nabiz.android.localsend

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import java.io.ByteArrayInputStream
import java.io.File
import java.nio.file.Files
import java.security.MessageDigest
import java.security.cert.CertificateFactory
import java.security.cert.X509Certificate
import java.time.Instant
import javax.security.auth.x500.X500Principal

class LsCertTest {
    private fun parse(der: ByteArray) = CertificateFactory.getInstance("X.509").generateCertificate(ByteArrayInputStream(der)) as X509Certificate
    private fun cn(p: X500Principal) = p.getName(X500Principal.RFC2253).removePrefix("CN=")

    @Test fun derParsesAndVerifies() {
        val now = Instant.parse("2026-11-26T10:20:30Z")
        val pair = LsCert.generate("Ayşe Telefonu", now)
        val c = parse(pair.der)
        c.verify(pair.keys.public)
        assertArrayEquals(pair.der, c.encoded)
        assertArrayEquals(pair.keys.public.encoded, c.publicKey.encoded)
        assertEquals(3, c.version)
        assertTrue(c.serialNumber.signum() > 0)
        assertEquals("1.2.840.10045.4.3.2", c.sigAlgOID)
        assertEquals(null, c.sigAlgParams)
        assertEquals("Ayşe Telefonu", cn(c.subjectX500Principal))
        assertEquals(c.subjectX500Principal, c.issuerX500Principal)
        assertEquals(Instant.parse("2026-11-25T10:20:30Z"), c.notBefore.toInstant())
        assertEquals(Instant.parse("2036-11-26T10:20:30Z"), c.notAfter.toInstant())
        c.checkValidity(java.util.Date.from(now))
    }

    @Test fun datesFrom2050UseGeneralizedTime() {
        val c = parse(LsCert.generate("x", Instant.parse("2045-06-01T00:00:00Z")).der)
        assertEquals(Instant.parse("2055-06-01T00:00:00Z"), c.notAfter.toInstant())
        assertEquals(0x17, LsDer.time(Instant.parse("2049-12-31T23:59:59Z"))[0].toInt())
        assertEquals(0x18, LsDer.time(Instant.parse("2050-01-01T00:00:00Z"))[0].toInt())
    }

    @Test fun blankAndLongNames() {
        assertEquals("Nabiz", cn(parse(LsCert.generate("  ").der).subjectX500Principal))
        assertEquals("a".repeat(64), cn(parse(LsCert.generate("a".repeat(200)).der).subjectX500Principal))
    }

    // --- Kalici kimlik (PKCS12) ----------------------------------------------------------------------------------

    private class Box(var broken: Boolean = false) {
        fun wrap(b: ByteArray) = b.map { (it.toInt() xor 0x5A).toByte() }.toByteArray()
        fun unwrap(b: ByteArray): ByteArray = if (broken) throw java.security.GeneralSecurityException("cozulemiyor") else wrap(b)
    }

    private fun store(dir: File, box: Box) = LsIdentityStore(dir, box::wrap, box::unwrap) { "Tel" }
    private fun tmp() = File(Files.createTempDirectory("lsid").toFile(), "kimlik")

    @Test fun pkcs12RoundTripKeepsFingerprint() {
        val dir = tmp(); val box = Box()
        val a = store(dir, box).loadOrCreate()
        val b = store(dir, box).loadOrCreate()
        assertEquals(a.fingerprint, b.fingerprint)
        assertArrayEquals(a.privateKey.encoded, b.privateKey.encoded)
        val sha = MessageDigest.getInstance("SHA-256").digest(a.certificate.encoded)
        assertEquals(sha.joinToString("") { "%02X".format(it.toInt() and 0xFF) }, a.fingerprint)
        assertEquals(64, a.fingerprint.length)
        assertEquals("Tel", cn(b.certificate.subjectX500Principal))
        b.serverContext()
        assertEquals(setOf("ls_kimlik.p12", "ls_kimlik.parola"), dir.list()!!.toSet())    // gecici dosya kalmaz
    }

    @Test fun corruptStoreOrPasswordRegenerates() {
        val dir = tmp(); val box = Box()
        val a = store(dir, box).loadOrCreate()
        File(dir, "ls_kimlik.p12").writeBytes(byteArrayOf(1, 2, 3))
        val b = store(dir, box).loadOrCreate()
        assertNotEquals(a.fingerprint, b.fingerprint)
        assertEquals(b.fingerprint, store(dir, box).loadOrCreate().fingerprint)

        // Parola cozulemiyor (Keystore anahtari kayboldu) ama yeni parola sarilabiliyor.
        var fail = true
        val c = LsIdentityStore(dir, box::wrap, { if (fail) { fail = false; throw java.security.GeneralSecurityException() } else box.unwrap(it) }).loadOrCreate()
        assertNotEquals(b.fingerprint, c.fingerprint)
        assertEquals(c.fingerprint, store(dir, box).loadOrCreate().fingerprint)
    }

    @Test fun wrapFailureThrows() {
        val dir = tmp()
        try {
            LsIdentityStore(dir, { throw java.security.GeneralSecurityException("keystore yok") }, { it }).loadOrCreate()
            fail()
        } catch (_: java.security.GeneralSecurityException) { }
        assertTrue(dir.list().orEmpty().isEmpty())
    }

    // --- Arayuz kurallari ----------------------------------------------------------------------------------------

    @Test fun subtitleShowsPlainOnlyForHttp() {
        assertEquals("LocalSend", LsText.typeLabel("https"))
        assertEquals("LocalSend · şifresiz", LsText.typeLabel("http"))
    }

    @Test fun ownFingerprintIgnoredCaseInsensitive() {
        val list = LsDeviceList("")
        list.selfFingerprint = "ABCDEF"
        assertEquals(false, list.seen(LsInfo("Ben", "abcdef"), "10.0.0.1", 0))
        assertTrue(list.snapshot().isEmpty())
    }
}
