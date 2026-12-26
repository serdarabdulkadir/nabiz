package com.nabiz.desktop

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.nio.file.Files

class TekKopyaTest {
    @Test fun ikinciKopyaAcilmazVeIlkineIstekBirakir() {
        val d = Files.createTempDirectory("nabiz-tek").toFile()
        val ilk = TekKopya(d); val ikinci = TekKopya(d)
        assertTrue(ilk.al())
        assertFalse(ilk.istekVar())
        assertFalse(ikinci.al())
        ikinci.goster()
        assertTrue(ilk.istekVar())
        assertFalse(ilk.istekVar())
        ilk.birak()
        assertTrue(ikinci.al())
        ikinci.birak()
        d.deleteRecursively()
    }
}
