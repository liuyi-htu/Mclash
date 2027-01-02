package com.liuyihtu.mclash

/** Mihomo checks configured hosts before applying the DNS IPv6 flag. */
internal fun removeIpv6Hosts(config: MutableMap<String, Any?>) {
    val hosts = config["hosts"] as? Map<*, *> ?: return
    // Hosts values can also be domain aliases. Only IPv6 literals contain a colon.
    fun isIpv6(value: Any?) = value is String && ':' in value
    config["hosts"] = hosts.mapNotNull { (name, value) ->
        when {
            isIpv6(value) -> null
            value is List<*> -> value.filterNot(::isIpv6).takeIf { it.isNotEmpty() }?.let { name to it }
            else -> name to value
        }
    }.toMap()
}
