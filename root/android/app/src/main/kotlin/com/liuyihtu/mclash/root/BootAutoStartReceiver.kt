package com.liuyihtu.mclash.root

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.util.Log

class BootAutoStartReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != Intent.ACTION_BOOT_COMPLETED ||
            !AppPreferences(context).bootAutoStartEnabled
        ) return

        try {
            ProxyTProxyService.start(context)
        } catch (error: IllegalStateException) {
            Log.w("BootAutoStartReceiver", "无法在开机后启动 Root 代理", error)
        } catch (error: SecurityException) {
            Log.w("BootAutoStartReceiver", "无法在开机后启动 Root 代理", error)
        }
    }
}
