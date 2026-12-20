package com.liuyihtu.mclash.root

import android.app.Activity
import android.app.ActivityManager
import android.content.res.Configuration
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.net.Uri
import android.os.Build
import android.view.ViewTreeObserver
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    private var windowChannel: MethodChannel? = null
    private var lastWindowTopInset: Double? = null
    private val windowLayoutListener = ViewTreeObserver.OnGlobalLayoutListener {
        val inset = smallWindowTopInset()
        if (inset != lastWindowTopInset) {
            lastWindowTopInset = inset
            windowChannel?.invokeMethod("windowChanged", null)
        }
    }
    private lateinit var preferences: AppPreferences
    private lateinit var configStore: ConfigStore
    private var pendingQrImageResult: MethodChannel.Result? = null
    private var pendingNodeFileResult: MethodChannel.Result? = null
    private var pickingGroupIcon = false
    private var pendingConfigResult: MethodChannel.Result? = null
    private var pendingDeviceRegistrationExportResult: MethodChannel.Result? = null
    private var pendingDeviceRegistrationExportJson: String? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        windowChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "mclash/window").apply {
            setMethodCallHandler { call, result ->
                if (call.method == "getTopInset") result.success(smallWindowTopInset())
                else result.notImplemented()
            }
        }
        window.decorView.viewTreeObserver.addOnGlobalLayoutListener(windowLayoutListener)
        preferences = AppPreferences(this)
        configStore = ConfigStore(this)
        ProxyTProxyService.restore(this)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL).setMethodCallHandler(
            ::handleMethodCall,
        )
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        window.decorView.viewTreeObserver.removeOnGlobalLayoutListener(windowLayoutListener)
        windowChannel?.setMethodCallHandler(null)
        windowChannel = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onResume() {
        super.onResume()
        if (::preferences.isInitialized) {
            Thread({ runCatching { MihomoProcess.attach(this) } }, "root-resume-probe").start()
            runCatching { restoreRecentTaskVisibility() }
                .onFailure { StartupLog.append(this, "恢复最近任务显示失败：${it.message}") }
        }
    }

    private fun restoreRecentTaskVisibility() {
        // Clear task flags left by versions with the removed hiding preference.
        getSystemService(ActivityManager::class.java).appTasks.forEach {
            it.setExcludeFromRecents(false)
        }
    }

    override fun onMultiWindowModeChanged(isInMultiWindowMode: Boolean, newConfig: Configuration) {
        super.onMultiWindowModeChanged(isInMultiWindowMode, newConfig)
        windowChannel?.invokeMethod("windowChanged", null)
    }

    private fun handleMethodCall(call: MethodCall, result: MethodChannel.Result) {
        try {
            if (call.method in SAVED_CONFIG_METHODS) requireConfigEditable()
            else if (call.method in MUTATING_METHODS) require(!ProxyTProxyService.starting && !ProxyTProxyService.running && !MihomoProcess.hasCleanupFailure()) { "请先停止代理再修改配置或设置" }
            when (call.method) {
                "getAppDataDirectory" -> result.success(filesDir.absolutePath)
                "getUsageNoticeAccepted" -> result.success(
                    preferences.acceptedUsageNoticeVersion >= USAGE_NOTICE_VERSION,
                )
                "acceptUsageNotice" -> {
                    preferences.acceptedUsageNoticeVersion = USAGE_NOTICE_VERSION
                    result.success(null)
                }
                "rememberProxyMode" -> {
                    val mode = call.argument<String>("mode") ?: error("缺少运行模式")
                    require(RootRuntimeMode.valid(mode)) { "无效运行模式" }
                    preferences.coreMode = mode
                    result.success(null)
                }
                "getDeveloperModeEnabled" -> result.success(preferences.developerModeEnabled)
                "enableDeveloperMode" -> {
                    preferences.developerModeEnabled = true
                    result.success(null)
                }
                "disableDeveloperMode" -> {
                    preferences.developerModeEnabled = false
                    result.success(null)
                }
                "getDeviceRegistration" -> {
                    val registration = DeviceIdentity.createRegistration(this)
                    result.success(
                        mapOf(
                            "json" to registration.json,
                            "fingerprint" to registration.fingerprint,
                            "installationId" to registration.installationId,
                            "createdAtEpochSeconds" to registration.createdAtEpochSeconds,
                        ),
                    )
                }
                "exportDeviceRegistration" -> exportDeviceRegistration(result)
                "getConfigInfo" -> runAsync(result, "mclash-config-info") {
                    configInfo()
                }
                "getConfigs" -> runAsync(result, "mclash-config-list") {
                    configStore.listMaps()
                }
                "getProxyGroupOrder" -> result.success(configStore.proxyGroupOrder())
                "pickNodeFile" -> pickInputFile(result)
                "pickGroupIcon" -> pickInputFile(result, groupIcon = true)
                "pickQrImage" -> pickQrImage(result)
                "importConfigs" -> importConfigs(result)
                "addSubscription" -> addSubscription(call, result)
                "updateSubscription" -> updateSubscription(call, result)
                "editSubscriptionAirport" -> editSubscriptionAirport(call, result)
                "refreshSubscription" -> refreshSubscription(call, result)
                "getRuntimeConfigContent" -> runAsync(result, "mclash-runtime-config") {
                    val runtime = File(filesDir, "mihomo/runtime.yaml")
                    if (ProxyTProxyService.running || ProxyTProxyService.starting) {
                        check(runtime.isFile) { "运行配置尚未生成" }
                        runtime.readText(Charsets.UTF_8)
                    } else {
                        val name = configStore.activeProfile()?.name ?: "未选择配置"
                        "# 运行配置预览（当前启用：$name）\n" +
                            MihomoProcess.previewConfig(this, configStore.configFile)
                    }
                }
                "getConfigContent" -> getConfigContent(call, result)
                "getDefaultConfigContent" -> runAsync(result, "mclash-default-config") {
                    configStore.defaultConfigContent()
                }
                "saveConfigContent" -> saveConfigContent(call, result)
                "testSubscriptionUrl" -> testSubscriptionUrl(call, result)
                "selectConfig" -> selectConfig(call, result)
                "renameConfig" -> renameConfig(call, result)
                "deleteConfig" -> deleteConfig(call, result)
                "getNetworkSharing" -> runAsync(result, "root-sharing-info") { MihomoProcess.networkSharing(this) }
                "setNetworkSharing" -> runAsync(result, "root-sharing-update") {
                    val enabled = call.argument<Boolean>("enabled") ?: error("缺少网络共享开关")
                    val interfaces = call.argument<List<String>>("interfaces")?.toSet() ?: emptySet()
                    MihomoProcess.setNetworkSharing(this, enabled, interfaces)
                }
                "getCoreConnectionSettings" -> result.success(preferences.coreConnectionSettings.toMap())
                "getRunningCoreConnectionSettings" -> runAsync(result, "mclash-running-connection") { MihomoProcess.runningConnection(this).toMap() }
                "saveCoreConnectionSettings" -> runAsync(result, "mclash-save-root-settings") {
                    val settings = CoreConnectionSettings(call.argument<String>("controller") ?: error("缺少控制接口地址"), call.argument<String>("secret") ?: "", call.argument<Int>("mixedPort") ?: error("缺少代理端口"))
                    preferences.coreConnectionSettings = settings
                    null
                }
                "getRootSettings" -> result.success(rootSettings())
                "saveRootSettings" -> saveRootSettings(call, result)
                "getInstalledApps" -> result.success(getInstalledApps())
                "getAppIcon" -> runAsync(result, "mclash-app-icon") {
                    AppIconLoader.load(this, call.argument<String>("packageName") ?: error("缺少应用包名"))
                }
                "getMode" -> result.success(preferences.appProxyMode)
                "getSelectedPackages" -> result.success(preferences.selectedPackages.toList())
                "saveAppFilter" -> saveAppFilter(call, result)
                "checkCoreUpdate" -> runAsync(result, "root-core-check") { CoreUpdater.checkUpdate(this) }
                "updateCore" -> updateCore(result)
                "prepareRoot" -> runAsync(result, "root-authorization") { RootShell.requireRoot(); true }
                "start" -> startProxy(result)
                "stop" -> {
                    ProxyTProxyService.stop(this)
                    runAsync(result, "root-stop-waiter") {
                        val deadline = System.currentTimeMillis() + STOP_TIMEOUT_MS
                        while ((ProxyTProxyService.running || ProxyTProxyService.starting || ProxyTProxyService.tileStopPending) && System.currentTimeMillis() < deadline) {
                            ProxyTProxyService.lastError?.let { error(it) }; Thread.sleep(100)
                        }
                        ProxyTProxyService.lastError?.let { error(it) }
                        check(!ProxyTProxyService.running && !ProxyTProxyService.starting && !MihomoProcess.hasCleanupFailure()) { "Root 规则清理未完成，请查看日志" }
                        null
                    }
                }
                "restart" -> restartProxy(result)
                "isRunning" -> runAsync(result, "root-status") { MihomoProcess.probeRunning() }
                "getProxyStatus" -> runAsync(result, "root-status") {
                    MihomoProcess.status(ProxyTProxyService.starting, ProxyTProxyService.tileStopPending)
                }
                "getTrafficStats" -> runAsync(result, "root-traffic") {
                    if (!ProxyTProxyService.running) RootTrafficStats.decode(emptyMap())
                    else RootTrafficStats.read(MihomoProcess.runningConnection(this))
                }
                "getStartupLog" -> result.success(startupDiagnostics())
                "getDebugLog" -> result.success(readDebugLog(call))
                "getDebugLoggingEnabled" -> result.success(preferences.debugLoggingEnabled)
                "getBootAutoStartEnabled" -> result.success(preferences.bootAutoStartEnabled)
                "setBootAutoStartEnabled" -> {
                    preferences.bootAutoStartEnabled =
                        call.argument<Boolean>("enabled") ?: error("缺少开机自启开关")
                    result.success(null)
                }
                "getDelayResults" -> result.success(preferences.delayResultsJson)
                "setDelayResults" -> {
                    preferences.delayResultsJson = call.argument<String>("json") ?: "{}"
                    result.success(null)
                }
                "setDebugLoggingEnabled" -> {
                    preferences.debugLoggingEnabled =
                        call.argument<Boolean>("enabled") ?: false
                    result.success(null)
                }
                "clearDebugLogs" -> {
                    StartupLog.clear(this)
                    MihomoProcess.clearDebugLog(this)
                    File(filesDir, "mihomo/supervisor.log").takeIf { it.isFile }?.writeText("")
                    ProxyTProxyService.clearLastError()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        } catch (error: Throwable) {
            result.error("native_error", error.message, null)
        }
    }

    private fun updateCore(result: MethodChannel.Result) = runAsync(result, "root-core-update") {
        var resume = false
        var switchedVersion: String? = null
        var previous: String? = null
        try {
            RuntimeEdits.edit({
                check(!ProxyTProxyService.starting && MihomoProcess.verifiedRunning(this) && MihomoProcess.probeRunning()) { "请先开启代理再更新内核" }
                resume = true
                previous = CoreUpdater.selectionName(this)
            }) {
                val info = CoreUpdater.update(this, configStore.configFile.takeIf { configStore.exists() }, ::pauseForCoreUpdate)
                if (info["updated"] == true) switchedVersion = info.getValue("version") as String
                info
            }
        } finally {
            val expectedVersion = switchedVersion
            if (resume && (expectedVersion != null || !ProxyTProxyService.running)) {
                try {
                    resumeAfterCoreUpdate(expectedVersion)
                } catch (failure: Exception) {
                    if (expectedVersion == null) throw failure
                    RuntimeEdits.edit({}) {
                        pauseForCoreUpdate()
                        CoreUpdater.restoreSelection(this, previous)
                    }
                    try { resumeAfterCoreUpdate() }
                    catch (restoreFailure: Exception) {
                        throw IllegalStateException("新内核启动失败，已恢复原内核，但恢复代理失败：${restoreFailure.message}", failure)
                    }
                    throw IllegalStateException("新内核启动失败，已恢复原内核并重新启动代理", failure)
                }
            }
        }
    }

    private fun pauseForCoreUpdate() {
        if (ProxyTProxyService.running || ProxyTProxyService.starting || MihomoProcess.isRunning()) {
            ProxyTProxyService.stop(this)
            val deadline = System.currentTimeMillis() + STOP_TIMEOUT_MS
            while ((ProxyTProxyService.running || ProxyTProxyService.starting || ProxyTProxyService.tileStopPending) &&
                System.currentTimeMillis() < deadline) Thread.sleep(100)
        }
        requireProxyStopped()
    }

    private fun resumeAfterCoreUpdate(expectedVersion: String? = null) {
        if (!ProxyTProxyService.starting) {
            ProxyTProxyService.clearLastError()
            ProxyTProxyService.start(this)
        }
        val deadline = System.currentTimeMillis() + START_TIMEOUT_MS
        while (!ProxyTProxyService.running && System.currentTimeMillis() < deadline) {
            ProxyTProxyService.lastError?.let { error("恢复代理失败：$it") }
            Thread.sleep(100)
        }
        check(ProxyTProxyService.running) { "内核处理完成，但恢复代理超时" }
        if (expectedVersion != null) {
            val runningVersion = CoreUpdater.controllerVersion(MihomoProcess.runningConnection(this))
            check(runningVersion == expectedVersion) {
                "代理已启动，但运行内核为 $runningVersion，预期为 $expectedVersion"
            }
        }
    }

    private fun configInfo(): Map<String, Any?> {
        val active = configStore.activeProfile()
        return mapOf(
            "exists" to configStore.exists(),
            "fileName" to configStore.displayProfileName(),
            "runtimeMode" to configStore.displayRuntimeMode(),
        )
    }

    private fun rootSettings(): Map<String, Any> = mapOf(
        "bypassLan" to preferences.rootBypassLan,
        "proxyMode" to preferences.rootProxyMode,
        "tunStack" to preferences.rootTunStack,
        "ipv6" to preferences.rootIpv6,
    )

    private fun pickQrImage(result: MethodChannel.Result) {
        check(pendingQrImageResult == null) { "相册已打开" }
        pendingQrImageResult = result
        try {
            if (Build.VERSION.SDK_INT >= 33) {
                try {
                    startActivityForResult(Intent(android.provider.MediaStore.ACTION_PICK_IMAGES).setType("image/*"), REQUEST_QR_IMAGE)
                    return
                } catch (_: android.content.ActivityNotFoundException) {
                    // Fall back to the system document picker.
                }
            }
            startActivityForResult(
                Intent(Intent.ACTION_OPEN_DOCUMENT).addCategory(Intent.CATEGORY_OPENABLE).setType("image/*"),
                REQUEST_QR_IMAGE,
            )
        } catch (error: Throwable) {
            pendingQrImageResult = null
            throw error
        }
    }

    private fun pickInputFile(result: MethodChannel.Result, groupIcon: Boolean = false) {
        check(pendingNodeFileResult == null) { "文件选择器已打开" }
        pendingNodeFileResult = result
        pickingGroupIcon = groupIcon
        try {
            val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                addCategory(Intent.CATEGORY_OPENABLE)
                type = if (groupIcon) "image/*" else "*/*"
            }
            startActivityForResult(intent, REQUEST_NODE_FILE)
        } catch (error: Throwable) {
            pendingNodeFileResult = null
            throw error
        }
    }

    private fun groupIconName(uri: Uri): String {
        val name = contentResolver.query(
            uri, arrayOf(android.provider.OpenableColumns.DISPLAY_NAME), null, null, null,
        )?.use { cursor -> if (cursor.moveToFirst()) cursor.getString(0) else null }
        if (name != null && name.substringAfterLast('.', "").lowercase() in setOf("png", "jpg", "jpeg", "webp", "svg")) {
            return name
        }
        val extension = when (contentResolver.getType(uri)) {
            "image/png" -> "png"
            "image/jpeg" -> "jpg"
            "image/webp" -> "webp"
            "image/svg+xml" -> "svg"
            else -> error("请选择 PNG、JPEG、WebP 或 SVG 图片")
        }
        return "icon.$extension"
    }

    private fun importConfigs(result: MethodChannel.Result) {
        check(pendingConfigResult == null) { "文件选择器已打开" }
        pendingConfigResult = result

        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "*/*"
            putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true)
        }
        startActivityForResult(intent, REQUEST_CONFIG)
    }

    private fun exportDeviceRegistration(result: MethodChannel.Result) {
        check(pendingDeviceRegistrationExportResult == null) { "设备登记保存窗口已打开" }
        val registration = DeviceIdentity.createRegistration(this)
        pendingDeviceRegistrationExportResult = result
        pendingDeviceRegistrationExportJson = registration.json
        startActivityForResult(
            Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                addCategory(Intent.CATEGORY_OPENABLE)
                type = "application/json"
                putExtra(
                    Intent.EXTRA_TITLE,
                    "mclash-device-${registration.fingerprint.take(12)}.json",
                )
            },
            REQUEST_DEVICE_REGISTRATION_EXPORT,
        )
    }

    private fun addSubscription(call: MethodCall, result: MethodChannel.Result) {
        val name = call.argument<String>("name") ?: error("订阅名称不能为空")
        val url = call.argument<String>("url") ?: error("订阅链接不能为空")
        runAsync(result, "mclash-add-subscription") {
            configStore.addSubscription(name, url, call.argument<Map<String, String>>("subscriptionNames"), call.argument<Map<String, Boolean>>("subscriptionResolveDomains"))
            configStore.listMaps()
        }
    }

    private fun updateSubscription(call: MethodCall, result: MethodChannel.Result) {
        val id = call.argument<String>("id") ?: error("配置 ID 不能为空")
        val name = call.argument<String>("name") ?: error("订阅名称不能为空")
        val url = call.argument<String>("url") ?: error("订阅链接不能为空")
        runAsync(result, "mclash-update-subscription") {
            configStore.updateSubscription(id, name, url, call.argument<Map<String, String>>("subscriptionNames"), call.argument<Map<String, Boolean>>("subscriptionResolveDomains"))
            configStore.listMaps()
        }
    }

    private fun editSubscriptionAirport(call: MethodCall, result: MethodChannel.Result) {
        val id = call.argument<String>("id") ?: error("配置 ID 不能为空")
        runAsync(result, "mclash-edit-airport") {
            configStore.editSubscriptionAirport(id, call.argument<String>("oldUrl"), call.argument<String>("name"),
                call.argument<String>("url"), call.argument<List<String>>("order"), call.argument<Boolean>("resolveDomains"))
            configStore.listMaps()
        }
    }

    private fun refreshSubscription(call: MethodCall, result: MethodChannel.Result) {
        val id = call.argument<String>("id") ?: error("配置 ID 不能为空")
        runAsync(result, "mclash-refresh-subscription") {
            configStore.refreshSubscription(id, call.argument<String>("url"))
            configStore.listMaps()
        }
    }

    private fun getConfigContent(call: MethodCall, result: MethodChannel.Result) {
        val id = call.argument<String>("id") ?: error("配置 ID 不能为空")
        runAsync(result, "mclash-get-config-content") { configStore.getContent(id) }
    }

    private fun saveConfigContent(call: MethodCall, result: MethodChannel.Result) {
        val id = call.argument<String>("id")
        val content = call.argument<String>("content") ?: error("配置内容不能为空")
        runAsync(result, "mclash-save-config-content") {
            configStore.saveContent(id, content)
            configStore.listMaps()
        }
    }

    private fun testSubscriptionUrl(call: MethodCall, result: MethodChannel.Result) {
        val id = call.argument<String>("id") ?: error("配置 ID 不能为空")
        runAsync(result, "mclash-test-subscription-url") { configStore.testSubscriptionUrl(id) }
    }

    private fun selectConfig(call: MethodCall, result: MethodChannel.Result) {
        val id = call.argument<String>("id") ?: error("配置 ID 不能为空")
        runAsync(result, "mclash-selectConfig") { configStore.select(id); configInfo() }
    }

    private fun renameConfig(call: MethodCall, result: MethodChannel.Result) {
        val id = call.argument<String>("id") ?: error("配置 ID 不能为空")
        val name = call.argument<String>("name") ?: error("配置名称不能为空")
        runAsync(result, "mclash-renameConfig") { configStore.rename(id, name); configStore.listMaps() }
    }

    private fun deleteConfig(call: MethodCall, result: MethodChannel.Result) {
        val id = call.argument<String>("id") ?: error("配置 ID 不能为空")
        runAsync(result, "mclash-deleteConfig") { configStore.delete(id); configStore.listMaps() }
    }

    private fun saveRootSettings(call: MethodCall, result: MethodChannel.Result) {
        runAsync(result, "mclash-save-root-settings") {
            call.argument<String>("tunStack")?.let { preferences.rootTunStack = it }
            call.argument<String>("proxyMode")?.let { preferences.rootProxyMode = it }
            call.argument<Boolean>("bypassLan")?.let { preferences.rootBypassLan = it }
            call.argument<Boolean>("ipv6")?.let { preferences.rootIpv6 = it }
            rootSettings()
        }
    }

    private fun requireConfigEditable() {
        check(!ProxyTProxyService.starting && !ProxyTProxyService.tileStopPending && !MihomoProcess.hasCleanupFailure()) { "代理正在启动或停止，请稍后保存配置" }
        configStore.preserveRuntimeProfile()
    }

    private fun requireProxyStopped() {
        MihomoProcess.requireStopped(this)
    }

    private fun runAsync(
        result: MethodChannel.Result,
        threadName: String,
        block: () -> Any?,
    ) {
        Thread({
            try {
                val value = when {
                    threadName == "mclash-deleteConfig" -> RuntimeEdits.delete(::requireProxyStopped, block)
                    threadName in CONFIG_WRITE_WORKERS -> RuntimeEdits.edit({
                        if (threadName in DEFERRED_CONFIG_WORKERS) requireConfigEditable() else requireProxyStopped()
                    }, block)
                    else -> block()
                }
                runOnUiThread { result.success(value) }
            } catch (error: Throwable) {
                runOnUiThread {
                    result.error(
                        "native_error",
                        error.message ?: error.javaClass.simpleName,
                        null,
                    )
                }
            }
        }, threadName).start()
    }

    private fun startProxy(result: MethodChannel.Result) {
        require(configStore.exists()) { "请先选择有效的配置文件" }
        ProxyTProxyService.clearLastError()
        ProxyTProxyService.start(this)

        Thread({
            val deadline = System.currentTimeMillis() + START_TIMEOUT_MS
            while (System.currentTimeMillis() < deadline) {
                if (ProxyTProxyService.running) {
                    runOnUiThread { result.success(null) }
                    return@Thread
                }
                ProxyTProxyService.lastError?.let { message ->
                    runOnUiThread { result.error("start_failed", message, null) }
                    return@Thread
                }
                Thread.sleep(100)
            }
            runOnUiThread {
                result.error("start_timeout", "mihomo 启动超时", null)
            }
        }, "mclash-start-waiter").start()
    }

    private fun restartProxy(result: MethodChannel.Result) {
        ProxyTProxyService.stop(this)
        Thread({
            val deadline = System.currentTimeMillis() + STOP_TIMEOUT_MS
            while (
                System.currentTimeMillis() < deadline &&
                (ProxyTProxyService.running || ProxyTProxyService.starting || ProxyTProxyService.tileStopPending)
            ) {
                Thread.sleep(100)
            }
            if (ProxyTProxyService.running || ProxyTProxyService.starting || ProxyTProxyService.tileStopPending || MihomoProcess.hasCleanupFailure() || ProxyTProxyService.lastError != null) {
                runOnUiThread {
                    result.error("restart_timeout", "代理停止超时，无法应用新配置", null)
                }
                return@Thread
            }
            runOnUiThread { startProxy(result) }
        }, "mclash-restart-waiter").start()
    }

    private fun startupDiagnostics(): String {
        val binary = runCatching { CoreUpdater.binary(this) }
            .getOrElse { File(applicationInfo.nativeLibraryDir, "libmihomo.so") }
        val config = configStore.configFile
        val active = configStore.activeProfile()
        val home = File(filesDir, "mihomo")
        val runtime = File(home, "runtime.yaml")
        val mihomoLog = File(home, "mihomo.log")
        val supervisorLog = File(filesDir, "mihomo/supervisor.log")

        fun describe(file: File): String =
            "path=${file.absolutePath}\n" +
                "exists=${file.isFile}, size=${if (file.exists()) file.length() else 0}, " +
                "readable=${file.canRead()}, executable=${file.canExecute()}"

        fun tail(file: File, lines: Int): String =
            runCatching {
                if (!file.isFile) {
                    "文件不存在"
                } else {
                    file.readLines(Charsets.UTF_8)
                        .takeLast(lines)
                        .joinToString("\n")
                        .ifBlank { "文件为空" }
                }
            }.getOrElse { "读取失败：${it.javaClass.simpleName}: ${it.message}" }

        val runtimeKeys = runCatching {
            if (!runtime.isFile) {
                "runtime.yaml 尚未生成"
            } else {
                runtime.readLines(Charsets.UTF_8)
                    .filter { line ->
                        val trimmed = line.trim()
                        trimmed.startsWith("mixed-port:") ||
                            trimmed.startsWith("socks-port:") ||
                            trimmed.startsWith("tproxy-port:") ||
                            trimmed.startsWith("routing-mark:") ||
                        trimmed.startsWith("allow-lan:") ||
                            trimmed.startsWith("ipv6:") ||
                            trimmed.startsWith("bind-address:") ||
                            trimmed.startsWith("external-controller:") ||
                            trimmed.startsWith("external-ui:") ||
                            trimmed.startsWith("external-ui-name:") ||
                            trimmed.startsWith("external-ui-url:") ||
                            trimmed.startsWith("secret:")
                    }
                    .map { if (it.trimStart().startsWith("secret:")) "secret: <redacted>" else it }
                    .takeLast(20)
                    .joinToString("\n")
                    .ifBlank { "未找到运行时监听字段" }
            }
        }.getOrElse { "读取 runtime.yaml 失败：${it.message}" }

        return buildString {
            appendLine("===== Mclash 启动诊断 =====")
            appendLine("package=$packageName")
            appendLine("debugLoggingEnabled=${preferences.debugLoggingEnabled}")
            appendLine("abis=${Build.SUPPORTED_ABIS.joinToString()}")
            appendLine("nativeLibraryDir=${applicationInfo.nativeLibraryDir}")
            appendLine(
                "service: running=${ProxyTProxyService.running}, " +
                    "starting=${ProxyTProxyService.starting}",
            )
            appendLine("mihomoProcess=${MihomoProcess.isRunning()}")
            appendLine("lastError=${ProxyTProxyService.lastError ?: "(无)"}")
            appendLine("externalController=${MihomoProcess.runningConnection(this@MainActivity).controller}")

            appendLine()
            appendLine("----- mihomo 内核 -----")
            appendLine(describe(binary))

            appendLine()
            appendLine("----- 当前配置 -----")
            appendLine(describe(config))
            appendLine("displayName=${active?.name ?: "(未选择)"}")
            appendLine("type=${active?.type ?: "(未知)"}")
            appendLine("profileCount=${configStore.listMaps().size}")

            appendLine()
            appendLine("----- runtime.yaml 监听摘要 -----")
            appendLine(runtimeKeys)

            appendLine()
            appendLine("----- App 调试日志 -----")
            appendLine(StartupLog.read(this@MainActivity))

            appendLine()
            appendLine("----- mihomo.log 最后 200 行 -----")
            appendLine(
                if (preferences.debugLoggingEnabled || mihomoLog.length() > 0) {
                    tail(mihomoLog, 200)
                } else {
                    "调试日志已关闭，且没有已有 mihomo 日志"
                },
            )

            appendLine()
            appendLine("----- supervisor.log 最后 200 行 -----")
            appendLine(
                if (preferences.debugLoggingEnabled || supervisorLog.length() > 0) {
                    tail(supervisorLog, 200)
                } else {
                    "调试日志已关闭，且没有已有 Root 守护进程日志"
                },
            )
        }
    }

    private fun readDebugLog(call: MethodCall): String {
        val name = call.argument<String>("name") ?: error("缺少日志名称")
        val file = when (name) {
            "Mclash.log" -> File(filesDir, "runtime/startup.log")
            "mihomo.log" -> File(filesDir, "mihomo/mihomo.log")
            "supervisor.log" -> File(filesDir, "mihomo/supervisor.log")
            else -> error("未知日志：$name")
        }
        if (!file.isFile) return "$name 尚未生成"
        return file.readLines(Charsets.UTF_8)
            .takeLast(500)
            .joinToString("\n")
            .ifBlank { "$name 为空" }
    }

    private fun saveAppFilter(call: MethodCall, result: MethodChannel.Result) {
        val mode = call.argument<String>("mode") ?: AppPreferences.MODE_EXCLUDE_SELECTED
        require(
            mode == AppPreferences.MODE_ONLY_SELECTED ||
                mode == AppPreferences.MODE_EXCLUDE_SELECTED,
        ) { "未知分应用模式" }

        val packages = call.argument<List<String>>("packageNames")?.toSet() ?: emptySet()
        runAsync(result, "mclash-save-app-filter") {
            preferences.appProxyMode = mode
            preferences.selectedPackages = packages
            null
        }
    }

    private fun getInstalledApps(): List<Map<String, Any>> {
        val packageManager = packageManager
        val applications = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            packageManager.getInstalledApplications(
                android.content.pm.PackageManager.ApplicationInfoFlags.of(0),
            )
        } else {
            @Suppress("DEPRECATION")
            packageManager.getInstalledApplications(0)
        }

        return applications
            .asSequence()
            .filter { info ->
                info.packageName != packageName &&
                    packageManager.getLaunchIntentForPackage(info.packageName) != null
            }
            .map { info ->
                val isSystemApp =
                    (info.flags and ApplicationInfo.FLAG_SYSTEM) != 0 ||
                        (info.flags and ApplicationInfo.FLAG_UPDATED_SYSTEM_APP) != 0
                mapOf(
                    "packageName" to info.packageName,
                    "label" to packageManager.getApplicationLabel(info).toString(),
                    "isSystemApp" to isSystemApp,
                )
            }
            .sortedBy { it["label"].toString().lowercase() }
            .toList()
    }

    @Deprecated("Required by FlutterActivity for document results")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        when (requestCode) {
            REQUEST_DEVICE_REGISTRATION_EXPORT -> {
                val result = pendingDeviceRegistrationExportResult ?: return
                pendingDeviceRegistrationExportResult = null
                val json = pendingDeviceRegistrationExportJson
                pendingDeviceRegistrationExportJson = null
                if (resultCode != Activity.RESULT_OK || data?.data == null || json == null) {
                    result.error("cancelled", "未保存设备登记文件", null)
                    return
                }
                runCatching {
                    contentResolver.openOutputStream(data.data!!, "wt")!!.use { stream ->
                        stream.write(json.toByteArray(Charsets.UTF_8))
                        stream.flush()
                    }
                }.onSuccess {
                    result.success(data.data.toString())
                }.onFailure { error ->
                    result.error("export_failed", error.message, null)
                }
            }
            REQUEST_QR_IMAGE -> {
                val result = pendingQrImageResult ?: return
                pendingQrImageResult = null
                val uri = data?.data
                if (resultCode != Activity.RESULT_OK || uri == null) {
                    result.success(null)
                    return
                }
                runAsync(result, "mclash-read-qr-image") {
                    val image = File.createTempFile("config-qr-", ".image", cacheDir)
                    try {
                        val source = contentResolver.openInputStream(uri) ?: error("无法读取图片")
                        source.use { input ->
                            image.outputStream().use { output ->
                                val buffer = ByteArray(8192)
                                var remaining = 20 * 1024 * 1024
                                while (true) {
                                    val count = input.read(buffer)
                                    if (count < 0) break
                                    remaining -= count
                                    check(remaining >= 0) { "图片过大（最多 20 MiB）" }
                                    output.write(buffer, 0, count)
                                }
                            }
                        }
                        image.absolutePath
                    } catch (error: Throwable) {
                        image.delete()
                        throw error
                    }
                }
            }
            REQUEST_NODE_FILE -> {
                val result = pendingNodeFileResult ?: return
                pendingNodeFileResult = null
                val groupIcon = pickingGroupIcon
                pickingGroupIcon = false
                val uri = data?.data
                if (resultCode != Activity.RESULT_OK || uri == null) {
                    result.success(null)
                    return
                }
                runAsync(result, "mclash-read-node-file") {
                    val maxBytes = if (groupIcon) 512 * 1024 else 8 * 1024 * 1024
                    val tooLarge = if (groupIcon) "图片超过 512 KiB" else "节点文件过大（最多 8 MiB）"
                    val bytes = contentResolver.openInputStream(uri)?.use {
                        val output = java.io.ByteArrayOutputStream()
                        val buffer = ByteArray(8192)
                        while (true) {
                            val count = it.read(buffer)
                            if (count < 0) break
                            check(output.size() + count <= maxBytes) { tooLarge }
                            output.write(buffer, 0, count)
                        }
                        output.toByteArray()
                    } ?: error(if (groupIcon) "无法读取图片" else "无法读取节点文件")
                    if (groupIcon) {
                        mapOf("name" to groupIconName(uri), "bytes" to bytes)
                    } else {
                        Charsets.UTF_8.newDecoder().decode(java.nio.ByteBuffer.wrap(bytes)).toString()
                    }
                }
            }
            REQUEST_CONFIG -> {
                val result = pendingConfigResult ?: return
                pendingConfigResult = null
                if (resultCode != Activity.RESULT_OK || data == null) {
                    result.error("cancelled", "未选择配置文件", null)
                    return
                }

                val uris = mutableListOf<Uri>()
                data.clipData?.let { clipData ->
                    for (index in 0 until clipData.itemCount) {
                        uris += clipData.getItemAt(index).uri
                    }
                }
                data.data?.let { uri ->
                    if (uri !in uris) uris += uri
                }

                if (uris.isEmpty()) {
                    result.error("cancelled", "未选择配置文件", null)
                    return
                }

                runAsync(result, "mclash-import-configs") {
                    configStore.import(uris)
                    configStore.listMaps()
                }
            }

        }
    }

    companion object {
        private val SAVED_CONFIG_METHODS = setOf(
            "saveAppFilter", "saveVpnTunnelSettings", "importConfigs", "addSubscription",
            "setDebugLoggingEnabled", "clearDebugLogs", "enableDeveloperMode", "disableDeveloperMode", "saveRootSettings", "saveCoreConnectionSettings",
            "updateSubscription", "editSubscriptionAirport", "refreshSubscription", "saveConfigContent", "renameConfig",
        )
        private val MUTATING_METHODS = setOf(
            "enableDeveloperMode", "disableDeveloperMode", "saveAppFilter",
            "saveRootSettings", "setDebugLoggingEnabled", "clearDebugLogs",
            "importConfigs", "addSubscription", "updateSubscription", "editSubscriptionAirport", "refreshSubscription",
            "saveConfigContent", "selectConfig", "renameConfig", "deleteConfig",
        )
        private val DEFERRED_CONFIG_WORKERS = setOf(
            "mclash-import-configs", "mclash-add-subscription", "mclash-update-subscription",
            "mclash-refresh-subscription", "mclash-edit-airport", "mclash-save-config-content",
            "mclash-renameConfig", "mclash-save-app-filter", "mclash-save-root-settings",
        )
        private val CONFIG_WRITE_WORKERS = setOf(
            "mclash-selectConfig", "mclash-renameConfig", "mclash-deleteConfig", "mclash-save-root-settings", "mclash-save-app-filter",
            "mclash-import-configs", "mclash-add-subscription", "mclash-update-subscription",
            "mclash-refresh-subscription", "mclash-edit-airport", "mclash-save-config-content",
        )

        private const val CHANNEL = "mclash/native"
        private const val REQUEST_QR_IMAGE = 7011
        private const val REQUEST_NODE_FILE = 7010
        private const val REQUEST_CONFIG = 7001
        private const val REQUEST_DEVICE_REGISTRATION_EXPORT = 7004
        private const val USAGE_NOTICE_VERSION = 1
        private const val START_TIMEOUT_MS = 200_000L
        private const val STOP_TIMEOUT_MS = 100_000L
    }
}
