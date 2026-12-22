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

    val transitioning: Boolean
        get() = ProxyVpnService.starting || ProxyVpnService.startRequested ||
            ProxyVpnService.stopping || ProxyTProxyService.starting || ProxyTProxyService.tileStopPending

    fun status(): String = when {
        ProxyVpnService.stopping -> "stopping"
        ProxyVpnService.running -> "running"
        ProxyVpnService.starting || ProxyVpnService.startRequested -> "starting"
        else -> RootCoreProcess.status(ProxyTProxyService.starting, ProxyTProxyService.tileStopPending)
    }

    fun rootSelectedOrActive(context: Context): Boolean =
        rootActive || (!vpnActive && AppPreferences(context).transport != "vpn")

    fun runtimeFile(context: Context, name: String, root: Boolean): File =
        File(context.filesDir, if (root) "mihomo-root/$name" else "mihomo/$name")

    fun previewConfig(context: Context, config: File): String =
        if (rootSelectedOrActive(context)) RootCoreProcess.previewConfig(context, config)
        else MihomoProcess.previewConfig(context, config)
}
