package com.liuyihtu.mclash

internal const val CONFIG_VALIDATION_TIMEOUT_SECONDS = 60L

internal object DefaultGeoxUrl {
    val ENTRIES = linkedMapOf(
        "geoip" to "https://v6.gh-proxy.org/https://github.com/MetaCubeX/meta-rules-dat/releases/download/latest/geoip.dat",
        "geosite" to "https://v6.gh-proxy.org/https://github.com/MetaCubeX/meta-rules-dat/releases/download/latest/geosite.dat",
        "mmdb" to "https://v6.gh-proxy.org/https://github.com/MetaCubeX/meta-rules-dat/releases/download/latest/country.mmdb",
    )

    fun applyIfMissing(config: MutableMap<String, Any?>) {
        if (config["geox-url"] == null) {
            config["geox-url"] = linkedMapOf<String, Any?>().apply { putAll(ENTRIES) }
        }
    }
}
