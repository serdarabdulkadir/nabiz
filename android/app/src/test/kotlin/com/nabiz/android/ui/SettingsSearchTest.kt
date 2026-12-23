package com.nabiz.android.ui

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class SettingsSearchTest {
    private val all = SettingsSearch.all

    @Test fun normalizeFoldsTurkish() {
        assertEquals("isik sogus cicek", SettingsSearch.normalize("  IŞIK  Soğuş ÇİÇEK "))
        assertEquals("macten", SettingsSearch.normalize("Mac'ten"))
    }

    @Test fun emptyQueryGivesNothing() {
        assertTrue(SettingsSearch.filter(all, "   ").isEmpty())
    }

    @Test fun matchesTitleWithoutDiacritics() {
        val r = SettingsSearch.filter(all, "fotograf")
        assertTrue(r.any { it.id == "y_ac" })
        assertTrue(r.any { it.id == SettingsSearch.pageId(SettingsPage.YEDEK) })
    }

    @Test fun matchesDescription() {
        val r = SettingsSearch.filter(all, "tailscale")
        assertEquals("adres", r.first().id)
    }

    @Test fun allWordsMustMatch() {
        val r = SettingsSearch.filter(all, "ekran sormadan")
        assertEquals(listOf("k_ekran_sor"), r.map { it.id })
    }

    @Test fun titlePrefixFirst() {
        val r = SettingsSearch.filter(all, "sms")
        assertEquals("p_sms", r.first().id)
    }

    @Test fun alertRulesIndexed() {
        val r = SettingsSearch.filter(all, "pil azaldı")
        assertEquals(2, r.count { it.page == SettingsPage.UYARI })
    }

    @Test fun idsUnique() {
        assertEquals(all.size, all.map { it.id }.toSet().size)
    }

    @Test fun summary() {
        assertEquals("Hepsi kapalı", SettingsSearch.onSummary(0))
        assertEquals("4 açık", SettingsSearch.onSummary(4))
    }
}
