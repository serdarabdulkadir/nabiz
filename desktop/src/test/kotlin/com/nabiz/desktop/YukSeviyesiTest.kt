package com.nabiz.desktop

import com.nabiz.desktop.ui.yukSeviyesi
import org.junit.Assert.assertEquals
import org.junit.Test

class YukSeviyesiTest {
    @Test fun doluPilKirmiziDegildir() {
        assertEquals(0, yukSeviyesi(1f, azKotu = true))
        assertEquals(1, yukSeviyesi(0.2f, azKotu = true))
        assertEquals(2, yukSeviyesi(0.05f, azKotu = true))
    }
    @Test fun doluDiskKirmizidir() {
        assertEquals(2, yukSeviyesi(0.95f)); assertEquals(1, yukSeviyesi(0.8f)); assertEquals(0, yukSeviyesi(0.5f))
    }
}
