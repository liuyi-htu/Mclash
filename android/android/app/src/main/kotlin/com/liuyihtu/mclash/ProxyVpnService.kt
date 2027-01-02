package com.liuyihtu.mclash

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Intent
import android.content.pm.PackageManager
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.net.VpnService
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.ParcelFileDescriptor
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat
import hev.htproxy.TProxyService
import java.io.File
import java.util.concurrent.Executors
import java.util.concurrent.ScheduledExecutorService
import java.util.concurrent.ScheduledFuture
import java.util.concurrent.TimeUnit

class ProxyVpnService : VpnService() {
    private val mainHandler = Handler(Looper.getMainLooper())

    private var logMaintenance: ScheduledExecutorService? = null
    private var logMaintenanceTask: ScheduledFuture<*>? = null
    private var networkCallback: ConnectivityManager.NetworkCallback? = null

    private var latestStartId = 0
    private var cleanupQueued = false
    private var cleanupComplete = false
    private var cleanupRequest: VpnLifecycle.StopRequest? = null
    private var destroyed = false
    private var session = 0
    private var activeConfigName = "未命名配置"

    override fun onCreate() {
        super.onCreate()
        createNotificationChannel()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        latestStartId = startId
        when (intent?.action) {
            ACTION_STOP -> {
                requestStop(startId)
            }
            else -> startProxy()
        }
        return START_NOT_STICKY
    }

    override fun onBind(intent: Intent?): IBinder? = super.onBind(intent)

    override fun onDestroy() {
        destroyed = true
        unregisterNetworkCallback()
        logMaintenance?.shutdownNow()
        logMaintenance = null
        if (cleanupComplete) {
            lifecycle.finishStop(success = true, request = cleanupRequest)
            QuickSettingsTileUpdater.request(this)
        } else {
            requestStop(null)
        }
        super.onDestroy()
    }

    override fun onRevoke() {
        lifecycle.requestStop()
        mainHandler.post { requestStop(latestStartId) }
    }

    private fun startProxy() {
        if (destroyed || running || starting || stopping) return
        lastError = null
        try {
            RuntimeEdits.start {
                check(lifecycle.beginStart()) { "代理启动已取消或正在停止" }
            }
        } catch (error: Throwable) {
            lifecycle.cancelStartRequest()
            lastError = error.message
            stopSelf()
            return
        }
        cleanupComplete = false
        val currentSession = ++session
        QuickSettingsTileUpdater.request(this)
        StartupLog.reset(this)
        StartupLog.append(this, "starting vpn proxy (abi=${Build.SUPPORTED_ABIS.joinToString()})")
        try {
            startForeground(NOTIFICATION_ID, buildNotification(interfaceResources().getString(R.string.starting_mihomo)))
        } catch (error: Throwable) {
            lastError = "无法启动前台 VPN 服务：${error.message}"
            StartupLog.append(this, "failed to start foreground vpn service: ${error.message}", level = "error")
            requestStop(latestStartId)
            return
        }

        worker.execute {
            try {
                val configStore = ConfigStore(this)
                activeConfigName = configStore.activeProfile()?.name ?: "未命名配置"
                StartupLog.append(
                    this,
                    "config check (exists=${configStore.exists()}, size=${configStore.configFile.length()})",
                )
                require(configStore.exists()) { "请先上传配置文件" }

                val preferences = AppPreferences(this)
                // No periodic disk checks or idle scheduler thread when debug logs are disabled.
                if (preferences.debugLoggingEnabled) {
                    val scheduler = logMaintenance ?: Executors.newSingleThreadScheduledExecutor().also { logMaintenance = it }
                    logMaintenanceTask = scheduler.scheduleWithFixedDelay({
                        for (path in listOf("mihomo/core.log", "runtime/hev.log")) {
                            runCatching { DebugLogLimits.trim(File(filesDir, path)) }
                                .onFailure { StartupLog.append(this, "log maintenance failed: ${it.message}", level = "warn") }
                        }
                    }, 0, 2, TimeUnit.SECONDS)
                }
                val vpnMtu = preferences.vpnMtu
                val tcpBufferSize = preferences.tcpBufferSize
                val ipv4DnsServers = listOf(VpnDnsRuntime.VPN_DNS_ADDRESS)
                val ipv6Enabled = preferences.vpnIpv6Enabled
                val bypassLan = preferences.vpnBypassLan
                StartupLog.append(
                    this,
                    "per-app filter (mode=${preferences.appProxyMode}, selected=${preferences.selectedPackages.size})",
                )
                if (
                    preferences.appProxyMode == AppPreferences.MODE_ONLY_SELECTED &&
                    preferences.selectedPackages.none { it != packageName }
                ) {
                    error("“仅代理选中的应用”模式下至少选择一个应用")
                }

                // Start the selected core first, while the process still has an ordinary network route.
                val vpnCore = CoreUpdater.activeDescriptor(this).displayName
                StartupLog.append(this, "starting core ($vpnCore)")
                configStore.recordRuntimeProfile()
                val socksPort = MihomoProcess.start(
                    this, configStore.configFile,
                    ipv6Enabled = ipv6Enabled,
                    cancelled = { stopping },
                    onExit = { code -> componentExited(currentSession, "core exited unexpectedly ($vpnCore, code=$code)") },
                )
                StartupLog.append(this, "core listening on 127.0.0.1:$socksPort ($vpnCore)")
                if (stopping) error("启动已取消")

                StartupLog.append(this, "configuring vpn interface")
                val builder = Builder()
                    .setSession("Mclash")
                    .setMtu(vpnMtu)
                    .addAddress("198.18.0.1", 30)
                    .setBlocking(false)

                // Android blocks unsupported families for VPN UIDs. With IPv6
                // off, don't add an IPv6 address, route, DNS server or allowFamily.
                if (ipv6Enabled) {
                    builder.addAddress(IPV6_TUN_ADDRESS, 128)
                }
                addVpnRoutes(builder, ipv6Enabled, bypassLan)
                ipv4DnsServers.forEach(builder::addDnsServer)

                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    builder.setMetered(false)
                }

                applyPerAppFilter(builder, preferences)

                val tun = builder.establish() ?: error("无法创建 VPN 接口")
                tunDescriptor = tun
                StartupLog.append(
                    this,
                    "tun interface created (fd=${tun.fd}, mtu=$vpnMtu, " +
                        "dns4=${ipv4DnsServers.joinToString()}, " +
                        "ipv6=$ipv6Enabled, bypassLan=$bypassLan)",
                )

                val hevConfig = writeHevConfig(socksPort, vpnMtu, tcpBufferSize, ipv6Enabled)
                StartupLog.append(this, "starting hev tunnel (fd=${tun.fd})")
                TProxyService.onExit = { code ->
                    componentExited(currentSession, "hev tunnel exited unexpectedly (code=$code)")
                }
                tunnelListenerInstalled = true
                check(TProxyService.TProxyStartService(hevConfig.absolutePath, tun.fd)) {
                    "HevSocks5Tunnel 启动失败"
                }
                tunnelStarted = true
                StartupLog.append(this, "hev tunnel started")

                if (stopping) error("启动已取消")
                mainHandler.post {
                    if (destroyed || stopping || currentSession != session) return@post
                    if (!MihomoProcess.isRunning() || !TProxyService.TProxyIsRunning()) {
                        componentExited(currentSession, "native component exited before vpn startup completed")
                        return@post
                    }
                    if (!lifecycle.finishStart()) return@post
                    registerNetworkCallback()
                    QuickSettingsTileUpdater.request(this)
                    StartupLog.append(this, "vpn proxy ready")
                    val manager = getSystemService(NotificationManager::class.java)
                    manager.notify(
                        NOTIFICATION_ID,
                        buildNotification(interfaceResources().getString(R.string.running_profile, activeConfigName)),
                    )
                }
            } catch (error: Throwable) {
                lastError = error.message ?: error.javaClass.simpleName
                StartupLog.append(
                    this,
                    "vpn startup failed (${error.javaClass.name}: ${error.message})\n" +
                        error.stackTraceToString(),
                    level = "error",
                )
                // Keep admission closed until queued cleanup has completed.
                lifecycle.requestStop()
                mainHandler.post { requestStop(latestStartId) }
            }
        }
    }

    private fun writeHevConfig(
        socksPort: Int,
        mtu: Int,
        tcpBufferSize: Int,
        ipv6Enabled: Boolean,
    ): File {
        val directory = File(filesDir, "runtime").apply { mkdirs() }
        val debugLoggingEnabled = AppPreferences(this).debugLoggingEnabled
        val hevLog = File(directory, "hev.log")
        if (debugLoggingEnabled) {
            hevLog.writeText("", Charsets.UTF_8)
        }
        val logTarget = if (debugLoggingEnabled) hevLog.absolutePath else "/dev/null"
        val logLevel = if (debugLoggingEnabled) "debug" else "error"
        val taskStackSize = tcpBufferSize + 20480

        val hevFile = File(directory, "hev.yml")
        val hevContent = buildString {
            appendLine("tunnel:")
            appendLine("  mtu: $mtu")
            appendLine("  ipv4: 198.18.0.1")
            if (ipv6Enabled) {
                appendLine("  ipv6: '$IPV6_TUN_ADDRESS'")
            }
            appendLine("socks5:")
            appendLine("  address: 127.0.0.1")
            appendLine("  port: $socksPort")
            appendLine("  dns-port: ${VpnDnsRuntime.SOCKS_PORT}")
            appendLine("  udp: 'udp'")
            appendLine("misc:")
            appendLine("  log-file: '$logTarget'")
            appendLine("  log-level: $logLevel")
            appendLine("  task-stack-size: $taskStackSize")
            appendLine("  tcp-buffer-size: $tcpBufferSize")
        }
        writeFileAtomically(hevFile, hevContent.toByteArray(Charsets.UTF_8), mode600 = true)
        return hevFile
    }

    private fun addVpnRoutes(builder: Builder, ipv6Enabled: Boolean, bypassLan: Boolean) {
        val ipv4Routes = if (bypassLan) {
            resources.getStringArray(R.array.bypass_lan_ipv4_routes).asList()
        } else {
            listOf("0.0.0.0/0")
        }
        ipv4Routes.forEach { route -> addRoute(builder, route) }

        if (ipv6Enabled) {
            val ipv6Routes = if (bypassLan) {
                resources.getStringArray(R.array.bypass_lan_ipv6_routes).asList()
            } else {
                listOf("::/0")
            }
            ipv6Routes.forEach { route -> addRoute(builder, route) }
        }
    }

    private fun addRoute(builder: Builder, cidr: String) {
        val (address, prefixLength) = cidr.split('/', limit = 2)
        builder.addRoute(address, prefixLength.toInt())
    }

    private fun applyPerAppFilter(builder: Builder, preferences: AppPreferences) {
        PerAppFilter.apply(
            onlySelected = preferences.appProxyMode != AppPreferences.MODE_EXCLUDE_SELECTED,
            selected = preferences.selectedPackages,
            ownPackage = packageName,
            // Some Android/OEM Builders accept stale names without throwing.
            // Check installation explicitly; successful Builder calls alone are insufficient.
            isInstalled = { name ->
                try {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                        packageManager.getApplicationInfo(name, PackageManager.ApplicationInfoFlags.of(0))
                    } else {
                        @Suppress("DEPRECATION")
                        packageManager.getApplicationInfo(name, 0)
                    }
                    true
                } catch (_: PackageManager.NameNotFoundException) { false }
            },
            allow = { name ->
                try { builder.addAllowedApplication(name); true }
                catch (_: PackageManager.NameNotFoundException) { false }
            },
            disallow = { name ->
                try { builder.addDisallowedApplication(name); true }
                catch (_: PackageManager.NameNotFoundException) { false }
            },
        )
    }

    private fun registerNetworkCallback() {
        unregisterNetworkCallback()
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.N) return
        val cm = getSystemService(ConnectivityManager::class.java) ?: return
        val callback = object : ConnectivityManager.NetworkCallback() {
            override fun onAvailable(network: Network) {
                updateUnderlyingNetwork(cm, network)
            }

            override fun onLost(network: Network) {
                updateUnderlyingNetwork(cm, null)
            }

            override fun onCapabilitiesChanged(network: Network, capabilities: NetworkCapabilities) {
                if (capabilities.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_VPN)) {
                    updateUnderlyingNetwork(cm, network)
                }
            }
        }
        val request = NetworkRequest.Builder()
            .addCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
            .addCapability(NetworkCapabilities.NET_CAPABILITY_NOT_VPN)
            .build()
        runCatching {
            cm.registerNetworkCallback(request, callback)
            networkCallback = callback
        }.onFailure {
            StartupLog.append(this, "failed to register network callback: ${it.message}", level = "warn")
        }
    }

    private fun updateUnderlyingNetwork(cm: ConnectivityManager, candidate: Network?) {
        if (destroyed || stopping || !running) return
        runCatching {
            val active = candidate ?: cm.activeNetwork
            val caps = active?.let { cm.getNetworkCapabilities(it) }
            if (active != null && caps?.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_VPN) == true) {
                setUnderlyingNetworks(arrayOf(active))
            } else {
                setUnderlyingNetworks(null)
            }
        }.onFailure {
            StartupLog.append(this, "failed to update underlying network: ${it.message}", level = "warn")
        }
    }

    private fun unregisterNetworkCallback() {
        val callback = networkCallback ?: return
        networkCallback = null
        runCatching {
            getSystemService(ConnectivityManager::class.java)?.unregisterNetworkCallback(callback)
        }
    }

    private fun componentExited(currentSession: Int, message: String) {
        mainHandler.post {
            if (destroyed || stopping || currentSession != session || (!starting && !running)) return@post
            lastError = message
            StartupLog.appendCritical(this, message)
            requestStop(latestStartId)
        }
    }

    private fun requestStop(startId: Int?) {
        cleanupRequest = lifecycle.requestStop()
        QuickSettingsTileUpdater.request(this)
        if (cleanupQueued || worker.isShutdown) return
        cleanupQueued = true
        worker.execute {
            StartupLog.append(this, "vpn stop requested (startId=$startId)")
            val failure = runCatching { stopNativeComponents() }.exceptionOrNull()
            mainHandler.post {
                cleanupQueued = false
                if (failure != null) {
                    lastError = "代理清理失败：${failure.message}"
                    StartupLog.append(this, "vpn cleanup failed: ${failure.message}\n${failure.stackTraceToString()}", level = "error")
                    // Preserve stopping and resource handles for an explicit retry.
                } else {
                    StartupLog.append(this, "vpn proxy stopped")
                    cleanupComplete = true
                    stopForeground(STOP_FOREGROUND_REMOVE)
                    // A successful stopSelfResult schedules onDestroy. Keep admission closed
                    // until that old Service instance can no longer cancel a new start.
                    if (destroyed || !stopSelfResult(latestStartId)) {
                        lifecycle.finishStop(success = true, request = cleanupRequest)
                    }
                }
                QuickSettingsTileUpdater.request(this)
            }
        }
    }

    private fun stopNativeComponents() {
        val failures = mutableListOf<Throwable>()
        unregisterNetworkCallback()
        // Do not initialize a failed/missing JNI library during rollback.
        if (tunnelListenerInstalled) {
            runCatching { TProxyService.onExit = null; tunnelListenerInstalled = false }
                .onFailure { failures += it }
        }
        if (tunnelStarted) {
            logTunnelStats()
            runCatching {
                check(TProxyService.TProxyStopService()) { "Hev 原生线程停止失败" }
                tunnelStarted = false
            }.onFailure { failures += it }
        }
        // Closing TUN also removes the VPN route when another component fails.
        runCatching { tunDescriptor?.close(); tunDescriptor = null }.onFailure { failures += it }
        if (MihomoProcess.isRunning()) CoreSelectionSync.captureBeforeStop(this, root = false)
        runCatching { MihomoProcess.stop() }.onFailure { failures += it }
        logMaintenanceTask?.cancel(false)
        logMaintenanceTask = null
        if (failures.isNotEmpty()) {
            val error = IllegalStateException(failures.joinToString("；") { it.message ?: it.javaClass.simpleName })
            failures.forEach(error::addSuppressed)
            throw error
        }
    }

    private fun logTunnelStats() {
        runCatching { TProxyService.TProxyGetStats() }
            .onSuccess { stats ->
                if (stats.size >= 4) {
                    StartupLog.append(
                        this,
                        "hev stats (txPackets=${stats[0]}, txBytes=${stats[1]}, " +
                            "rxPackets=${stats[2]}, rxBytes=${stats[3]})",
                    )
                } else {
                    StartupLog.append(this, "unexpected hev stats length: ${stats.size}", level = "warn")
                }
            }
            .onFailure { error ->
                StartupLog.append(
                    this,
                    "failed to read hev stats (${error.javaClass.simpleName}: ${error.message})",
                    level = "warn",
                )
            }
    }

    private fun createNotificationChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager = getSystemService(NotificationManager::class.java)
        manager.createNotificationChannel(
            NotificationChannel(
                CHANNEL_ID,
                interfaceResources().getString(R.string.proxy_service),
                NotificationManager.IMPORTANCE_LOW,
            ),
        )
    }

    private fun buildNotification(text: String) = NotificationCompat.Builder(this, CHANNEL_ID)
        .setSmallIcon(android.R.drawable.ic_lock_lock)
        .setContentTitle("Mclash")
        .setContentText(text)
        .setOngoing(true)
        .setContentIntent(
            PendingIntent.getActivity(
                this,
                0,
                packageManager.getLaunchIntentForPackage(packageName),
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
            ),
        )
        .build()

    companion object {
        const val ACTION_START = "com.liuyihtu.mclash.START"
        const val ACTION_STOP = "com.liuyihtu.mclash.STOP"

        private val lifecycle = VpnLifecycle()
        // JNI and Mihomo are process-wide singletons. Keep their handles and serial
        // worker across Service destruction so a later explicit stop can retry cleanup.
        private val worker = Executors.newSingleThreadExecutor { task ->
            Thread(task, "mclash-vpn-worker").apply { isDaemon = true }
        }
        private var tunDescriptor: ParcelFileDescriptor? = null
        private var tunnelStarted = false
        private var tunnelListenerInstalled = false

        val running: Boolean get() = lifecycle.phase == VpnLifecycle.Phase.RUNNING
        val starting: Boolean get() = lifecycle.phase == VpnLifecycle.Phase.STARTING
        val stopping: Boolean get() = lifecycle.phase == VpnLifecycle.Phase.STOPPING

        @Volatile
        var lastError: String? = null
            private set

        private const val CHANNEL_ID = "proxy"
        private const val NOTIFICATION_ID = 1001
        private const val IPV6_TUN_ADDRESS = "fc00::1"

        val startRequested: Boolean get() = lifecycle.phase == VpnLifecycle.Phase.REQUESTED

        fun start(context: android.content.Context) {
            RuntimeEdits.start {
                RootCoreProcess.initialize(context)
                check(!UnifiedProxy.rootActive) { "请先停止 Root 代理并完成规则清理" }
                if (!lifecycle.requestStart()) return@start
                lastError = null
                try {
                    val intent = Intent(context, ProxyVpnService::class.java).setAction(ACTION_START)
                    ContextCompat.startForegroundService(context, intent)
                } catch (error: Throwable) {
                    lifecycle.cancelStartRequest()
                    throw error
                }
            }
        }

        fun stop(context: android.content.Context) {
            val previous = lifecycle.requestStop()
            try {
                context.startService(Intent(context, ProxyVpnService::class.java).setAction(ACTION_STOP))
            } catch (error: Throwable) {
                lifecycle.restoreFailedStopDelivery(previous)
                lastError = "无法发送停止请求：${error.message}"
                throw error
            }
        }

        fun clearLastError() {
            lastError = null
        }
    }
}
