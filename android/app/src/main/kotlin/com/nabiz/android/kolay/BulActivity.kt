package com.nabiz.android.kolay

import com.nabiz.android.dil.t
import android.os.Build
import android.os.Bundle
import android.view.KeyEvent
import android.view.MotionEvent
import android.view.WindowManager
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.layout.Row
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.nabiz.android.NabizApp
import com.nabiz.android.ui.pressable
import com.nabiz.android.ui.theme.NabizTheme
import com.nabiz.android.ui.theme.NabizType
import com.nabiz.android.ui.theme.nabiz

/** Telefonu bul tam ekran sayfasi: kilit ekraninin ustunde acilir; herhangi bir tus ya da dokunus durdurur. */
class BulActivity : ComponentActivity() {
    private val bul get() = (application as NabizApp).kolay.bul

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (Build.VERSION.SDK_INT >= 27) { setShowWhenLocked(true); setTurnScreenOn(true) }
        else @Suppress("DEPRECATION") window.addFlags(WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED or WindowManager.LayoutParams.FLAG_TURN_SCREEN_ON)
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        setContent {
            NabizTheme {
                val aktif by bul.aktif.collectAsStateWithLifecycle()
                LaunchedEffect(aktif) { if (!aktif) finish() }
                val c = MaterialTheme.nabiz
                Box(Modifier.fillMaxSize().background(c.bg), contentAlignment = Alignment.Center) {
                    Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(24.dp)) {
                        Text(t("Mac telefonunu arıyor"), style = NabizType.title, color = c.text)
                        Row {
                            com.nabiz.android.ui.PrimaryButton(t("Durdur"), Modifier.padding(horizontal = 40.dp)) { bul.dur(true) }
                        }
                    }
                }
            }
        }
    }

    override fun dispatchTouchEvent(ev: MotionEvent): Boolean {
        if (ev.action == MotionEvent.ACTION_DOWN) bul.dur(true)
        return super.dispatchTouchEvent(ev)
    }

    override fun dispatchKeyEvent(event: KeyEvent): Boolean {
        if (event.action == KeyEvent.ACTION_DOWN) bul.dur(true)
        return super.dispatchKeyEvent(event)
    }
}
