package com.nabiz.android.kamera

import com.nabiz.android.dil.t
import android.Manifest
import android.app.NotificationManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Bundle
import android.widget.Toast
import androidx.activity.ComponentActivity
import androidx.activity.result.contract.ActivityResultContracts
import androidx.core.content.ContextCompat
import com.nabiz.android.NabizApp
import com.nabiz.android.peer.KameraAc
import com.nabiz.android.peer.KameraDurum

/** Gorunmez etkinlik: kamera iznini baglaminda ister ve bekleyen `kamera.ac` istegini on planda baslatir. */
class KameraIzinActivity : ComponentActivity() {
    private val izin = registerForActivityResult(ActivityResultContracts.RequestPermission()) { ok ->
        if (ok) baslat() else {
            val app = application as NabizApp
            (app.dalga3.bekleyenAc?.es ?: app.client.hedef)?.let { app.client.send(it, KameraDurum(acik = false, hata = "izin_yok")) }
            Toast.makeText(this, t("Kamera izni verilmedi"), Toast.LENGTH_SHORT).show()
            finish()
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        getSystemService(NotificationManager::class.java)?.cancel(Dalga3Yonetici.NOTIF_ISTEK)
        if (savedInstanceState != null) return
        if (ContextCompat.checkSelfPermission(this, Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED) baslat()
        else izin.launch(Manifest.permission.CAMERA)
    }

    private fun baslat() {
        val app = application as NabizApp
        val bekleyen = app.dalga3.bekleyenAc
        val es = bekleyen?.es ?: app.client.hedef ?: run { finish(); return }
        val m = bekleyen?.mesaj ?: KameraAc("arka", 1080, 30)
        app.dalga3.bekleyenAc = null
        try { KameraService.baslat(app, es, m) } catch (e: Exception) {
            android.util.Log.w("NabizKamera", "servis baslatilamadi", e)
            app.client.send(es, KameraDurum(acik = false, hata = "desteklenmiyor"))
        }
        finish()
    }

    companion object {
        fun intent(ctx: Context): Intent = Intent(ctx, KameraIzinActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
    }
}
