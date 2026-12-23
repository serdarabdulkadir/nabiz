package com.nabiz.android.dosya

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File

class FileBrowseTest {
    @get:Rule val tmp = TemporaryFolder()

    private fun tree(): File {
        val root = tmp.newFolder("root")
        File(root, "DCIM/Camera").mkdirs()
        File(root, "Android/data/com.x").mkdirs()
        File(root, "Android/obb").mkdirs()
        File(root, "Android/media").mkdirs()
        File(root, "Download").mkdirs()
        File(root, "Zebra.txt").writeText("z")
        File(root, "alfa.txt").writeText("aa")
        File(root, "DCIM/Camera/IMG_1.jpg").writeText("img")
        return root
    }

    @Test fun rejectsTraversalAndForbidden() {
        val root = tree()
        assertNull(FileBrowse.resolve(root, "../etc"))
        assertNull(FileBrowse.resolve(root, "DCIM/../../x"))
        assertNull(FileBrowse.resolve(root, "DCIM/./Camera"))
        assertNull(FileBrowse.resolve(root, "Android/data"))
        assertNull(FileBrowse.resolve(root, "android/DATA/com.x"))
        assertNull(FileBrowse.resolve(root, "/Android/obb"))
        assertNull(FileBrowse.resolve(root, "a\u0000b"))
        assertNotNull(FileBrowse.resolve(root, "Android/media"))
    }

    @Test fun acceptsRootAndNormalPaths() {
        val root = tree()
        assertEquals(root, FileBrowse.resolve(root, ""))
        assertEquals(root, FileBrowse.resolve(root, "/"))
        assertTrue(FileBrowse.resolve(root, "DCIM//Camera/")!!.isDirectory)
    }

    @Test fun symlinkEscapeRejected() {
        val root = tree()
        val outside = tmp.newFolder("outside")
        val link = File(root, "kacis")
        try { java.nio.file.Files.createSymbolicLink(link.toPath(), outside.toPath()) } catch (_: Exception) { return }
        assertNull(FileBrowse.resolve(root, "kacis"))
        val toData = File(root, "veri")
        java.nio.file.Files.createSymbolicLink(toData.toPath(), File(root, "Android/data").toPath())
        assertNull(FileBrowse.resolve(root, "veri"))
    }

    @Test fun foldersFirstThenNameAndHidesForbidden() {
        val root = tree()
        val p = FileBrowse.page(root, "", null, null)
        assertEquals(listOf("Android", "DCIM", "Download", "alfa.txt", "Zebra.txt"), p.ogeler.map { it.ad })
        assertTrue(p.son); assertEquals(5, p.toplam)
        assertNull(p.ogeler[0].boyut); assertEquals(2L, p.ogeler[3].boyut)
        val android = FileBrowse.page(File(root, "Android"), "Android", null, null)
        assertEquals(listOf("media"), android.ogeler.map { it.ad })
    }

    @Test fun pagingBounds() {
        val root = tmp.newFolder("p")
        repeat(7) { File(root, "f$it.txt").writeText("x") }
        val a = FileBrowse.page(root, "", 0, 3)
        assertEquals(3, a.ogeler.size); assertFalse(a.son); assertEquals(7, a.toplam)
        val b = FileBrowse.page(root, "", 6, 3)
        assertEquals(1, b.ogeler.size); assertTrue(b.son)
        val past = FileBrowse.page(root, "", 99, 3)
        assertTrue(past.ogeler.isEmpty()); assertTrue(past.son); assertEquals(7, past.ofset)
        assertEquals(500, FileBrowse.clampPage(9999)); assertEquals(1, FileBrowse.clampPage(0)); assertEquals(200, FileBrowse.clampPage(null))
        assertEquals("text/plain", FileBrowse.page(root, "", 0, 1) { "text/plain" }.ogeler[0].tur)
    }

    @Test fun expandRecursiveSkipsForbidden() {
        val root = tree()
        File(root, "Download/a/b").mkdirs()
        File(root, "Download/a/b/c.txt").writeText("c")
        File(root, "Download/d.txt").writeText("d")
        val ex = FileBrowse.expand(root, listOf("Download", "alfa.txt", "../x", "Android/data", "yok.txt", "alfa.txt"))
        assertEquals(setOf("c.txt", "d.txt", "alfa.txt"), ex.files.map { it.name }.toSet())
        assertEquals(3, ex.files.size); assertFalse(ex.truncated)
    }

    @Test fun expandCapsAt2000() {
        val root = tmp.newFolder("big")
        repeat(FileBrowse.MAX_REQUEST_FILES + 5) { File(root, "f$it").writeText("") }
        val ex = FileBrowse.expand(root, listOf(""))
        assertEquals(FileBrowse.MAX_REQUEST_FILES, ex.files.size); assertTrue(ex.truncated)
    }

    @Test fun thumbFitReducesQuality() {
        val calls = ArrayList<Int>()
        val r = ThumbFit.fit(1000) { q -> calls += q; ByteArray(if (q > 50) 2000 else 900) }
        assertEquals(900, r!!.size); assertEquals(listOf(80, 65, 50), calls)
        assertNull(ThumbFit.fit(10) { ByteArray(100) })
        assertNull(ThumbFit.fit { null })
    }
}
