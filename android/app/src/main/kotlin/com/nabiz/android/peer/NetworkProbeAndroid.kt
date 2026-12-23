package com.nabiz.android.peer

import android.content.Context
import android.net.ConnectivityManager
import android.net.NetworkCapabilities

/** ConnectivityManager ile ag durumu: internet var mi, Wi-Fi (ya da ethernet) var mi. */
class AndroidNetworkProbe(context: Context) : NetworkProbe {
    private val cm = context.applicationContext.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager

    private fun caps(): NetworkCapabilities? = try { cm.activeNetwork?.let { cm.getNetworkCapabilities(it) } } catch (_: Exception) { null }

    override fun hasNetwork(): Boolean = caps()?.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET) == true

    override fun hasWifi(): Boolean {
        val c = caps() ?: return false
        return c.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) || c.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET)
    }
}
