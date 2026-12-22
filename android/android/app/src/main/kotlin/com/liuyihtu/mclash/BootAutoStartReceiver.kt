package com.liuyihtu.mclash

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.util.Log

class BootAutoStartReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val preferences = AppPreferences(context)
        if (intent.action != Intent.ACTION_BOOT_COMPLETED ||
            preferences.transport == "vpn" || !preferences.bootAutoStartEnabled
        ) return

        val pending = goAsync()
        Thread({
            try {
                check(RootShell.run("id -u", 5).trim() == "0") { "请授予 Mclash Root 权限" }
                ProxyTProxyService.start(context)
            } catch (error: Exception) {
                Log.w("BootAutoStartReceiver", "无法在开机后启动 Root 代理", error)
            } finally {
                pending.finish()
            }
        }, "root-boot-start").start()
    }
}
