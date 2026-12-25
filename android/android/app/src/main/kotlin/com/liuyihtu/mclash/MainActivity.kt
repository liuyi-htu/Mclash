package com.liuyihtu.mclash

import android.app.Activity
import android.app.ActivityManager
import android.content.res.Configuration
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.net.Uri
import android.net.VpnService
import android.os.Build
import android.view.Gravity
import android.view.ViewTreeObserver
import android.widget.Toast
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.net.Inet4Address
import java.net.InetAddress

class MainActivity : FlutterActivity() {
    private var windowChannel: MethodChannel? = null
    private var appearanceChannel: MethodChannel? = null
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
    private var pendingVpnResult: MethodChannel.Result? = null
    private var pendingTileVpnRequest = false
    private var pendingDeviceRegistrationExportResult: MethodChannel.Result? = null
    private var pendingDeviceRegistrationExportJson: String? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        appearanceChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "mclash/appearance").apply {
            setMethodCallHandler { call, result ->
                if (call.method != "getSystemAccentColor") {
                    result.notImplemented()
                } else {
                    val accent = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                        getColor(android.R.color.system_accent1_500).toLong() and 0xFFFFFFFFL
                    } else {
                        null
                    }
                    result.success(accent)
                }
            }
        }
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
        appearanceChannel?.setMethodCallHandler(null)
        appearanceChannel = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onResume() {
        super.onResume()
        if (::preferences.isInitialized) {
            if (RootCoreProcess.hasPendingRuntime()) {
                Thread({ runCatching { RootCoreProcess.attach(this) } }, "root-resume-probe").start()
            }
            runCatching { applyRecentsVisibility(preferences.hideFromRecents) }
                .onFailure { StartupLog.append(this, "恢复最近任务设置失败：${it.message}") }
        }
    }

    private fun applyRecentsVisibility(hidden: Boolean) {
        val tasks = getSystemService(ActivityManager::class.java).appTasks
        check(tasks.isNotEmpty()) { "未找到当前应用任务" }
        tasks.forEach { it.setExcludeFromRecents(hidden) }
    }

    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        appearanceChannel?.invokeMethod("systemAccentChanged", null)
    }

    override fun onMultiWindowModeChanged(isInMultiWindowMode: Boolean, newConfig: Configuration) {
        super.onMultiWindowModeChanged(isInMultiWindowMode, newConfig)
        windowChannel?.invokeMethod("windowChanged", null)
    }

    private fun handleMethodCall(call: MethodCall, result: MethodChannel.Result) {
        try {
            if (call.method in SAVED_CONFIG_METHODS) requireConfigEditable()
            else if (call.method in MUTATING_METHODS) requireProxyStopped()
            when (call.method) {
                "getHideFromRecents" -> result.success(preferences.hideFromRecents)
                "setHideFromRecents" -> {
                    val hidden = call.argument<Boolean>("enabled") ?: error("缺少最近任务设置")
                    val previous = preferences.hideFromRecents
                    try {
                        applyRecentsVisibility(hidden)
                        preferences.hideFromRecents = hidden
                    } catch (error: Throwable) {
                        runCatching { applyRecentsVisibility(previous) }
                        if (preferences.hideFromRecents != previous) {
                            runCatching { preferences.hideFromRecents = previous }
                        }
                        throw error
                    }
                    result.success(null)
                }
                "getAppDataDirectory" -> result.success(filesDir.absolutePath)
                "getCoreConnectionSettings" -> result.success(preferences.coreConnectionSettings.toMap())
                "getRunningCoreConnectionSettings" -> runAsync(result, "mclash-running-connection") {
                    if (UnifiedProxy.rootActive) RootCoreProcess.runningConnection(this).toMap()
                    else MihomoProcess.runningConnection(this).toMap()
                }
                "saveCoreConnectionSettings" -> runAsync(result, "mclash-save-core-settings") {
                    val settings = CoreConnectionSettings(call.argument<String>("controller") ?: error("缺少控制接口地址"), call.argument<String>("secret") ?: "", call.argument<Int>("mixedPort") ?: error("缺少代理端口"))
                    preferences.coreConnectionSettings = settings
                    null
                }
                "getUsageNoticeAccepted" -> result.success(
                    preferences.acceptedUsageNoticeVersion >= USAGE_NOTICE_VERSION,
                )
                "acceptUsageNotice" -> {
                    preferences.acceptedUsageNoticeVersion = USAGE_NOTICE_VERSION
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
                    val runtime = UnifiedProxy.runtimeFile(this, "runtime.yaml", UnifiedProxy.rootActive)
                    if (UnifiedProxy.vpnActive || UnifiedProxy.rootActive) {
                        check(runtime.isFile) { "运行配置尚未生成" }
                        runtime.readText(Charsets.UTF_8)
                    } else {
                        val name = configStore.activeProfile()?.name ?: "未选择配置"
                        "# 运行配置预览（当前启用：$name）\n" +
                            UnifiedProxy.previewConfig(this, configStore.configFile)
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
                "getVpnTunnelSettings" -> result.success(vpnTunnelSettings())
                "saveVpnTunnelSettings" -> saveVpnTunnelSettings(call, result)
                "getInstalledApps" -> result.success(getInstalledApps())
                "getAppIcon" -> runAsync(result, "mclash-app-icon") {
                    AppIconLoader.load(this, call.argument<String>("packageName") ?: error("缺少应用包名"))
                }
                "getMode" -> result.success(preferences.appProxyMode)
                "getSelectedPackages" -> result.success(preferences.selectedPackages.toList())
                "saveAppFilter" -> saveAppFilter(call, result)
                "prepareVpn" -> prepareVpn(result)
                "start" -> startProxy(result)
                "stop" -> stopProxy(result)
                "restart" -> restartProxy(result)
                "isRunning" -> runAsync(result, "mclash-status") { UnifiedProxy.status() == "running" }
                "getProxyStatus" -> runAsync(result, "mclash-status") { UnifiedProxy.status() }
                "getTrafficStats" -> runAsync(result, "mclash-traffic") {
                    when {
                        ProxyVpnService.running -> MihomoTrafficStats.read(MihomoProcess.runningConnection(this))
                        RootCoreProcess.probeRunning() -> MihomoTrafficStats.read(RootCoreProcess.runningConnection(this))
                        else -> MihomoTrafficStats.decode(emptyMap())
                    }
                }
                "getCoreResourceStats" -> runAsync(result, "mclash-resources") {
                    CoreResourceStats.read(this)
                }
                "getAndroidProxySettings" -> result.success(androidProxySettings())
                "saveAndroidProxySettings" -> saveAndroidProxySettings(call, result)
                "getBootAutoStartEnabled" -> result.success(preferences.bootAutoStartEnabled)
                "setBootAutoStartEnabled" -> runAsync(result, "root-boot-setting") {
                    val enabled = call.argument<Boolean>("enabled") ?: error("缺少开机自启开关")
                    check(preferences.transport != "vpn") { "仅 Root 代理支持开机自启" }
                    if (enabled) requireRootAccess()
                    preferences.bootAutoStartEnabled = enabled
                    null
                }
                "getNetworkSharing" -> runAsync(result, "root-sharing-info") {
                    RootCoreProcess.networkSharing(this)
                }
                "setNetworkSharing" -> runAsync(result, "root-sharing-update") {
                    val enabled = call.argument<Boolean>("enabled") ?: error("缺少网络共享开关")
                    val interfaces = call.argument<List<String>>("interfaces")?.toSet() ?: emptySet()
                    RootCoreProcess.setNetworkSharing(this, enabled, interfaces)
                }
                "checkCoreUpdate" -> runAsync(result, "root-core-check") { CoreUpdater.checkUpdate(this) }
                "updateCore" -> updateCore(result)
                "rememberProxyMode" -> {
                    val mode = call.argument<String>("mode") ?: error("缺少运行模式")
                    require(RootRuntimeMode.valid(mode)) { "无效运行模式" }
                    if (UnifiedProxy.rootActive) preferences.coreMode = mode
                    result.success(null)
                }
                "getStartupLog" -> result.success(startupDiagnostics())
                "getDebugLog" -> result.success(readDebugLog(call))
                "getDebugLoggingEnabled" -> result.success(preferences.debugLoggingEnabled)
                "getCoreMemoryProfile" -> result.success(preferences.coreMemoryProfile)
                "setCoreMemoryProfile" -> {
                    preferences.coreMemoryProfile =
                        call.argument<String>("profile") ?: AppPreferences.MEMORY_PROFILE_LOW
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
                    runCatching { File(filesDir, "runtime/hev.log").takeIf { it.isFile }?.writeText("") }
                    ProxyVpnService.clearLastError()
                    File(filesDir, "mihomo-root/mihomo.log").takeIf(File::isFile)?.writeText("")
                    File(filesDir, "mihomo-root/supervisor.log").takeIf(File::isFile)?.writeText("")
                    ProxyTProxyService.clearLastError()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        } catch (error: Throwable) {
            result.error("native_error", error.message, null)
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

    private fun androidProxySettings(): Map<String, Any> = mapOf(
        "transport" to preferences.transport,
        "bypassLan" to preferences.rootBypassLan,
        "ipv6" to preferences.rootIpv6,
    )

    private fun saveAndroidProxySettings(call: MethodCall, result: MethodChannel.Result) {
        RuntimeEdits.edit(::requireConfigEditable) {
            call.argument<String>("transport")?.let(preferences::saveRootTransport)
            call.argument<Boolean>("bypassLan")?.let { preferences.rootBypassLan = it }
            call.argument<Boolean>("ipv6")?.let { preferences.rootIpv6 = it }
        }
        result.success(androidProxySettings())
    }

    private fun requireRootAccess() {
        try {
            RootShell.requireRoot()
        } catch (error: Exception) {
            throw IllegalStateException("请授予 Mclash Root 权限：${error.message}", error)
        }
    }

    private fun vpnTunnelSettings(): Map<String, Any> = mapOf(
        "mtu" to preferences.vpnMtu,
        "tcpBufferSize" to preferences.tcpBufferSize,
        "ipv4DnsServers" to listOf(VpnDnsRuntime.VPN_DNS_ADDRESS),
        "ipv6Enabled" to preferences.vpnIpv6Enabled,
        "bypassLan" to preferences.vpnBypassLan,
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
        requireConfigEditable()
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
        requireConfigEditable()
        val name = call.argument<String>("name") ?: error("订阅名称不能为空")
        val url = call.argument<String>("url") ?: error("订阅链接不能为空")
        runAsync(result, "mclash-add-subscription") {
            configStore.addSubscription(name, url, call.argument<Map<String, String>>("subscriptionNames"), call.argument<Map<String, Boolean>>("subscriptionResolveDomains"))
            configStore.listMaps()
        }
    }

    private fun updateSubscription(call: MethodCall, result: MethodChannel.Result) {
        requireConfigEditable()
        val id = call.argument<String>("id") ?: error("配置 ID 不能为空")
        val name = call.argument<String>("name") ?: error("订阅名称不能为空")
        val url = call.argument<String>("url") ?: error("订阅链接不能为空")
        runAsync(result, "mclash-update-subscription") {
            configStore.updateSubscription(id, name, url, call.argument<Map<String, String>>("subscriptionNames"), call.argument<Map<String, Boolean>>("subscriptionResolveDomains"))
            configStore.listMaps()
        }
    }

    private fun editSubscriptionAirport(call: MethodCall, result: MethodChannel.Result) {
        requireConfigEditable()
        val id = call.argument<String>("id") ?: error("配置 ID 不能为空")
        runAsync(result, "mclash-edit-airport") {
            configStore.editSubscriptionAirport(id, call.argument<String>("oldUrl"), call.argument<String>("name"),
                call.argument<String>("url"), call.argument<List<String>>("order"), call.argument<Boolean>("resolveDomains"))
            configStore.listMaps()
        }
    }

    private fun refreshSubscription(call: MethodCall, result: MethodChannel.Result) {
        requireConfigEditable()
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
        requireConfigEditable()
        val id = call.argument<String>("id")
        val content = call.argument<String>("content") ?: error("配置内容不能为空")
        runAsync(result, "mclash-save-config-content") {
            requireConfigEditable()
            configStore.saveContent(id, content)
            configStore.listMaps()
        }
    }

    private fun testSubscriptionUrl(call: MethodCall, result: MethodChannel.Result) {
        val id = call.argument<String>("id") ?: error("配置 ID 不能为空")
        runAsync(result, "mclash-test-subscription-url") { configStore.testSubscriptionUrl(id) }
    }

    private fun selectConfig(call: MethodCall, result: MethodChannel.Result) {
        requireProxyStopped()
        val id = call.argument<String>("id") ?: error("配置 ID 不能为空")
        configStore.select(id)
        result.success(configInfo())
    }

    private fun renameConfig(call: MethodCall, result: MethodChannel.Result) {
        requireConfigEditable()
        val id = call.argument<String>("id") ?: error("配置 ID 不能为空")
        val name = call.argument<String>("name") ?: error("配置名称不能为空")
        configStore.rename(id, name)
        result.success(configStore.listMaps())
    }

    private fun deleteConfig(call: MethodCall, result: MethodChannel.Result) {
        val id = call.argument<String>("id") ?: error("配置 ID 不能为空")
        val profiles = RuntimeEdits.delete(::requireProxyStopped) {
            configStore.delete(id)
            configStore.listMaps()
        }
        result.success(profiles)
    }

    private fun saveVpnTunnelSettings(
        call: MethodCall,
        result: MethodChannel.Result,
    ) {
        val mtu = call.argument<Int>("mtu")
        val tcpBufferSize = call.argument<Int>("tcpBufferSize")
        require(mtu == null || mtu in 576..9000) { "MTU 必须在 576 到 9000 之间" }
        require(tcpBufferSize == null || tcpBufferSize in 4096..1048576) {
            "TCP 缓冲必须在 4096 到 1048576 之间"
        }
        mtu?.let { preferences.vpnMtu = it }
        tcpBufferSize?.let { preferences.tcpBufferSize = it }
        call.argument<Boolean>("ipv6Enabled")?.let { preferences.vpnIpv6Enabled = it }
        call.argument<Boolean>("bypassLan")?.let { preferences.vpnBypassLan = it }
        result.success(vpnTunnelSettings())
    }

    private fun requireConfigEditable() {
        check(!UnifiedProxy.transitioning && !RootCoreProcess.hasCleanupFailure()) { "代理正在启动、停止或清理规则，请稍后保存配置" }
        configStore.preserveRuntimeProfile()
    }

    private fun requireProxyStopped() {
        require(!UnifiedProxy.vpnActive && !UnifiedProxy.rootActive && !MihomoProcess.isRunning()) {
            "请先停止代理再修改配置"
        }
    }

    private fun runAsync(
        result: MethodChannel.Result,
        threadName: String,
        block: () -> Any?,
    ) {
        Thread({
            try {
                val value = if (threadName in CONFIG_WRITE_WORKERS) {
                    RuntimeEdits.edit(::requireConfigEditable, block)
                } else block()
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

    private fun prepareVpn(result: MethodChannel.Result) {
        if (preferences.transport != "vpn") {
            runAsync(result, "root-authorization") { requireRootAccess(); true }
            return
        }
        val intent = VpnService.prepare(this)
        if (intent == null) {
            result.success(true)
            return
        }
        check(pendingVpnResult == null) { "VPN 授权窗口已打开" }
        pendingVpnResult = result
        startActivityForResult(intent, REQUEST_VPN)
    }

    private fun startProxy(result: MethodChannel.Result) {
        require(configStore.exists()) { "请先选择有效的配置文件" }
        if (preferences.transport != "vpn") {
            runAsync(result, "root-start-waiter") {
                requireRootAccess()
                check(preferences.transport != "vpn") { "代理模式已变更，请重新启动" }
                ProxyTProxyService.start(this)
                val deadline = System.currentTimeMillis() + START_TIMEOUT_MS
                while (!ProxyTProxyService.running && System.currentTimeMillis() < deadline) {
                    ProxyTProxyService.lastError?.let { error(it) }
                    Thread.sleep(100)
                }
                check(ProxyTProxyService.running) { "Root 代理启动超时" }
                null
            }
            return
        }
        ProxyVpnService.start(this)

        Thread({
            val deadline = System.currentTimeMillis() + START_TIMEOUT_MS
            while (System.currentTimeMillis() < deadline) {
                if (ProxyVpnService.running) {
                    runOnUiThread { result.success(null) }
                    return@Thread
                }
                ProxyVpnService.lastError?.let { message ->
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

    private fun stopProxy(result: MethodChannel.Result) {
        if (UnifiedProxy.rootActive) {
            runAsync(result, "root-stop-waiter") {
                requireRootAccess()
                stopRootProxyAndWait()
                null
            }
            return
        }
        ProxyVpnService.stop(this)
        Thread({
            val deadline = System.currentTimeMillis() + STOP_TIMEOUT_MS
            while (ProxyVpnService.stopping && System.currentTimeMillis() < deadline) Thread.sleep(100)
            runOnUiThread {
                if (ProxyVpnService.stopping) result.error("stop_timeout", ProxyVpnService.lastError ?: "代理停止超时", null)
                else result.success(null)
            }
        }, "mclash-stop-waiter").start()
    }

    private fun restartProxy(result: MethodChannel.Result) {
        if (UnifiedProxy.rootActive) {
            Thread({
                try {
                    requireRootAccess()
                    stopRootProxyAndWait()
                    runOnUiThread { runCatching { startProxy(result) }.onFailure { result.error("start_failed", it.message, null) } }
                } catch (error: Throwable) {
                    runOnUiThread { result.error("restart_failed", error.message, null) }
                }
            }, "root-restart-waiter").start()
            return
        }
        ProxyVpnService.stop(this)
        Thread({
            val deadline = System.currentTimeMillis() + STOP_TIMEOUT_MS
            while (
                System.currentTimeMillis() < deadline &&
                (ProxyVpnService.running || ProxyVpnService.starting || ProxyVpnService.stopping)
            ) {
                Thread.sleep(100)
            }
            if (ProxyVpnService.running || ProxyVpnService.starting || ProxyVpnService.stopping) {
                runOnUiThread {
                    result.error("restart_timeout", ProxyVpnService.lastError ?: "代理停止超时，无法应用新配置", null)
                }
                return@Thread
            }
            runOnUiThread { runCatching { startProxy(result) }.onFailure { result.error("start_failed", it.message, null) } }
        }, "mclash-restart-waiter").start()
    }

    private fun stopRootProxyAndWait() {
        ProxyTProxyService.stop(this)
        val deadline = System.currentTimeMillis() + ROOT_STOP_TIMEOUT_MS
        while (UnifiedProxy.rootActive && System.currentTimeMillis() < deadline) {
            ProxyTProxyService.lastError?.let { error(it) }
            Thread.sleep(100)
        }
        ProxyTProxyService.lastError?.let { error(it) }
        check(!UnifiedProxy.rootActive) { "Root 规则清理未完成，请查看日志" }
    }

    private fun updateCore(result: MethodChannel.Result) = runAsync(result, "root-core-update") {
        synchronized(coreUpdateLock) {
            var resume = false
            var switchedVersion: String? = null
            var previous: String? = null
            try {
                RuntimeEdits.edit({
                    check(!ProxyTProxyService.starting && RootCoreProcess.verifiedRunning(this) && RootCoreProcess.probeRunning()) { "请先开启代理再更新内核" }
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
    }

    private fun pauseForCoreUpdate() {
        if (ProxyTProxyService.running || ProxyTProxyService.starting || RootCoreProcess.isRunning()) {
            ProxyTProxyService.stop(this)
            val deadline = System.currentTimeMillis() + ROOT_STOP_TIMEOUT_MS
            while ((ProxyTProxyService.running || ProxyTProxyService.starting || ProxyTProxyService.tileStopPending) &&
                System.currentTimeMillis() < deadline) Thread.sleep(100)
        }
        check(!UnifiedProxy.rootActive) { "Root 代理或规则清理仍在运行" }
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
            val runningVersion = CoreUpdater.controllerVersion(RootCoreProcess.runningConnection(this))
            check(runningVersion == expectedVersion) {
                "代理已启动，但运行内核为 $runningVersion，预期为 $expectedVersion"
            }
        }
    }

    private fun startupDiagnostics(): String {
        val binary = File(applicationInfo.nativeLibraryDir, "libmihomo.so")
        val config = configStore.configFile
        val active = configStore.activeProfile()
        val home = UnifiedProxy.runtimeFile(this, "runtime.yaml", UnifiedProxy.rootSelectedOrActive(this)).parentFile!!
        val runtime = File(home, "runtime.yaml")
        val mihomoLog = File(home, "mihomo.log")
        val hevLog = File(filesDir, "runtime/hev.log")

        fun describe(file: File): String =
            "path=${file.absolutePath}\n" +
                "exists=${file.isFile}, size=${if (file.exists()) file.length() else 0}, " +
                "readable=${file.canRead()}, executable=${file.canExecute()}"

        fun tail(file: File, lines: Int): String =
            runCatching {
                if (!file.isFile) {
                    "文件不存在"
                } else {
                    redactSensitiveText(readTailLines(file, lines))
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
                "service: running=${ProxyVpnService.running}, " +
                    "starting=${ProxyVpnService.starting}",
            )
            appendLine("mihomoProcess=${MihomoProcess.isRunning()}")
            appendLine("lastError=${ProxyVpnService.lastError ?: "(无)"}")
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
            appendLine("----- hev.log 最后 200 行 -----")
            appendLine(
                if (preferences.debugLoggingEnabled || hevLog.length() > 0) {
                    tail(hevLog, 200)
                } else {
                    "调试日志已关闭，且没有已有 HEV 日志"
                },
            )
        }
    }

    private fun readDebugLog(call: MethodCall): String {
        val name = call.argument<String>("name") ?: error("缺少日志名称")
        val file = when (name) {
            "Mclash.log" -> File(filesDir, "runtime/startup.log")
            "mihomo.log" -> UnifiedProxy.runtimeFile(this, "mihomo.log", UnifiedProxy.rootSelectedOrActive(this))
            "supervisor.log" -> File(filesDir, "mihomo-root/supervisor.log")
            "hev.log" -> File(filesDir, "runtime/hev.log")
            else -> error("未知日志：$name")
        }
        if (!file.isFile) return "$name 尚未生成"
        return redactSensitiveText(readTailLines(file, 500))
            .ifBlank { "$name 为空" }
    }

    private fun saveAppFilter(call: MethodCall, result: MethodChannel.Result) {
        val mode = call.argument<String>("mode") ?: AppPreferences.MODE_EXCLUDE_SELECTED
        require(
            mode == AppPreferences.MODE_ONLY_SELECTED ||
                mode == AppPreferences.MODE_EXCLUDE_SELECTED,
        ) { "未知分应用模式" }

        val packages = call.argument<List<String>>("packageNames")?.toSet() ?: emptySet()
        preferences.appProxyMode = mode
        preferences.selectedPackages = packages
        result.success(null)
    }

    override fun onPostResume() {
        super.onPostResume()
        handleTileStartRequest()
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        handleTileStartRequest()
    }

    private fun startProxyFromTile() {
        runCatching { ProxyVpnService.start(this) }.onFailure { error ->
            Toast.makeText(this, error.message, Toast.LENGTH_SHORT)
                .apply { setGravity(Gravity.TOP or Gravity.CENTER_HORIZONTAL, 0, 96) }
                .show()
        }
    }

    private fun handleTileStartRequest() {
        if (!intent.getBooleanExtra(EXTRA_START_FROM_TILE, false)) return
        intent.removeExtra(EXTRA_START_FROM_TILE)

        if (UnifiedProxy.vpnActive || UnifiedProxy.rootActive) {
            QuickSettingsTileUpdater.request(this)
            return
        }

        val store = ConfigStore(this)
        if (!store.exists()) {
            Toast.makeText(this, "请先添加配置", Toast.LENGTH_SHORT)
                .apply { setGravity(Gravity.TOP or Gravity.CENTER_HORIZONTAL, 0, 96) }
                .show()
            QuickSettingsTileUpdater.request(this)
            return
        }

        if (preferences.transport != "vpn") {
            Thread({
                runCatching {
                    requireRootAccess()
                    ProxyTProxyService.start(this)
                }.onFailure { error ->
                    runOnUiThread { Toast.makeText(this, error.message, Toast.LENGTH_LONG).show() }
                }
            }, "root-tile-start").start()
            return
        }

        val permissionIntent = VpnService.prepare(this)
        if (permissionIntent == null) {
            startProxyFromTile()
            QuickSettingsTileUpdater.request(this)
        } else {
            pendingTileVpnRequest = true
            startActivityForResult(permissionIntent, REQUEST_VPN_TILE)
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

    @Deprecated("Required by FlutterActivity for document and VPN permission results")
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
            REQUEST_VPN -> {
                val result = pendingVpnResult ?: return
                pendingVpnResult = null
                result.success(resultCode == Activity.RESULT_OK)
            }
            REQUEST_VPN_TILE -> {
                if (!pendingTileVpnRequest) return
                pendingTileVpnRequest = false
                if (resultCode == Activity.RESULT_OK) {
                    startProxyFromTile()
                } else {
                    Toast.makeText(
                        this,
                        "未获得 VPN 授权",
                        Toast.LENGTH_SHORT,
                    ).apply {
                        setGravity(Gravity.TOP or Gravity.CENTER_HORIZONTAL, 0, 96)
                    }.show()
                }
                QuickSettingsTileUpdater.request(this)
            }
        }
    }

    companion object {
        private val SAVED_CONFIG_METHODS = setOf(
            "saveAppFilter", "saveVpnTunnelSettings", "importConfigs", "addSubscription",
            "setDebugLoggingEnabled", "setCoreMemoryProfile", "clearDebugLogs", "enableDeveloperMode", "disableDeveloperMode", "saveCoreConnectionSettings",
            "updateSubscription", "editSubscriptionAirport", "refreshSubscription", "saveConfigContent", "renameConfig",
        )
        private val MUTATING_METHODS = setOf(
            "saveAppFilter", "saveVpnTunnelSettings", "setDebugLoggingEnabled", "setCoreMemoryProfile", "clearDebugLogs",
            "importConfigs", "addSubscription", "updateSubscription", "editSubscriptionAirport", "refreshSubscription",
            "saveConfigContent", "selectConfig", "renameConfig", "deleteConfig",
        )
        private val CONFIG_WRITE_WORKERS = setOf(
            "mclash-save-core-settings", "mclash-import-configs", "mclash-add-subscription", "mclash-update-subscription",
            "mclash-refresh-subscription", "mclash-edit-airport", "mclash-save-config-content", "mclash-save-app-filter",
        )
        const val EXTRA_START_FROM_TILE = "start_from_quick_settings_tile"

        private const val CHANNEL = "mclash/native"
        private const val REQUEST_QR_IMAGE = 7011
        private const val REQUEST_NODE_FILE = 7010
        private const val REQUEST_CONFIG = 7001
        private const val REQUEST_VPN = 7002
        private const val REQUEST_VPN_TILE = 7003
        private const val REQUEST_DEVICE_REGISTRATION_EXPORT = 7004
        private const val USAGE_NOTICE_VERSION = 1
        private val coreUpdateLock = Any()
        private const val START_TIMEOUT_MS = 200_000L
        private const val STOP_TIMEOUT_MS = 15_000L
        private const val ROOT_STOP_TIMEOUT_MS = 95_000L
    }
}
