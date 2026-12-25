package com.liuyihtu.mclash

import android.content.Context
import java.io.File
import java.net.InetSocketAddress
import java.net.Socket
import java.util.concurrent.TimeUnit

/** Runs the official prebuilt mihomo Android executable shipped in jniLibs. */
internal object MihomoProcess {
    private const val START_TIMEOUT_MS = 90_000L
    internal const val LOW_MEMORY_GOGC = "30"
    internal const val LOW_MEMORY_GOMEMLIMIT = "64MiB"

    internal fun memoryProfileEnv(profile: String): Pair<String, String> =
        when (AppPreferences.normalizeMemoryProfile(profile)) {
            AppPreferences.MEMORY_PROFILE_BALANCED -> "50" to "128MiB"
            AppPreferences.MEMORY_PROFILE_PERFORMANCE -> "100" to "256MiB"
            else -> LOW_MEMORY_GOGC to LOW_MEMORY_GOMEMLIMIT
        }

    internal fun applyMemoryProfileEnv(env: MutableMap<String, String>, profile: String) {
        val (gogc, limit) = memoryProfileEnv(profile)
        env["GOGC"] = gogc
        env["GOMEMLIMIT"] = limit
    }

    internal fun applyLowMemoryEnv(env: MutableMap<String, String>) =
        applyMemoryProfileEnv(env, AppPreferences.MEMORY_PROFILE_LOW)

    private var errorReader: Thread? = null
    private val recentErrors = java.util.ArrayDeque<String>()

    @Volatile
    private var process: Process? = null
    @Volatile
    private var processPid: Int? = null
    private var processCommand: List<String>? = null

    @Synchronized
    fun start(
        context: Context,
        importedConfig: File,
        cancelled: () -> Boolean = { false },
        onExit: (Int) -> Unit = {},
    ): Int {
        require(importedConfig.isFile && importedConfig.length() > 0) {
            "mihomo 配置不存在或为空"
        }
        check(process?.isAlive != true) { "mihomo 已在运行" }

        val binary = File(context.applicationInfo.nativeLibraryDir, "libmihomo.so")
        require(binary.isFile) { "APK 中没有当前 CPU 架构的 mihomo 内核" }
        require(binary.canExecute()) { "mihomo 内核不可执行：${binary.absolutePath}" }

        val home = File(context.filesDir, "mihomo").apply { mkdirs() }
        BundledRulesets.install(context, home)
        BundledDashboard.install(context, home)
        val preferences = AppPreferences(context)
        val debugLoggingEnabled = preferences.debugLoggingEnabled
        // Keep the selected profile unchanged. Create a shared runtime copy.
        val runtimeConfig = prepareRuntimeConfig(
            importedConfig = importedConfig,
            home = home,
            ipv6Enabled = preferences.vpnIpv6Enabled,
            debugLoggingEnabled = debugLoggingEnabled,
            connection = preferences.coreConnectionSettings,
        )
        val connection = CoreConnectionSettings.fromRuntime(runtimeConfig)

        val logFile = File(home, "mihomo.log")
        if (debugLoggingEnabled) {
            logFile.writeText(
                "=== Mclash mihomo start ${System.currentTimeMillis()} ===\n" +
                    "binary=${binary.absolutePath}\n" +
                    "config=${runtimeConfig.absolutePath}\n" +
                    "proxy=127.0.0.1:${connection.mixedPort}\n" +
                    "controller=${connection.controller}\n",
            )
        }

        val processBuilder = ProcessBuilder(
            binary.absolutePath,
            "-d", home.absolutePath,
            "-f", runtimeConfig.absolutePath,
        )
            .directory(home)
            .redirectErrorStream(true)
        applyMemoryProfileEnv(processBuilder.environment(), preferences.coreMemoryProfile)

        processBuilder.redirectOutput(
            if (debugLoggingEnabled) {
                ProcessBuilder.Redirect.appendTo(logFile)
            } else {
                ProcessBuilder.Redirect.PIPE
            },
        )

        errorReader?.join(1000)
        synchronized(recentErrors) { recentErrors.clear() }
        val next = processBuilder.start()
        process = next
        processCommand = processBuilder.command().toList()
        processPid = extractProcessPid(next, processCommand!!)
        if (!debugLoggingEnabled) {
            errorReader = Thread({
                runCatching {
                    next.inputStream.bufferedReader().useLines { lines ->
                        lines.forEach { line ->
                            synchronized(recentErrors) {
                                recentErrors.addLast(line.takeLast(2048))
                                while (recentErrors.size > 40) recentErrors.removeFirst()
                            }
                        }
                    }
                }
            }, "mihomo-error-reader").apply { isDaemon = true; start() }
        }

        next.outputStream.close()
        Thread({
            val code = next.waitFor()
            if (process === next) onExit(code)
        }, "mihomo-exit-waiter").apply { isDaemon = true; start() }
        try {
            waitForPort(
                process = next,
                host = "127.0.0.1",
                port = connection.mixedPort,
                logFile = logFile,
                label = "本地代理端口",
                debugLoggingEnabled = debugLoggingEnabled,
                cancelled = cancelled,
            )
            waitForPort(
                process = next,
                host = "127.0.0.1",
                port = VpnDnsRuntime.SOCKS_PORT,
                logFile = logFile,
                label = "本地 DNS 端口",
                debugLoggingEnabled = debugLoggingEnabled,
                cancelled = cancelled,
            )
            waitForPort(
                process = next,
                host = connection.host,
                port = connection.port,
                logFile = logFile,
                label = "外部控制器",
                debugLoggingEnabled = debugLoggingEnabled,
                cancelled = cancelled,
            )
        } catch (error: Throwable) {
            runCatching { stop() }.onFailure(error::addSuppressed)
            throw error
        }
        return connection.mixedPort
    }

    fun previewConfig(context: Context, source: File): String {
        val home = File(context.filesDir, "mihomo").apply { mkdirs() }
        val candidate = File.createTempFile("preview-", ".yaml", home)
        val preferences = AppPreferences(context)
        return try {
            prepareRuntimeConfig(source, home, preferences.vpnIpv6Enabled,
                preferences.debugLoggingEnabled, candidate, preferences.coreConnectionSettings).readText(Charsets.UTF_8)
        } finally {
            candidate.delete()
        }
    }

    fun validateConfig(context: Context, source: File) {
        val home = File(context.filesDir, "mihomo").apply { mkdirs() }
        BundledRulesets.install(context, home)
        BundledDashboard.install(context, home)
        val candidate = File.createTempFile("validate-", ".yaml", home)
        val diagnostics = File.createTempFile("validate-", ".log", home)
        var validator: Process? = null
        var validatorCommand: List<String>? = null
        try {
            prepareRuntimeConfig(source, home, AppPreferences(context).vpnIpv6Enabled, false, candidate, AppPreferences(context).coreConnectionSettings)
            val binary = File(context.applicationInfo.nativeLibraryDir, "libmihomo.so")
            validatorCommand = listOf(binary.absolutePath, "-t", "-d", home.absolutePath, "-f", candidate.absolutePath)
            val validatorBuilder = ProcessBuilder(validatorCommand)
                .directory(home).redirectErrorStream(true).redirectOutput(diagnostics)
            applyMemoryProfileEnv(validatorBuilder.environment(), AppPreferences(context).coreMemoryProfile)
            validator = validatorBuilder.start()
            check(validator.waitFor(CONFIG_VALIDATION_TIMEOUT_SECONDS, TimeUnit.SECONDS)) { "配置校验超时，原配置未修改" }
            check(validator.exitValue() == 0) {
                "运行配置校验失败（行号对应生成的运行配置，不是编辑器原文）：\n" +
                    redactSensitiveText(readTailLines(diagnostics, 200, maxBytes = 32768))
            }
        } finally {
            try {
                validator?.let { child ->
                    ProcessCleanup.terminate(child, gracefulSeconds = 0,
                        forceFallback = { AndroidProcessTermination.killOwnedChild(child, checkNotNull(validatorCommand)) })
                }
            } finally {
                candidate.delete()
                diagnostics.delete()
            }
        }
    }

    @Synchronized
    fun stop() {
        val current = process ?: return
        ProcessCleanup.terminate(current,
            forceFallback = { AndroidProcessTermination.killOwnedChild(current, checkNotNull(processCommand)) })
        errorReader?.join(1000)
        errorReader = null
        process = null
        processPid = null
        processCommand = null
        CoreResourceStats.reset()
    }

    internal fun currentPid(): Int? = if (process?.isAlive == true) processPid else null

    private fun extractProcessPid(target: Process, command: List<String>): Int? {
        val fromText = Regex("""pid=(\d+)""").find(target.toString())?.groupValues?.get(1)?.toIntOrNull()
        if (fromText != null && fromText > 0) return fromText
        return runCatching {
            AndroidProcessTermination.findOwnedChild(
                File("/proc"),
                android.os.Process.myPid(),
                android.os.Process.myUid(),
                command,
            ).pid
        }.getOrNull()
    }

    fun runningConnection(context: Context): CoreConnectionSettings = CoreConnectionSettings.fromRuntime(File(context.filesDir, "mihomo/runtime.yaml"))

    fun isRunning(): Boolean = process?.isAlive == true

    fun clearDebugLog(context: Context) {
        val logFile = File(context.filesDir, "mihomo/mihomo.log")
        if (logFile.exists()) {
            // Truncate instead of deleting: a running mihomo process may still
            // hold the file descriptor open in append mode.
            logFile.writeText("", Charsets.UTF_8)
        }
    }

    internal fun prepareRuntimeConfig(
        importedConfig: File,
        home: File,
        ipv6Enabled: Boolean,
        debugLoggingEnabled: Boolean,
        output: File = File(home, "runtime.yaml"),
        connection: CoreConnectionSettings = CoreConnectionSettings(),
    ): File {
        connection.validate()
        val controlledKeys = setOf(
            "mixed-port",
            "socks-port",
            "port",
            "redir-port",
            "tproxy-port",
            "allow-lan",
            "ipv6",
            "bind-address",
            "log-level",
            "external-controller",
            "external-controller-tls",
            "external-controller-unix",
            "external-controller-pipe",
            "external-controller-cors",
            "external-controller-routing-mark",
            "external-ui",
            "external-ui-name",
            "external-ui-url",
            "secret",
        )

        val original = SubscriptionConfig.runtimeMetadata(importedConfig.readText(Charsets.UTF_8))

        val ipv6Adjusted = overrideDnsIpv6(original, ipv6Enabled)
        val filtered = removeTopLevelKeys(ipv6Adjusted, controlledKeys).trimEnd()

        val cors = connection.corsConfig()
        val corsOrigins = (cors["allow-origins"] as List<*>)
            .joinToString("\n") { "    - '${it.toString().replace("'", "''")}'" }
        val corsPrivate = cors["allow-private-network"]
        val staged = buildString {
            append(filtered)
            if (filtered.isNotEmpty()) append('\n')
            append(
                """
                # Injected by Mclash for Android VpnService.
                mixed-port: ${connection.mixedPort}
                allow-lan: false
                ipv6: $ipv6Enabled
                bind-address: 127.0.0.1
                log-level: ${if (debugLoggingEnabled) "debug" else "error"}
                external-controller: '${connection.controller}'
                secret: '${connection.secret.replace("'", "''")}'
                external-ui: dashboard
                external-controller-cors:
                  allow-origins:
                """.trimIndent(),
            )
            append('\n')
            append(corsOrigins)
            append('\n')
            append("  allow-private-network: ")
            append(corsPrivate)
            append('\n')
        }
        val finalYaml = VpnDnsRuntime.build(staged, ipv6Enabled)
        writeFileAtomically(output, finalYaml.toByteArray(Charsets.UTF_8))
        return output
    }

    private fun overrideDnsIpv6(yaml: String, enabled: Boolean): String {
        val lines = yaml.lines()
        val output = mutableListOf<String>()
        var index = 0

        while (index < lines.size) {
            val line = lines[index]
            val trimmed = line.trimStart()
            val isTopLevelDns = line.isNotBlank() &&
                line.firstOrNull()?.isWhitespace() == false &&
                !trimmed.startsWith("#") &&
                line.substringBefore(':', missingDelimiterValue = "").trim() == "dns"

            if (!isTopLevelDns) {
                output += line
                index++
                continue
            }

            val inlineValue = line.substringAfter(':').trim()
            if (inlineValue.startsWith("{") && inlineValue.endsWith("}")) {
                val ipv6Pattern = Regex("""(?i)(\bipv6\s*:\s*)(true|false|yes|no|on|off|1|0)""")
                output += if (inlineValue == "{}") {
                    "${line.substringBefore(':')}: {ipv6: $enabled}"
                } else if (ipv6Pattern.containsMatchIn(line)) {
                    line.replace(ipv6Pattern) { match ->
                        "${match.groupValues[1]}$enabled"
                    }
                } else {
                    line.replaceFirst("{", "{ ipv6: $enabled,")
                }
                index++
                continue
            }

            if (inlineValue.isNotEmpty()) {
                output += line
                index++
                continue
            }

            var childIndentation = 2
            var probe = index + 1
            while (probe < lines.size) {
                val child = lines[probe]
                val childTrimmed = child.trimStart()
                val isNextTopLevel = child.isNotBlank() &&
                    child.firstOrNull()?.isWhitespace() == false &&
                    !childTrimmed.startsWith("#")
                if (isNextTopLevel) break
                if (child.isNotBlank() && !childTrimmed.startsWith("#")) {
                    childIndentation = child.length - childTrimmed.length
                    break
                }
                probe++
            }

            output += line
            output += "${" ".repeat(childIndentation)}ipv6: $enabled"
            index++
            while (index < lines.size) {
                val child = lines[index]
                val childTrimmed = child.trimStart()
                val isNextTopLevel = child.isNotBlank() &&
                    child.firstOrNull()?.isWhitespace() == false &&
                    !childTrimmed.startsWith("#")
                if (isNextTopLevel) break

                val indentation = child.length - childTrimmed.length
                val isDirectIpv6 = child.isNotBlank() &&
                    indentation == childIndentation &&
                    childTrimmed.substringBefore(':', missingDelimiterValue = "").trim() == "ipv6"
                if (!isDirectIpv6) output += child
                index++
            }
        }

        return output.joinToString("\n")
    }

    private fun removeTopLevelKeys(
        yaml: String,
        controlledKeys: Set<String>,
    ): String {
        val kept = mutableListOf<String>()
        var skippingControlledBlock = false

        for (line in yaml.lineSequence()) {
            val trimmed = line.trimStart()
            val isComment = trimmed.startsWith("#")
            val isTopLevel = line.isNotBlank() &&
                line.firstOrNull()?.isWhitespace() == false &&
                !isComment

            if (isTopLevel) {
                val key = line.substringBefore(':', missingDelimiterValue = "").trim()
                skippingControlledBlock = key in controlledKeys
                if (skippingControlledBlock) continue
            }

            if (!skippingControlledBlock) {
                kept += line
            }
        }

        return kept.joinToString("\n")
    }

    private fun waitForPort(
        process: Process,
        host: String,
        port: Int,
        logFile: File,
        label: String,
        debugLoggingEnabled: Boolean,
        cancelled: () -> Boolean,
    ) {
        val deadline = System.currentTimeMillis() + START_TIMEOUT_MS

        while (System.currentTimeMillis() < deadline) {
            check(!cancelled()) { "启动已取消" }
            if (!process.isAlive) {
                errorReader?.join(1000)
                error(
                    "mihomo 启动后立即退出。\n${readLogTail(logFile, debugLoggingEnabled)}",
                )
            }

            if (canConnect(host, port)) {
                return
            }

            Thread.sleep(200)
        }

        val state = if (process.isAlive) {
            "进程仍在运行，但端口没有监听"
        } else {
            "进程已经退出"
        }
        error(
            "mihomo 启动超时（90 秒）：$label $state。\n" +
                "等待地址：$host:$port\n" +
                readLogTail(logFile, debugLoggingEnabled),
        )
    }

    private fun canConnect(host: String, port: Int): Boolean =
        try {
            Socket().use { socket ->
                socket.connect(InetSocketAddress(host, port), 400)
            }
            true
        } catch (_: Throwable) {
            false
        }

    private fun readLogTail(
        logFile: File,
        debugLoggingEnabled: Boolean,
    ): String {
        if (!debugLoggingEnabled) {
            return synchronized(recentErrors) {
                "本次启动错误（行号对应运行配置 runtime.yaml）：\n" +
                    redactSensitiveText(recentErrors.joinToString("\n")).ifBlank { "内核未输出具体错误" }
            }
        }
        return runCatching {
            val tail = redactSensitiveText(readTailLines(logFile, 40, maxBytes = 32768))
            if (tail.isBlank()) {
                "mihomo.log 没有输出"
            } else {
                "mihomo.log 最后 40 行（行号对应运行配置 runtime.yaml）：\n$tail"
            }
        }.getOrElse { error ->
            "无法读取 mihomo.log：${error.message}"
        }
    }
}
