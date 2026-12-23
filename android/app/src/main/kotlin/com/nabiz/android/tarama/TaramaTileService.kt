package com.nabiz.android.tarama

import com.nabiz.android.dil.t
import android.app.PendingIntent
import android.graphics.drawable.Icon
import android.os.Build
import android.service.quicksettings.Tile
import android.service.quicksettings.TileService
import com.nabiz.android.R

/** Hizli Ayarlar kutucugu "Belge tara" (bolum 22.2): tarayiciyi acar, PDF Mac'e gider. */
class TaramaTileService : TileService() {
    override fun onStartListening() {
        super.onStartListening()
        qsTile?.apply {
            label = t("Belge tara")
            icon = Icon.createWithResource(this@TaramaTileService, R.drawable.ic_act_tara)
            state = Tile.STATE_INACTIVE
            updateTile()
        }
    }

    override fun onClick() {
        super.onClick()
        val i = TaramaActivity.intent(this, istek = false)
        if (Build.VERSION.SDK_INT >= 34) {
            startActivityAndCollapse(PendingIntent.getActivity(this, 21, i, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE))
        } else {
            @Suppress("DEPRECATION", "StartActivityAndCollapseDeprecated") startActivityAndCollapse(i)
        }
    }
}
