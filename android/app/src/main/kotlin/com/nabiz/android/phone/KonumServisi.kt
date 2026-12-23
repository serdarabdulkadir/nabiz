package com.nabiz.android.phone

import android.Manifest
import android.annotation.SuppressLint
import android.content.Context
import android.content.pm.PackageManager
import android.os.BatteryManager
import androidx.core.content.ContextCompat
import com.google.android.gms.location.CurrentLocationRequest
import com.google.android.gms.location.LocationServices
import com.google.android.gms.location.Priority
import com.google.android.gms.tasks.CancellationTokenSource
import com.nabiz.android.peer.Konum
import com.nabiz.android.peer.PeerMessage
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withTimeoutOrNull
import kotlin.coroutines.resume

/**
 * Bolum 23.4: Mac'in `konum.iste` istegine tek seferlik guncel konum (FusedLocation).
 * Arka plan konumu istenmez; uygulama on planda degilken sistem konumu vermeyebilir (o zaman `zaman_asimi`).
 * Konum diske yazilmaz, gunluge yazilmaz.
 */
class KonumServisi(context: Context) {
    private val app = context.applicationContext

    @SuppressLint("MissingPermission")
    suspend fun yanit(id: Long?): PeerMessage {
        if (ContextCompat.checkSelfPermission(app, Manifest.permission.ACCESS_FINE_LOCATION) != PackageManager.PERMISSION_GRANTED) {
            return PeerMessage.Err("izin_yok", "konum", id)
        }
        val client = LocationServices.getFusedLocationProviderClient(app)
        val cts = CancellationTokenSource()
        val req = CurrentLocationRequest.Builder()
            .setPriority(Priority.PRIORITY_HIGH_ACCURACY)
            .setMaxUpdateAgeMillis(15_000)
            .setDurationMillis(ZAMAN_ASIMI_MS)
            .build()
        val loc = try {
            withTimeoutOrNull(ZAMAN_ASIMI_MS) {
                suspendCancellableCoroutine<android.location.Location?> { cont ->
                    client.getCurrentLocation(req, cts.token)
                        .addOnSuccessListener { if (cont.isActive) cont.resume(it) }
                        .addOnFailureListener { if (cont.isActive) cont.resume(null) }
                        .addOnCanceledListener { if (cont.isActive) cont.resume(null) }
                    cont.invokeOnCancellation { cts.cancel() }
                }
            }
        } catch (_: SecurityException) {
            return PeerMessage.Err("izin_yok", "konum", id)
        } catch (_: Exception) { null }
        if (loc == null) { cts.cancel(); return PeerMessage.Err("zaman_asimi", "konum", id) }
        val pil = (app.getSystemService(Context.BATTERY_SERVICE) as? BatteryManager)
            ?.getIntProperty(BatteryManager.BATTERY_PROPERTY_CAPACITY)?.takeIf { it in 0..100 }
        return Konum(loc.latitude, loc.longitude, loc.accuracy.toDouble(), loc.time / 1000, pil, id)
    }

    companion object { const val ZAMAN_ASIMI_MS = 30_000L }
}
