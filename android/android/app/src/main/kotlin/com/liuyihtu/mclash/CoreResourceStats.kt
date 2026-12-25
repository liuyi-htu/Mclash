package com.liuyihtu.mclash

import android.content.Context
import android.system.Os
import android.system.OsConstants
import java.io.File
import java.net.HttpURLConnection
import java.net.Proxy
import java.net.URL
import org.json.JSONObject

/** Reads Mihomo core memory (bytes) and CPU usage (%) on demand when the home card is shown. */
internal object CoreResourceStats {
    private data class CpuSample(val pid: Int, val ticks: Long, val timeNanos: Long)

    private val lock = Any()
    private var previousSample: CpuSample? = null

    fun reset() {
        synchronized(lock) {
            previousSample = null
        }
    }

    fun read(context: Context): Map<String, Any?> {
        val vpnRunning = ProxyVpnService.running
        val rootRunning = !vpnRunning && RootCoreProcess.probeRunning()
        if (!vpnRunning && !rootRunning) {
            reset()
            return emptyMap()
        }

        val connection = runCatching {
            if (vpnRunning) {
                MihomoProcess.runningConnection(context)
            } else {
                RootCoreProcess.runningConnection(context)
            }
        }.getOrNull()

        val pid = if (vpnRunning) {
            MihomoProcess.currentPid()
        } else {
            readRootCorePid(context)
        }

        var rssBytes: Long? = null
        var cpuTicks: Long? = null
        if (pid != null && pid > 0) {
            val procResult = readProcMetrics(pid, allowRootFallback = rootRunning)
            rssBytes = procResult.first
            cpuTicks = procResult.second
        }

        val memoryBytes = rssBytes ?: connection?.let(::readControllerMemoryBytes)
        val cpuPercent = if (pid != null && pid > 0 && cpuTicks != null) {
            sampleCpuPercent(pid, cpuTicks, System.nanoTime())
        } else {
            null
        }

        val result = linkedMapOf<String, Any?>()
        if (memoryBytes != null && memoryBytes >= 0L) {
            result["memoryBytes"] = memoryBytes
        }
        if (cpuPercent != null && cpuPercent.isFinite()) {
            result["cpuPercent"] = cpuPercent
        }
        return result
    }

    private fun readRootCorePid(context: Context): Int? = runCatching {
        File(context.filesDir, "mihomo-root/core.pid")
            .takeIf(File::isFile)
            ?.readText(Charsets.UTF_8)
            ?.trim()
            ?.toIntOrNull()
    }.getOrNull()

    private fun readProcMetrics(pid: Int, allowRootFallback: Boolean): Pair<Long?, Long?> {
        val directStat = runCatching { File("/proc/$pid/stat").readText(Charsets.UTF_8) }.getOrNull()
        val directStatus = runCatching { File("/proc/$pid/status").readText(Charsets.UTF_8) }.getOrNull()
        if (directStat != null || directStatus != null) {
            return parseVmRssBytes(directStatus) to parseProcStatTicks(directStat)
        }
        if (!allowRootFallback) return null to null
        val output = runCatching {
            RootShell.run(
                "if [ -r /proc/$pid/stat ]; then " +
                    "printf 'STAT:'; cat /proc/$pid/stat 2>/dev/null; " +
                    "grep -m1 '^VmRSS:' /proc/$pid/status 2>/dev/null || true; fi",
            )
        }.getOrNull() ?: return null to null
        val lines = output.lineSequence().toList()
        val statLine = lines.firstOrNull { it.startsWith("STAT:") }?.removePrefix("STAT:")
        val rssLine = lines.firstOrNull { it.startsWith("VmRSS:") }
        return parseVmRssBytes(rssLine) to parseProcStatTicks(statLine)
    }

    private fun readControllerMemoryBytes(settings: CoreConnectionSettings): Long? = runCatching {
        val host = if (settings.host.contains(':')) "[${settings.host}]" else settings.host
        val conn = URL("http://$host:${settings.port}/memory")
            .openConnection(Proxy.NO_PROXY) as HttpURLConnection
        try {
            if (settings.secret.isNotEmpty()) {
                conn.setRequestProperty("Authorization", "Bearer ${settings.secret}")
            }
            conn.connectTimeout = 800
            conn.readTimeout = 1500
            val line = conn.inputStream.bufferedReader().use { it.readLine() } ?: return@runCatching null
            val json = JSONObject(line)
            if (json.has("inuse") && !json.isNull("inuse")) json.getLong("inuse") else null
        } finally {
            conn.disconnect()
        }
    }.getOrNull()

    private fun sampleCpuPercent(pid: Int, ticks: Long, nowNanos: Long): Double? {
        val previous = synchronized(lock) {
            val prev = previousSample
            previousSample = CpuSample(pid, ticks, nowNanos)
            prev
        }
        if (previous == null || previous.pid != pid) return 0.0
        val clkTck = runCatching { Os.sysconf(OsConstants._SC_CLK_TCK) }.getOrDefault(100L)
        val cpuCount = Runtime.getRuntime().availableProcessors().coerceAtLeast(1)
        return computeCpuPercent(
            prevTicks = previous.ticks,
            nextTicks = ticks,
            elapsedNanos = nowNanos - previous.timeNanos,
            clkTck = clkTck,
            cpuCount = cpuCount,
        )
    }

    internal fun parseProcStatTicks(statText: String?): Long? {
        if (statText.isNullOrBlank()) return null
        val afterComm = statText.substringAfterLast(") ", missingDelimiterValue = "").trim()
        if (afterComm.isEmpty()) return null
        val fields = afterComm.split(Regex("\\s+"))
        // After ") ", field[0] is state (field 3), so utime (14) is index 11 and stime (15) is index 12.
        if (fields.size <= 12) return null
        val utime = fields[11].toLongOrNull() ?: return null
        val stime = fields[12].toLongOrNull() ?: return null
        return utime + stime
    }

    internal fun parseVmRssBytes(statusText: String?): Long? {
        if (statusText.isNullOrBlank()) return null
        val match = Regex("""(?im)^VmRSS:\s*(\d+)\s*kB\b""").find(statusText) ?: return null
        val kb = match.groupValues[1].toLongOrNull() ?: return null
        return kb * 1024L
    }

    internal fun computeCpuPercent(
        prevTicks: Long,
        nextTicks: Long,
        elapsedNanos: Long,
        clkTck: Long = 100L,
        cpuCount: Int = 1,
    ): Double {
        if (elapsedNanos <= 0L || clkTck <= 0L || cpuCount <= 0) return 0.0
        val deltaTicks = (nextTicks - prevTicks).coerceAtLeast(0L)
        val elapsedSeconds = elapsedNanos.toDouble() / 1_000_000_000.0
        val cpuSeconds = deltaTicks.toDouble() / clkTck.toDouble()
        return ((cpuSeconds / elapsedSeconds) / cpuCount.toDouble() * 100.0).coerceIn(0.0, 100.0)
    }
}
