package com.liuyihtu.mclash

import android.content.Context
import android.util.Log
import java.io.File
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

internal object StartupLog {
    private fun file(context: Context): File =
        File(context.filesDir, "runtime/startup.log")

    private fun enabled(context: Context): Boolean =
        AppPreferences(context).debugLoggingEnabled

    @Synchronized
    fun reset(context: Context) {
        runCatching {
            if (!enabled(context)) return@runCatching
            val target = file(context)
            target.parentFile?.mkdirs()
            target.writeText("${timestamp()} info  log reset\n", Charsets.UTF_8)
        }.onFailure { Log.w("Mclash", "failed to reset app log", it) }
    }

    @Synchronized
    fun append(context: Context, message: String, level: String = "info") {
        // Diagnostics must not abort startup rollback or native resource cleanup.
        runCatching {
            if (!enabled(context)) return@runCatching
            val target = file(context)
            target.parentFile?.mkdirs()
            val normalizedLevel = level.lowercase(Locale.US).padEnd(5)
            target.appendText("${timestamp()} $normalizedLevel ${redactSensitiveText(message)}\n", Charsets.UTF_8)
            DebugLogLimits.trim(target)
        }.onFailure { Log.w("Mclash", "failed to append app log", it) }
    }

    /** Records critical abnormal-exit events even when verbose debug logging is off. */
    @Synchronized
    fun appendCritical(context: Context, message: String) {
        runCatching {
            val target = file(context)
            target.parentFile?.mkdirs()
            target.appendText("${timestamp()} error ${redactSensitiveText(message)}\n", Charsets.UTF_8)
            DebugLogLimits.trim(target)
        }.onFailure { Log.w("Mclash", "failed to append critical app log", it) }
    }

    @Synchronized
    fun read(context: Context, maxLines: Int = 250): String {
        val target = file(context)
        if (!target.isFile) return "app.log not generated yet"
        return redactSensitiveText(readTailLines(target, maxLines))
            .ifBlank { "app.log is empty" }
    }

    @Synchronized
    fun clear(context: Context) {
        val target = file(context)
        if (!target.exists()) return
        target.writeText("", Charsets.UTF_8)
    }

    private fun timestamp(): String =
        SimpleDateFormat("yyyy-MM-dd HH:mm:ss.SSS", Locale.US).format(Date())
}
