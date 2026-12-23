package com.nabiz.android.ui

import android.provider.Settings
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.platform.LocalContext
import com.nabiz.android.ui.theme.NabizMotion

/** Ortak hareket egrisi: tasarim sistemi yayi (0,35 sn / 0,82). Tek kaynak NabizMotion. */
object Motion {
    const val DAMPING = NabizMotion.DAMPING
    const val stiffness = NabizMotion.STIFFNESS
    fun <T> spring() = NabizMotion.spring<T>()
}

/**
 * Az hareket: sistemde "Animasyonlari kaldir" ya da animator olcegi 0 ise true.
 * Compose bu olcege zaten uyar (yay aninda biter); kayma / olcek gibi yer degistiren hareketler ayrica kapatilir.
 */
@Composable
fun reduceMotion(): Boolean {
    val ctx = LocalContext.current
    return remember(ctx) {
        runCatching { Settings.Global.getFloat(ctx.contentResolver, Settings.Global.ANIMATOR_DURATION_SCALE, 1f) == 0f }.getOrDefault(false)
    }
}

/** Basilabilir oge: basinca yay ile 0,96 olcek, ripple yok. Az harekette olcek yok. */
@Composable
fun Modifier.pressable(scale: Float = 0.96f, enabled: Boolean = true, onClick: () -> Unit): Modifier {
    val source = remember { MutableInteractionSource() }
    val pressed by source.collectIsPressedAsState()
    val reduced = reduceMotion()
    val s by animateFloatAsState(if (pressed && enabled && !reduced) scale else 1f, Motion.spring(), label = "press")
    return this
        .graphicsLayer { scaleX = s; scaleY = s }
        .clickable(interactionSource = source, indication = null, enabled = enabled, onClick = onClick)
}
