package com.liuyihtu.mclash.root

import android.content.Context

internal class AppPreferences(context: Context) {
    private val preferences = context.getSharedPreferences("clash", Context.MODE_PRIVATE)

    // Retained for migration from the original single-config implementation.
    var configFileName: String?
        get() = preferences.getString(KEY_CONFIG_FILE_NAME, null)
        set(value) = preferences.edit().putString(KEY_CONFIG_FILE_NAME, value).apply()

    var configProfilesJson: String
        get() = preferences.getString(KEY_CONFIG_PROFILES, "[]") ?: "[]"
        set(value) = preferences.edit().putString(KEY_CONFIG_PROFILES, value).apply()

    var activeConfigId: String?
        get() = preferences.getString(KEY_ACTIVE_CONFIG_ID, null)
        set(value) = preferences.edit().putString(KEY_ACTIVE_CONFIG_ID, value).apply()

    var appProxyMode: String
        get() = preferences.getString(KEY_APP_PROXY_MODE, MODE_EXCLUDE_SELECTED)
            ?: MODE_EXCLUDE_SELECTED
        set(value) = preferences.edit().putString(KEY_APP_PROXY_MODE, value).apply()

    var coreMode: String?
        get() = preferences.getString("core_mode", null)?.takeIf(RootRuntimeMode::valid)
        set(value) {
            if (value != null && RootRuntimeMode.valid(value) && value != coreMode) {
                preferences.edit().putString("core_mode", value).commit()
            }
        }

    var selectedPackages: Set<String>
        get() = preferences.getStringSet(KEY_SELECTED_PACKAGES, emptySet())?.toSet()
            ?: emptySet()
        set(value) = preferences.edit().putStringSet(KEY_SELECTED_PACKAGES, value).apply()

    var debugLoggingEnabled: Boolean
        get() = preferences.getBoolean(KEY_DEBUG_LOGGING_ENABLED, false)
        set(value) = preferences.edit().putBoolean(KEY_DEBUG_LOGGING_ENABLED, value).apply()

    var bootAutoStartEnabled: Boolean
        get() = preferences.getBoolean("boot_auto_start_enabled", false)
        set(value) = preferences.edit().putBoolean("boot_auto_start_enabled", value).apply()

    var delayTestUrl: String
        get() {
            val stored = preferences.getString(KEY_DELAY_TEST_URL, DEFAULT_DELAY_TEST_URL)
                ?: DEFAULT_DELAY_TEST_URL
            return if (stored in LEGACY_DELAY_TEST_URLS) DEFAULT_DELAY_TEST_URL else stored
        }
        set(value) = preferences.edit().putString(KEY_DELAY_TEST_URL, value).apply()

    var delayResultsJson: String
        get() = preferences.getString(KEY_DELAY_RESULTS_JSON, "{}") ?: "{}"
        set(value) = preferences.edit().putString(KEY_DELAY_RESULTS_JSON, value).apply()

    val sharedInterfaces: Set<String>
        get() = preferences.getStringSet("shared_interfaces", emptySet())?.toSet() ?: emptySet()

    val networkSharingEnabled: Boolean
        get() = preferences.getBoolean("network_sharing_enabled", false)

    fun saveNetworkSharing(enabled: Boolean, interfaces: Set<String>) {
        check(preferences.edit()
            .putBoolean("network_sharing_enabled", enabled)
            .putStringSet("shared_interfaces", interfaces.toSet())
            .commit()) {
            "无法保存网络共享状态和接口记录"
        }
    }

    var coreConnectionSettings: CoreConnectionSettings
        get() = CoreConnectionSettings.fromJson(preferences.getString("core_connection_settings", "{}") ?: "{}")
        set(value) {
            value.validate()
            check(preferences.edit().putString("core_connection_settings", value.toJson()).commit()) { "无法保存内核连接设置" }
        }

    var rootTunStack: String
        get() = preferences.getString("root_tun_stack", RootRuntimeConfig.DEFAULT_TUN_STACK)
            ?.takeIf { it in RootRuntimeConfig.TUN_STACKS } ?: RootRuntimeConfig.DEFAULT_TUN_STACK
        set(value) {
            require(value in RootRuntimeConfig.TUN_STACKS) { "TUN 协议栈无效" }
            check(preferences.edit().putString("root_tun_stack", value).commit()) { "无法保存 TUN 协议栈" }
        }

    var rootProxyMode: String
        get() = preferences.getString("root_proxy_mode", "tun")?.takeIf { it in setOf("tun", "tproxy") } ?: "tun"
        set(value) {
            require(value in setOf("tun", "tproxy")) { "代理模式无效" }
            check(preferences.edit().putString("root_proxy_mode", value).commit()) { "无法保存代理模式" }
        }

    var rootIpv6: Boolean
        get() = preferences.getBoolean(KEY_ROOT_IPV6, false)
        set(value) = preferences.edit().putBoolean(KEY_ROOT_IPV6, value).apply()

    var rootBypassLan: Boolean
        get() = preferences.getBoolean(KEY_ROOT_BYPASS_LAN, true)
        set(value) = preferences.edit().putBoolean(KEY_ROOT_BYPASS_LAN, value).apply()

    var acceptedUsageNoticeVersion: Int
        get() = preferences.getInt(KEY_ACCEPTED_USAGE_NOTICE_VERSION, 0)
        set(value) = preferences.edit()
            .putInt(KEY_ACCEPTED_USAGE_NOTICE_VERSION, value)
            .apply()

    var developerModeEnabled: Boolean
        get() = preferences.getBoolean(KEY_DEVELOPER_MODE_ENABLED, false)
        set(value) = preferences.edit().putBoolean(KEY_DEVELOPER_MODE_ENABLED, value).apply()

    companion object {
        const val MODE_ONLY_SELECTED = "onlySelected"
        const val MODE_EXCLUDE_SELECTED = "excludeSelected"
        const val DEFAULT_DELAY_TEST_URL = "http://connect.rom.miui.com/generate_204"
        private val LEGACY_DELAY_TEST_URLS = setOf(
            "http://www.gstatic.com/generate_204",
            "https://www.gstatic.com/generate_204",
        )

        private const val KEY_CONFIG_FILE_NAME = "config_file_name"
        private const val KEY_CONFIG_PROFILES = "config_profiles_json"
        private const val KEY_ACTIVE_CONFIG_ID = "active_config_id"
        private const val KEY_APP_PROXY_MODE = "app_proxy_mode"
        private const val KEY_SELECTED_PACKAGES = "selected_packages"
        private const val KEY_DEBUG_LOGGING_ENABLED = "debug_logging_enabled"
        private const val KEY_DELAY_TEST_URL = "delay_test_url"
        private const val KEY_DELAY_RESULTS_JSON = "delay_results_json"
        private const val KEY_ROOT_IPV6 = "root_ipv6"
        private const val KEY_ROOT_BYPASS_LAN = "root_bypass_lan"
        private const val KEY_DEVELOPER_MODE_ENABLED = "developer_mode_enabled"
        private const val KEY_ACCEPTED_USAGE_NOTICE_VERSION =
            "accepted_usage_notice_version"
    }

}
