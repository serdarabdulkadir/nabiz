package com.nabiz.android.aktar

import android.graphics.PixelFormat
import android.provider.Settings
import android.view.Gravity
import android.view.WindowManager
import androidx.compose.runtime.mutableStateOf
import androidx.compose.ui.platform.ComposeView
import androidx.compose.ui.platform.ViewCompositionStrategy
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleOwner
import androidx.lifecycle.LifecycleRegistry
import androidx.lifecycle.setViewTreeLifecycleOwner
import androidx.savedstate.SavedStateRegistry
import androidx.savedstate.SavedStateRegistryController
import androidx.savedstate.SavedStateRegistryOwner
import androidx.savedstate.setViewTreeSavedStateRegistryOwner
import com.nabiz.android.NabizApp
import com.nabiz.android.ui.BaloncukKatman
import com.nabiz.android.ui.theme.NabizTheme
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.launch

/**
 * Gelen istek baloncugu (ekranin ustunde cam kart): on plan servisinden (`NabizService`) WindowManager TYPE_APPLICATION_OVERLAY + ComposeView.
 * Gorunme kosulu: ayar acik + "Diger uygulamalarin ustunde goster" izni var + uygulama ekranda degil (ekrandaysa uygulama ici kart).
 * Izin yoksa gorunmez; `AktarManager` heads-up bildirimi yedek olarak atar (`baloncukAktif`).
 */
class BaloncukHost(private val app: NabizApp, private val scope: CoroutineScope) {
    private val wm = app.getSystemService(WindowManager::class.java)
    private var view: ComposeView? = null
    private var owner: Sahip? = null
    private val ogeler = mutableStateOf<List<BaloncukOge>>(emptyList())
    private var job: Job? = null

    /** ComposeView icin yasam dongusu + durum kaydi sahibi (servis penceresinde Activity yok). */
    private class Sahip : LifecycleOwner, SavedStateRegistryOwner {
        private val reg = LifecycleRegistry(this)
        private val ssc = SavedStateRegistryController.create(this)
        override val lifecycle: Lifecycle get() = reg
        override val savedStateRegistry: SavedStateRegistry get() = ssc.savedStateRegistry
        init {
            ssc.performRestore(null)
            reg.currentState = Lifecycle.State.RESUMED
        }
        fun bitir() { reg.currentState = Lifecycle.State.DESTROYED }
    }

    fun start() {
        if (job != null) return
        job = scope.launch {
            combine(app.baloncuk.ogeler, app.aktarSettings.baloncuk, app.planda) { o, on, planda ->
                if (on && !planda && Settings.canDrawOverlays(app)) o else emptyList()
            }.collect { l ->
                ogeler.value = l
                if (l.isEmpty()) kaldir() else ekle()
            }
        }
    }

    fun stop() {
        job?.cancel(); job = null
        kaldir()
    }

    private fun ekle() {
        if (view != null) return
        val sahip = Sahip()
        val v = ComposeView(app).apply {
            setViewTreeLifecycleOwner(sahip)
            setViewTreeSavedStateRegistryOwner(sahip)
            setViewCompositionStrategy(ViewCompositionStrategy.DisposeOnDetachedFromWindow)
            setContent { NabizTheme { BaloncukKatman(ogeler.value) } }
        }
        val lp = WindowManager.LayoutParams(
            WindowManager.LayoutParams.MATCH_PARENT, WindowManager.LayoutParams.WRAP_CONTENT,
            WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or WindowManager.LayoutParams.FLAG_NOT_TOUCH_MODAL or WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN,
            PixelFormat.TRANSLUCENT,
        ).apply {
            gravity = Gravity.TOP
            y = durumCubuguPx()
        }
        try {
            wm.addView(v, lp)
            view = v; owner = sahip
        } catch (e: Exception) {
            // Izin sonradan alindiysa (BadTokenException vb.) sessizce vazgec; bildirim yedegi zaten devrede degil, bir sonraki olayda yeniden denenir.
            android.util.Log.w("NabizBaloncuk", "overlay eklenemedi", e)
            sahip.bitir()
        }
    }

    private fun kaldir() {
        val v = view ?: return
        try { wm.removeView(v) } catch (_: Exception) { }
        owner?.bitir()
        view = null; owner = null
    }

    private fun durumCubuguPx(): Int {
        val r = app.resources
        val id = r.getIdentifier("status_bar_height", "dimen", "android")
        return if (id > 0) r.getDimensionPixelSize(id) else 0
    }
}
