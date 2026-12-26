package com.nabiz.desktop

import java.io.File
import java.io.RandomAccessFile
import java.nio.channels.FileLock
import java.nio.channels.OverlappingFileLockException

/** Ayni anda tek kopya: kilit dosyasi surec bitince isletim sistemince birakilir (cokmede takili kalmaz). */
class TekKopya(private val dir: File) {
    private val istek = File(dir, "goster.istek")
    private var kilit: FileLock? = null

    /** Kilidi alir. Baska kopya calisiyorsa false; kilit dosyasi acilamiyorsa uygulama yine acilir. */
    fun al(): Boolean {
        val kanal = try { RandomAccessFile(File(dir, "calisiyor.kilit"), "rw").channel } catch (_: Exception) { return true }
        kilit = try { kanal.tryLock() } catch (_: OverlappingFileLockException) { null } catch (_: Exception) { return true }
        if (kilit == null) { kanal.close(); return false }
        istek.delete()
        return true
    }

    /** Calisan kopyadan penceresini gostermesini ister. */
    fun goster() { try { istek.createNewFile() } catch (_: Exception) { } }

    fun istekVar(): Boolean = istek.exists() && istek.delete()

    fun birak() { kilit?.acquiredBy()?.close(); kilit = null }
}
