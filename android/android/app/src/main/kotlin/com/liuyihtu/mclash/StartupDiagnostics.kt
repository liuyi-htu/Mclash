package com.liuyihtu.mclash

import java.io.File

internal object StartupDiagnostics {
    private val url = Regex("""(?i)\b[a-z][a-z0-9+.-]*://[^\s"'<>]+""")
    private val credential = Regex("""(?i)\b(?:bearer|basic)\s+\S+|\b(?:api[-_]?key|access[-_]?token|pwd|authorization|cookie)\s*[:=]\s*[^\r\n]+""")
    private val controller = Regex("""(?:localhost|[0-9.]+|\[[a-fA-F0-9:]+]|\*):[0-9]{1,5}""")

    fun sanitize(text: String): String =
        credential.replace(redactSensitiveText(url.replace(text, "<url>")), "<redacted>")

    fun item(read: () -> String): String = try {
        sanitize(read())
    } catch (error: Exception) {
        // YAML parse messages can include the entire offending line.
        "读取失败（${error.javaClass.simpleName}）"
    }

    fun listener(runtime: File): String = item {
        if (!runtime.isFile) return@item "runtime.yaml 尚未生成"
        val settings = CoreConnectionSettings.fromRuntime(runtime)
        val address = settings.controller.takeIf { controller.matches(it) } ?: "不可用"
        val port = settings.mixedPort.takeIf { it in 1..65535 } ?: "不可用"
        "externalController=$address\nmixed-port: $port"
    }
}
