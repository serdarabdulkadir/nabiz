package com.nabiz.desktop

import java.io.File
import java.net.InetAddress
import java.nio.file.Files
import java.nio.file.StandardCopyOption
import java.nio.file.attribute.PosixFilePermissions

/** Isletim sistemi farklari: veri klasoru, indirilenler, gizli dosya yazimi, cihaz adi. */
object Platform {
    private val osName = System.getProperty("os.name").orEmpty().lowercase()
    val isWindows = osName.contains("win")
    val isLinux = osName.contains("linux")

    /** `hello.platform` degeri (protokol bolum 7). Rol yine `mac` (sunucu) kalir. */
    val wire: String = when {
        isWindows -> "windows"
        isLinux -> "linux"
        else -> "linux" // Gelistirme Mac'inde calistirma: Mac uygulamasi mac/ altinda; burada masaustu davranisi.
    }

    const val APP_VERSION = "0.19.0" // scripts/surum-esitle.sh yazar

    /** Kullanici veri klasoru: Windows %APPDATA%\Nabiz, Linux $XDG_CONFIG_HOME/nabiz (yoksa ~/.config/nabiz). */
    val dataDir: File by lazy {
        val home = System.getProperty("user.home")
        val dir = when {
            isWindows -> File(System.getenv("APPDATA") ?: "$home\\AppData\\Roaming", "Nabiz")
            isLinux -> File(System.getenv("XDG_CONFIG_HOME")?.takeIf { it.isNotBlank() } ?: "$home/.config", "nabiz")
            else -> File(home, "Library/Application Support/Nabiz-Desktop")
        }
        dir.mkdirs()
        restrictDir(dir)
        dir
    }

    /** Gelen dosyalar: Indirilenler/Nabiz (Linux'ta XDG_DOWNLOAD_DIR varsa o). */
    val downloadDir: File by lazy {
        val home = System.getProperty("user.home")
        val base = if (isLinux) linuxDownloadDir(home) else File(home, "Downloads")
        File(base, "Nabız")
    }

    private fun linuxDownloadDir(home: String): File {
        System.getenv("XDG_DOWNLOAD_DIR")?.takeIf { it.isNotBlank() }?.let { return File(it) }
        val cfg = File(System.getenv("XDG_CONFIG_HOME")?.takeIf { it.isNotBlank() } ?: "$home/.config", "user-dirs.dirs")
        if (cfg.isFile) {
            cfg.readLines().firstOrNull { it.startsWith("XDG_DOWNLOAD_DIR=") }?.let { line ->
                val v = line.substringAfter('=').trim().trim('"').replace("\$HOME", home)
                if (v.isNotBlank()) return File(v)
            }
        }
        return File(home, "Downloads")
    }

    val deviceName: String by lazy {
        val env = if (isWindows) System.getenv("COMPUTERNAME") else System.getenv("HOSTNAME")
        env?.takeIf { it.isNotBlank() } ?: try { InetAddress.getLocalHost().hostName.substringBefore('.') } catch (_: Exception) { null } ?: "Bilgisayar"
    }

    /**
     * Gizli dosyayi atomik yazar ve yalniz kullaniciya acik birakir (POSIX: 0600). Windows'ta POSIX izni yok:
     * dosya zaten kullanici profilinde (%APPDATA%), ayrica herkes icin okuma/yazma kapatilir.
     */
    fun writeSecret(file: File, bytes: ByteArray) {
        file.parentFile?.mkdirs()
        val tmp = File(file.parentFile, file.name + ".tmp")
        tmp.delete()
        tmp.createNewFile()
        restrictFile(tmp)
        tmp.writeBytes(bytes)
        Files.move(tmp.toPath(), file.toPath(), StandardCopyOption.REPLACE_EXISTING, StandardCopyOption.ATOMIC_MOVE)
        restrictFile(file)
    }

    private fun restrictFile(f: File) {
        try {
            Files.setPosixFilePermissions(f.toPath(), PosixFilePermissions.fromString("rw-------"))
        } catch (_: UnsupportedOperationException) {
            f.setReadable(false, false); f.setReadable(true, true)
            f.setWritable(false, false); f.setWritable(true, true)
        } catch (_: Exception) { }
    }

    private fun restrictDir(d: File) {
        try { Files.setPosixFilePermissions(d.toPath(), PosixFilePermissions.fromString("rwx------")) } catch (_: Exception) { }
    }
}
