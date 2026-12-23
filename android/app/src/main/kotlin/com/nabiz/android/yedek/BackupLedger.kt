package com.nabiz.android.yedek

import android.content.ContentValues
import android.content.Context
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteOpenHelper

/**
 * Gonderilmis ogelerin yerel kaydi (SQLite). Imza `_ID:boyut:DATE_MODIFIED`; imlec geri sarilsa bile ayni dosya tekrar yollanmaz.
 * `deneme` tablosu basarisiz denemeleri sayar; [BackupRules.MAX_ATTEMPTS]'e ulasan oge atlanir.
 */
class BackupLedger(context: Context) : SQLiteOpenHelper(context.applicationContext, "nabiz_yedek.db", null, 1), SentStore {
    override fun onCreate(db: SQLiteDatabase) {
        db.execSQL("CREATE TABLE gonderilen (sig TEXT PRIMARY KEY, ts INTEGER NOT NULL)")
        db.execSQL("CREATE TABLE deneme (sig TEXT PRIMARY KEY, ad TEXT NOT NULL, sayi INTEGER NOT NULL)")
    }

    override fun onUpgrade(db: SQLiteDatabase, oldVersion: Int, newVersion: Int) {}

    @Synchronized override fun isSent(sig: String): Boolean =
        readableDatabase.rawQuery("SELECT 1 FROM gonderilen WHERE sig = ? LIMIT 1", arrayOf(sig)).use { it.moveToFirst() }

    @Synchronized override fun markSent(sigs: Collection<String>) {
        val db = writableDatabase
        db.beginTransaction()
        try {
            val now = System.currentTimeMillis() / 1000
            for (s in sigs) {
                db.insertWithOnConflict("gonderilen", null, ContentValues().apply { put("sig", s); put("ts", now) }, SQLiteDatabase.CONFLICT_IGNORE)
                db.delete("deneme", "sig = ?", arrayOf(s))
            }
            db.setTransactionSuccessful()
        } finally { db.endTransaction() }
    }

    @Synchronized override fun attempts(sig: String): Int =
        readableDatabase.rawQuery("SELECT sayi FROM deneme WHERE sig = ?", arrayOf(sig)).use { if (it.moveToFirst()) it.getInt(0) else 0 }

    @Synchronized override fun recordFailure(sig: String, name: String): Int {
        val n = attempts(sig) + 1
        writableDatabase.insertWithOnConflict(
            "deneme", null, ContentValues().apply { put("sig", sig); put("ad", name); put("sayi", n) }, SQLiteDatabase.CONFLICT_REPLACE,
        )
        return n
    }

    @Synchronized override fun skipped(): List<SkippedItem> {
        val out = ArrayList<SkippedItem>()
        readableDatabase.rawQuery("SELECT sig, ad, sayi FROM deneme WHERE sayi >= ? ORDER BY ad", arrayOf(BackupRules.MAX_ATTEMPTS.toString())).use {
            while (it.moveToNext()) out += SkippedItem(it.getString(0), it.getString(1), it.getInt(2))
        }
        return out
    }
}
