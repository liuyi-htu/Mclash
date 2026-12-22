package com.liuyihtu.mclash

import java.util.concurrent.TimeUnit

internal object RootShell {
    fun quote(value: String): String = "'" + value.replace("'", "'\\''") + "'"

    fun start(script: String): Process = ProcessBuilder("su", "-c", script)
        .redirectErrorStream(true).start()

    fun run(script: String, timeoutSeconds: Long = 30): String {
        val process = start("timeout -s KILL $timeoutSeconds /system/bin/sh -c ${quote(script)}")
        val output = StringBuilder()
        val reader = Thread({
            runCatching {
                process.inputStream.bufferedReader().useLines { lines ->
                    lines.forEach { line ->
                        synchronized(output) {
                            output.appendLine(line)
                            if (output.length > 32768) output.delete(0, output.length - 32768)
                        }
                    }
                }
            }
        }, "root-shell-output").apply { isDaemon = true; start() }
        try {
            check(process.waitFor(timeoutSeconds + 2, TimeUnit.SECONDS)) {
                "Root 命令超时，请检查 su 授权"
            }
            reader.join(1000)
            val text = synchronized(output) { output.toString() }
            check(process.exitValue() == 0) { text.ifBlank { "Root 命令执行失败：${process.exitValue()}" } }
            return text
        } finally {
            if (process.isAlive) process.destroyForcibly()
        }
    }

    fun requireLegacyProxyStopped(context: android.content.Context) {
        val legacy = java.io.File(context.filesDir.parentFile?.parentFile,
            "com.liuyihtu.mclash.root/files/mihomo")
        run("""
            if [ -r ${quote(java.io.File(legacy, "ready").absolutePath)} ]; then
                case "${'$'}(cat ${quote(java.io.File(legacy, "ready").absolutePath)})" in
                    starting|ready|stopping|cleanup_failed)
                        echo '请先在旧版 Mclash Root 中停止代理并完成规则清理'
                        exit 1 ;;
                esac
            fi
        """.trimIndent(), 5)
    }

    fun requireRoot(): String = run("""
        set -eu
        [ "${'$'}(id -u)" = 0 ] || { echo '请授予 Mclash 超级用户权限'; exit 1; }
        for tool in ip iptables ip6tables iptables-restore ip6tables-restore dumpsys sed awk tr grep sort timeout nohup setsid mkfifo cmp readlink chown mv; do
            command -v "${'$'}tool" >/dev/null || { echo "缺少命令：${'$'}tool"; exit 1; }
        done
        iptables -w 5 -t mangle -S OUTPUT >/dev/null || { echo '无法访问 IPv4 mangle 表'; exit 1; }
        iptables -w 5 -t nat -S OUTPUT >/dev/null || { echo '无法访问 IPv4 nat 表'; exit 1; }
        ip6tables -w 5 -t filter -S OUTPUT >/dev/null || { echo '无法访问 IPv6 filter 表，不能保证 IPv6 阻断'; exit 1; }
        echo 'Root 授权及系统命令检查通过'
    """.trimIndent())
}
