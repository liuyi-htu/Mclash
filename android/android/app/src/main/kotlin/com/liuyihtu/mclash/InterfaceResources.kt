package com.liuyihtu.mclash

import android.content.Context
import android.content.res.Configuration
import android.graphics.Paint
import android.graphics.Typeface
import org.json.JSONObject
import java.io.File
import java.util.Locale

internal fun hasChineseInterfaceFont(): Boolean {
    val paint = Paint().apply {
        typeface = Typeface.SANS_SERIF
        textLocale = Locale.SIMPLIFIED_CHINESE
    }
    return "简体中文网络设置规则".all { paint.hasGlyph(it.toString()) }
}

// Read the same persisted selection as Flutter so services can resolve language
// even when the app's activity is closed.
internal fun Context.interfaceResources(): Context {
    val preference = runCatching {
        JSONObject(File(filesDir, "appearance.json").readText()).optString("language")
    }.getOrNull()
    val locale = when (preference) {
        "simplifiedChinese" -> Locale.SIMPLIFIED_CHINESE
        "english" -> Locale.ENGLISH
        else -> {
            val systemLocales = resources.configuration.locales
            val systemLocale = (0 until systemLocales.size()).asSequence()
                .map(systemLocales::get)
                .firstOrNull { it.language == "en" || it.language == "zh" }
                ?: Locale.ENGLISH
            if (systemLocale.language == "zh" && !hasChineseInterfaceFont()) {
                Locale.ENGLISH
            } else {
                systemLocale
            }
        }
    }
    return createConfigurationContext(Configuration(resources.configuration).apply {
        setLocale(if (locale.language == "zh") Locale.SIMPLIFIED_CHINESE else Locale.ENGLISH)
    })
}
