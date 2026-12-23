package com.nabiz.android.dosya

import com.nabiz.android.peer.DosyaOge
import java.io.File

/**
 * Telefonun dosyalarina goz at (docs/protokol.md bolum 19.1): yol guvenligi ve sayfali liste. Saf JVM (java.io), testli.
 * Kok disi, `..` ve Android/data | Android/obb yollari reddedilir (sembolik baglanti dahil: kanonik yol kokun altinda kalmali).
 */
object FileBrowse {
    const val DEFAULT_PAGE = 200
    const val MAX_PAGE = 500
    const val MAX_REQUEST_PATHS = 200
    const val MAX_REQUEST_FILES = 2000

    /** Goreli yolu parcalara boler; `..`, `.` ya da NUL iceriyorsa null. Bastaki/sondaki `/` ve cift `/` yok sayilir. */
    fun segments(rel: String): List<String>? {
        if (rel.contains('\u0000')) return null
        val parts = rel.split('/', '\\').filter { it.isNotEmpty() }
        if (parts.any { it == ".." || it == "." }) return null
        return parts
    }

    /** `Android/data` ve `Android/obb` (ve altlari) yasak. */
    fun forbidden(parts: List<String>): Boolean =
        parts.size >= 2 && parts[0].equals("Android", ignoreCase = true) &&
            (parts[1].equals("data", ignoreCase = true) || parts[1].equals("obb", ignoreCase = true))

    /** Goreli yol -> kok altindaki dosya; guvensizse null. */
    fun resolve(root: File, rel: String): File? {
        val parts = segments(rel) ?: return null
        if (forbidden(parts)) return null
        val f = if (parts.isEmpty()) root else File(root, parts.joinToString("/"))
        return try {
            val rc = root.canonicalFile
            val fc = f.canonicalFile
            val ok = fc == rc || fc.path.startsWith(rc.path + File.separator)
            // Sembolik baglanti ile yasak klasore kacis da kanonik yolda yakalanir.
            if (!ok) null
            else {
                val relCanon = fc.relativeTo(rc).path.split(File.separatorChar).filter { it.isNotEmpty() }
                if (forbidden(relCanon)) null else f
            }
        } catch (_: Exception) { null }
    }

    fun clampPage(adet: Int?): Int = (adet ?: DEFAULT_PAGE).coerceIn(1, MAX_PAGE)

    data class Page(val toplam: Int, val ogeler: List<DosyaOge>, val ofset: Int, val son: Boolean)

    /** Klasorler once, sonra ada gore (buyuk/kucuk harf duyarsiz). Yasak girdiler listelenmez. */
    fun sortedChildren(dir: File, relParts: List<String>): List<File> {
        val all = dir.listFiles().orEmpty().filter { !forbidden(relParts + it.name) }
        return all.sortedWith(compareBy<File>({ !it.isDirectory }, { it.name.lowercase() }, { it.name }))
    }

    /** `mimeOf`: dosya adindan MIME (Android'de MimeTypeMap; testte sahte). */
    fun page(dir: File, rel: String, ofset: Int?, adet: Int?, mimeOf: (String) -> String? = { null }): Page {
        val parts = segments(rel).orEmpty()
        val list = sortedChildren(dir, parts)
        val off = (ofset ?: 0).coerceIn(0, list.size)
        val n = clampPage(adet)
        val slice = list.drop(off).take(n)
        val items = slice.map { f ->
            val dirFlag = f.isDirectory
            DosyaOge(
                ad = f.name, klasor = dirFlag, boyut = if (dirFlag) null else f.length(),
                degisme = f.lastModified() / 1000, tur = if (dirFlag) null else mimeOf(f.name),
            )
        }
        return Page(list.size, items, off, off + slice.size >= list.size)
    }

    data class Expanded(val files: List<File>, val truncated: Boolean)

    /** `dosya.iste` yollari -> gonderilecek dosyalar: klasor ozyinelemeli, en cok [MAX_REQUEST_FILES]; guvensiz/yok olanlar atlanir. */
    fun expand(root: File, paths: List<String>): Expanded {
        val out = LinkedHashMap<String, File>()
        var truncated = false
        // Kok icindeki sembolik baglanti dongusu (a -> .) sonsuz ozyineleme yapmasin: her kanonik klasor bir kez.
        val gezilen = HashSet<String>()
        fun walk(f: File, relParts: List<String>) {
            if (out.size >= MAX_REQUEST_FILES) { truncated = true; return }
            if (f.isDirectory) {
                if (relParts.size > 64 || !gezilen.add(try { f.canonicalPath } catch (_: Exception) { return })) return
                for (c in sortedChildren(f, relParts)) {
                    if (out.size >= MAX_REQUEST_FILES) { truncated = true; return }
                    // Sembolik baglanti kokun disina cikiyorsa atlanir.
                    val safe = resolve(root, (relParts + c.name).joinToString("/")) ?: continue
                    walk(safe, relParts + c.name)
                }
            } else if (f.isFile) out[f.canonicalPath] = f
        }
        for (p in paths.take(MAX_REQUEST_PATHS)) {
            val f = resolve(root, p) ?: continue
            if (!f.exists()) continue
            walk(f, segments(p).orEmpty())
        }
        return Expanded(out.values.toList(), truncated)
    }
}

/** Kucuk resim JPEG'i en cok [maxBytes] olana dek kaliteyi dusurur. `compress(kalite)` JPEG baytlarini uretir. */
object ThumbFit {
    const val MAX_BYTES = 32 * 1024
    private val QUALITIES = intArrayOf(80, 65, 50, 40, 30, 20)

    /** Sigan ilk sonuc; hic sigmazsa null (cagiran kucuk boyutla yeniden dener). */
    fun fit(maxBytes: Int = MAX_BYTES, compress: (Int) -> ByteArray?): ByteArray? {
        for (q in QUALITIES) {
            val b = compress(q) ?: return null
            if (b.size <= maxBytes) return b
        }
        return null
    }
}
