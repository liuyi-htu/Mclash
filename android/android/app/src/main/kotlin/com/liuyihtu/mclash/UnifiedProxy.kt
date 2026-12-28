package com.liuyihtu.mclash

import android.content.Context
import java.io.File

internal object UnifiedProxy {
    val vpnActive: Boolean
        get() = ProxyVpnService.running || ProxyVpnService.starting ||
            ProxyVpnService.startRequested || ProxyVpnService.stopping

    val rootActive: Boolean
        get() = ProxyTProxyService.starting || ProxyTProxyService.tileStopPending ||
            RootCoreProcess.hasPendingRuntime()

    // Written on the main thread, read by outbound workers. A restart includes
    // a short interval in which neither service reports a live core.
    @Volatile var pendingOperation: String? = null

    val transitioning: Boolean
        get() = pendingOperation != null || ProxyVpnService.starting || ProxyVpnService.startRequested ||
            ProxyVpnService.stopping || ProxyTProxyService.starting || ProxyTProxyService.tileStopPending

    fun status(): String = when {
        ProxyVpnService.stopping -> "stopping"
        ProxyVpnService.running -> "running"
        ProxyVpnService.starting || ProxyVpnService.startRequested -> "starting"
        else -> RootCoreProcess.status(ProxyTProxyService.starting, ProxyTProxyService.tileStopPending)
    }

    fun outboundStatus(): String {
        pendingOperation?.let { return it }
        val state = status()
        pendingOperation?.let { return it }
        if (state == "stopped" && (vpnActive || rootActive || MihomoProcess.isRunning())) {
            return "unknown"
        }
        return state
    }

    fun rootSelectedOrActive(context: Context): Boolean =
        rootActive || (!vpnActive && AppPreferences(context).transport != "vpn")

    fun runtimeFile(context: Context, name: String, root: Boolean): File =
        File(context.filesDir, if (root) "mihomo-root/$name" else "mihomo/$name")

    fun previewConfig(context: Context, config: File): String =
        if (rootSelectedOrActive(context)) RootCoreProcess.previewConfig(context, config)
        else MihomoProcess.previewConfig(context, config)
}
