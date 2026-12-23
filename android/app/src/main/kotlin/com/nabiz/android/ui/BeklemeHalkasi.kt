package com.nabiz.android.ui

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.tween
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.remember
import com.nabiz.android.ui.theme.NabizMotion
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.launch

/** Halka cizim durumu: `baslangic` derece (0 = saat 3), `sweep` derece, `alfa` yay opakligi, `solan` 1 = uclar tam solar. */
data class HalkaDurum(val gorunur: Boolean, val baslangic: Float, val sweep: Float, val alfa: Float, val solan: Float)

// docs/protokol.md bolum 22.0: onay bekleme animasyonu (mesaj yok).
object BeklemeHalkasi {
    const val YAY = 60f
    const val TUR_MS = 1_600
    const val NEFES_MS = 1_200
    private const val UST = -90f

    /** `from` acisindan ileri yonde ilk `UST` (saat 12) esdegerine. */
    fun ileriHedef(from: Float): Float {
        val d = ((UST - from) % 360f + 360f) % 360f
        return from + d
    }

    @Composable
    fun durum(bekliyor: Boolean, progress: Float?, reduced: Boolean): HalkaDurum {
        val bas = remember { Animatable(UST - YAY / 2) }
        val sweep = remember { Animatable(if (progress != null && !bekliyor) 360f * progress else 0f) }
        val solan = remember { Animatable(if (bekliyor) 1f else 0f) }
        val alfa = remember { Animatable(1f) }

        LaunchedEffect(bekliyor, reduced) {
            if (bekliyor) {
                coroutineScope {
                    launch { solan.animateTo(1f, NabizMotion.reduced()) }
                    launch { sweep.animateTo(YAY, if (reduced) NabizMotion.reduced() else NabizMotion.spring()) }
                    if (reduced) {
                        bas.snapTo(UST - YAY / 2)
                        alfa.snapTo(1f)
                        alfa.animateTo(0.4f, infiniteRepeatable(tween(NEFES_MS), RepeatMode.Reverse))
                    } else {
                        alfa.snapTo(1f)
                        while (true) {
                            bas.snapTo(bas.value % 360f)
                            bas.animateTo(bas.value + 360f, tween(TUR_MS, easing = LinearEasing))
                        }
                    }
                }
            } else {
                // Kesintisiz gecis: yay o anki acisindan saat 12'ye ilerler, boyu ilerleme degerine uzar, uclari doluya doner.
                coroutineScope {
                    launch { alfa.animateTo(1f, NabizMotion.reduced()) }
                    launch { solan.animateTo(0f, tween(300)) }
                    launch { sweep.animateTo(360f * (progress ?: 0f), if (reduced) NabizMotion.reduced() else NabizMotion.spring()) }
                    if (reduced) bas.snapTo(UST) else bas.animateTo(ileriHedef(bas.value), NabizMotion.spring())
                }
                bas.snapTo(UST)
            }
        }
        // Bekleme disinda ilerleme degisimi: mevcut halka egrisi.
        LaunchedEffect(progress) {
            if (!bekliyor) sweep.animateTo(360f * (progress ?: 0f), NabizMotion.ring())
        }
        val gorunur = bekliyor || progress != null || sweep.value > 0.5f
        return HalkaDurum(gorunur, bas.value, sweep.value, alfa.value, solan.value)
    }
}
