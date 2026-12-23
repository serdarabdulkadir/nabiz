package com.nabiz.desktop

import com.nabiz.android.peer.BatteryStats
import com.nabiz.android.peer.CpuStats
import com.nabiz.android.peer.DiskStats
import com.nabiz.android.peer.MemStats
import com.nabiz.android.peer.NetStats
import com.nabiz.android.peer.SensorStats
import com.nabiz.android.peer.Snapshot
import oshi.SystemInfo
import java.io.File
import kotlin.math.roundToInt

/**
 * Bu bilgisayarin durumu (OSHI). Snapshot semasi protokol bolum 7 ile ayni; okunamayan alan null kalir (uydurma yok).
 * `sample()` ardisik cagrilar arasindaki farktan CPU ve ag hizini hesaplar; tek iplikten cagrilir.
 */
class Olcum {
    private val si = SystemInfo()
    private val hal = si.hardware
    private val os = si.operatingSystem
    private val cpu = hal.processor
    private var prevTicks: LongArray? = null
    private var prevCoreTicks: Array<LongArray>? = null
    private var prevNet: Pair<Long, Long>? = null
    private var prevNetNs = 0L

    val model: String? by lazy {
        try {
            val cs = hal.computerSystem
            listOf(cs.manufacturer, cs.model).filter { it.isNotBlank() && !it.equals("unknown", true) && !it.contains("To be filled", true) }
                .joinToString(" ").takeIf { it.isNotBlank() }
        } catch (_: Exception) { null }
    }

    @Synchronized
    fun sample(): Snapshot {
        val ts = System.currentTimeMillis() / 1000
        return Snapshot(
            ts = ts,
            cpu = safe { cpuStats() },
            mem = safe { hal.memory.let { MemStats(it.total - it.available, it.total) } },
            disk = safe { diskStats() },
            battery = safe { battery() },
            net = safe { net() },
            uptime = safe { os.systemUptime.takeIf { it > 0 } },
            sensor = safe { sensor() },
        )
    }

    private fun cpuStats(): CpuStats? {
        val ticks = cpu.systemCpuLoadTicks
        val core = cpu.processorCpuLoadTicks
        val p = prevTicks
        val pc = prevCoreTicks
        prevTicks = ticks; prevCoreTicks = core
        if (p == null || pc == null || pc.size != core.size) return null
        val total = (cpu.getSystemCpuLoadBetweenTicks(p) * 100).roundToInt().coerceIn(0, 100)
        val cores = cpu.getProcessorCpuLoadBetweenTicks(pc).map { (it * 100).roundToInt().coerceIn(0, 100) }
        return CpuStats(total, cores)
    }

    private fun diskStats(): DiskStats? {
        // Sistem birimi: Windows'ta sistem surucusu, Linux'ta kok.
        val root = if (Platform.isWindows) File(System.getenv("SystemDrive")?.let { "$it\\" } ?: "C:\\") else File("/")
        val total = root.totalSpace
        if (total <= 0) return null
        return DiskStats(total - root.usableSpace, total)
    }

    private fun battery(): BatteryStats? {
        val ps = hal.powerSources.firstOrNull { it.maxCapacity > 0 || it.remainingCapacityPercent > 0 } ?: return null
        val level = (ps.remainingCapacityPercent * 100).roundToInt()
        if (level !in 0..100) return null
        val charging = ps.isCharging || ps.isPowerOnLine
        val health = if (ps.designCapacity > 0 && ps.maxCapacity > 0) ((ps.maxCapacity * 100.0) / ps.designCapacity).roundToInt().coerceIn(0, 100) else null
        val minutes = ps.timeRemainingEstimated.takeIf { !charging && it > 0 }?.let { (it / 60).roundToInt() }
        val cycles = ps.cycleCount.takeIf { it > 0 }
        val temp = ps.temperature.takeIf { it > 0 }
        return BatteryStats(level, charging, health, cycles, minutes, temp)
    }

    private fun net(): NetStats? {
        var up = 0L; var down = 0L
        for (n in hal.getNetworkIFs(false)) {
            n.updateAttributes()
            up += n.bytesSent; down += n.bytesRecv
        }
        val now = System.nanoTime()
        val prev = prevNet
        val dt = (now - prevNetNs) / 1e9
        prevNet = up to down; prevNetNs = now
        if (prev == null || dt <= 0.2) return null
        return NetStats(((up - prev.first).coerceAtLeast(0) / dt).toLong(), ((down - prev.second).coerceAtLeast(0) / dt).toLong())
    }

    private fun sensor(): SensorStats? {
        val s = hal.sensors
        val t = s.cpuTemperature.takeIf { it > 1.0 && it < 150.0 }
        val fans = s.fanSpeeds.filter { it > 0 }
        // gucW: OSHI sistem watt'i vermez; yazilmaz.
        return SensorStats(t, fans).takeIf { !it.isEmpty }
    }

    private inline fun <T> safe(f: () -> T?): T? = try { f() } catch (_: Throwable) { null }
}
