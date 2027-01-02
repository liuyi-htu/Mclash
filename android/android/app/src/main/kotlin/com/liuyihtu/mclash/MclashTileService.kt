package com.liuyihtu.mclash

import android.app.PendingIntent
import android.content.Intent
import android.graphics.drawable.Icon
import android.net.VpnService
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.service.quicksettings.Tile
import android.service.quicksettings.TileService
import android.view.Gravity
import android.widget.Toast

class MclashTileService : TileService() {
    private val handler = Handler(Looper.getMainLooper())

    override fun onTileAdded() {
        super.onTileAdded()
        updateTileState()
    }

    override fun onStartListening() {
        super.onStartListening()
        updateTileState()
    }

    override fun onClick() {
        super.onClick()

        val action = Runnable {
            RootCoreProcess.initialize(this)
            if (ProxyVpnService.stopping || ProxyTProxyService.tileStopPending) return@Runnable
            if (UnifiedProxy.rootActive) {
                runCatching { ProxyTProxyService.stop(this) }.onFailure { error ->
                    StartupLog.append(this, "quick settings error: ${error.message}", level = "error")
                    Toast.makeText(
                        this,
                        interfaceResources().getString(R.string.tile_proxy_operation_failed),
                        Toast.LENGTH_SHORT,
                    ).show()
                }
                updateTileState()
                return@Runnable
            }
            val store = ConfigStore(this)
            if (!store.exists()) {
                Toast.makeText(
                    this,
                    interfaceResources().getString(R.string.tile_profile_required),
                    Toast.LENGTH_SHORT,
                ).apply {
                    setGravity(Gravity.TOP or Gravity.CENTER_HORIZONTAL, 0, 96)
                }.show()
                openMainActivity(requestStart = false)
                updateTileState()
                return@Runnable
            }

            if (ProxyVpnService.running || ProxyVpnService.starting) {
                ProxyVpnService.stop(this)
                updateTileState()
                handler.postDelayed(::updateTileState, 700)
                return@Runnable
            }

            if (AppPreferences(this).transport != "vpn") {
                openMainActivity(requestStart = true)
                return@Runnable
            }
            if (VpnService.prepare(this) == null) {
                runCatching { ProxyVpnService.start(this) }.onFailure { error ->
                    StartupLog.append(this, "quick settings error: ${error.message}", level = "error")
                    Toast.makeText(
                        this,
                        interfaceResources().getString(R.string.tile_proxy_operation_failed),
                        Toast.LENGTH_SHORT,
                    )
                        .apply { setGravity(Gravity.TOP or Gravity.CENTER_HORIZONTAL, 0, 96) }
                        .show()
                }
                updateTileState()
                handler.postDelayed(::updateTileState, 700)
            } else {
                Toast.makeText(
                    this,
                    interfaceResources().getString(R.string.tile_vpn_permission),
                    Toast.LENGTH_SHORT,
                ).apply {
                    setGravity(Gravity.TOP or Gravity.CENTER_HORIZONTAL, 0, 96)
                }.show()
                openMainActivity(requestStart = true)
            }
        }

        if (isLocked) {
            unlockAndRun(action)
        } else {
            action.run()
        }
    }

    private fun updateTileState() {
        val tile = qsTile ?: return
        val store = ConfigStore(this)
        val profile = store.activeProfile()
        val hasConfig = profile != null && store.exists()
        val active = UnifiedProxy.vpnActive || UnifiedProxy.rootActive
        val stopping = ProxyVpnService.stopping || ProxyTProxyService.tileStopPending
        val label = profile?.name
            ?.trim()
            ?.takeIf { it.isNotEmpty() }
            ?.take(MAX_TILE_LABEL_LENGTH)
            ?: "Mclash"

        tile.icon = Icon.createWithResource(this, R.drawable.ic_qs_clash)
        tile.label = label
        val strings = interfaceResources()
        tile.contentDescription = when {
            !hasConfig -> strings.getString(R.string.tile_unconfigured, label)
            stopping -> strings.getString(R.string.tile_stopping, label)
            ProxyVpnService.starting || ProxyTProxyService.starting -> strings.getString(R.string.tile_starting, label)
            active -> strings.getString(R.string.tile_running, label)
            else -> strings.getString(R.string.tile_stopped, label)
        }
        tile.state = when {
            !hasConfig || stopping -> Tile.STATE_UNAVAILABLE
            active -> Tile.STATE_ACTIVE
            else -> Tile.STATE_INACTIVE
        }
        tile.updateTile()
    }

    private fun openMainActivity(requestStart: Boolean) {
        val intent = packageManager.getLaunchIntentForPackage(packageName)
            ?.apply {
                addFlags(
                    Intent.FLAG_ACTIVITY_NEW_TASK or
                        Intent.FLAG_ACTIVITY_CLEAR_TOP or
                        Intent.FLAG_ACTIVITY_SINGLE_TOP,
                )
                putExtra(MainActivity.EXTRA_START_FROM_TILE, requestStart)
            }
            ?: return

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            val pendingIntent = PendingIntent.getActivity(
                this,
                8112,
                intent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
            startActivityAndCollapse(pendingIntent)
        } else {
            @Suppress("DEPRECATION")
            startActivityAndCollapse(intent)
        }
    }

    companion object {
        private const val MAX_TILE_LABEL_LENGTH = 18
    }
}
