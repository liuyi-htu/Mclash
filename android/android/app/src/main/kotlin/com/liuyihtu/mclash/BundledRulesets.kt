package com.liuyihtu.mclash

import android.content.Context
import java.io.File
import java.io.FileNotFoundException

internal object BundledRulesets {
    val DEFAULT_FILES = listOf(
        "geosite-ai.mrs",
        "geosite-youtube.mrs",
        "geosite-telegram.mrs",
        "geoip-telegram.mrs",
        "geosite-google.mrs",
        "geosite-cn.mrs",
        "geosite-non-cn.mrs",
        "geoip-cn.mrs",
    )

    fun install(context: Context, home: File) {
        installFrom(home) { fileName -> context.assets.open("ruleset/$fileName") }
    }

    @Synchronized
    internal fun installFrom(home: File, openAsset: (String) -> java.io.InputStream) {
        val rulesetDir = File(home, "ruleset").apply { mkdirs() }
        for (fileName in DEFAULT_FILES) {
            val target = File(rulesetDir, fileName)
            if (target.isFile && target.length() > 0L) continue
            var temporary: File? = null
            try {
                openAsset(fileName).use { input ->
                    val temp = File.createTempFile(".$fileName.", ".tmp", rulesetDir)
                    temporary = temp
                    temp.outputStream().use { output -> input.copyTo(output) }
                }
                val temp = requireNotNull(temporary)
                require(temp.length() > 0L) { "内置规则集 $fileName 为空" }
                if (!temp.renameTo(target)) {
                    temp.copyTo(target, overwrite = true)
                    temp.delete()
                }
            } catch (_: FileNotFoundException) {
                temporary?.delete()
                // Source-only local builds may omit generated workflow assets.
                continue
            } catch (cause: Throwable) {
                temporary?.delete()
                error("无法安装内置规则集 $fileName：${cause.message}")
            }
        }
    }
}
