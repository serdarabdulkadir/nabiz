package com.nabiz.android.kolay

import com.nabiz.android.dil.t
import android.app.PendingIntent
import android.content.Intent
import android.graphics.drawable.Icon
import android.os.Build
import android.service.quicksettings.Tile
import android.service.quicksettings.TileService
import com.nabiz.android.R

/** Hizli Ayarlar kutucugu "Panoyu Mac'e gönder" (bolum 18.1): gorunmez PanoActivity'yi acar. */
class PanoTileService : TileService() {
    override fun onStartListening() {
        super.onStartListening()
        qsTile?.apply {
            label = t("Panoyu Mac'e gönder")
            icon = Icon.createWithResource(this@PanoTileService, R.drawable.ic_act_pano)
            state = Tile.STATE_INACTIVE
            updateTile()
        }
    }

    override fun onClick() {
        super.onClick()
        val i = Intent(this, PanoActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        if (Build.VERSION.SDK_INT >= 34) {
            startActivityAndCollapse(PendingIntent.getActivity(this, 4, i, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE))
        } else {
            @Suppress("DEPRECATION", "StartActivityAndCollapseDeprecated") startActivityAndCollapse(i)
        }
    }
}
