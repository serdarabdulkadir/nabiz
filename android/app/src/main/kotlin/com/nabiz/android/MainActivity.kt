package com.nabiz.android

import android.Manifest
import android.os.Build
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.result.contract.ActivityResultContracts
import android.content.Intent
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.setValue
import com.nabiz.android.alerts.AlertNotifier
import com.nabiz.android.service.NabizService
import com.nabiz.android.ui.NabizRoot
import com.nabiz.android.ui.theme.NabizTheme

class MainActivity : ComponentActivity() {
    private var requestedTab by mutableIntStateOf(-1)

    override fun onStart() {
        super.onStart()
        (application as NabizApp).kolay.onPlanda(true)
        (application as NabizApp).planda.value = true
    }

    override fun onStop() {
        (application as NabizApp).kolay.onPlanda(false)
        (application as NabizApp).planda.value = false
        super.onStop()
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        requestedTab = intent.getIntExtra(AlertNotifier.EXTRA_TAB, -1)
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        // Servis hemen baslar (on plandaki activity'den izinli); izinler istenirken kanal arka planda aranir.
        NabizService.start(this)
        requestedTab = intent?.getIntExtra(AlertNotifier.EXTRA_TAB, -1) ?: -1
        setContent {
            val launcher = rememberLauncherForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) {
                // Bildirim izni sonradan verilirse kart gorunsun diye servis yeniden baslatilir (ayni ornek, tekrar bildirim yollar).
                NabizService.start(this@MainActivity)
            }
            LaunchedEffect(Unit) {
                // Toplu istem yok: yalniz verilmemis olanlar, yalniz bir kez (sonra ilgili ozellik acilirken kendi istemini gosterir).
                if (Build.VERSION.SDK_INT >= 33) {
                    val prefs = getSharedPreferences("izinler", MODE_PRIVATE)
                    val eksik = arrayOf(Manifest.permission.POST_NOTIFICATIONS, Manifest.permission.NEARBY_WIFI_DEVICES)
                        .filter { checkSelfPermission(it) != android.content.pm.PackageManager.PERMISSION_GRANTED }
                    if (eksik.isNotEmpty() && !prefs.getBoolean("ilkIstem", false)) {
                        prefs.edit().putBoolean("ilkIstem", true).apply()
                        launcher.launch(eksik.toTypedArray())
                    }
                }
            }
            NabizTheme { NabizRoot(requestedTab = requestedTab, onTabHandled = { requestedTab = -1 }) }
        }
    }
}
