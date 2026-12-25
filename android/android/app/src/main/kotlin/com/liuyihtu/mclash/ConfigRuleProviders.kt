package com.liuyihtu.mclash

private const val DISABLED_RULE_PROVIDER_KEY = "mclash-disabled"
internal const val DEFAULT_HTTP_PROVIDER_PROXY_GROUP = "🌍 国外"
private val RULE_SET_REFERENCE = Regex("""(?:^|[,(])\s*RULE-SET\s*,\s*([^,)\r\n]+?)\s*(?=[,)])""")
private val DNS_RULE_SET_REFERENCE = Regex(
    """(?:^|,)\s*rule-set\s*:\s*([^,\r\n]+?)\s*(?=,|$)""",
    RegexOption.IGNORE_CASE,
)

internal fun isRuntimeRuleProviderEnabled(provider: Map<*, *>): Boolean =
    provider[DISABLED_RULE_PROVIDER_KEY] != true

private fun referencedRuntimeRuleProviders(config: Map<String, Any?>): Set<String> {
    val referenced = linkedSetOf<String>()
    fun collectRule(rule: Any?) {
        val text = rule as? String ?: return
        RULE_SET_REFERENCE.findAll(text).forEach { match ->
            val name = match.groupValues[1].trim()
            if (name.isNotEmpty()) referenced += name
        }
    }
    (config["rules"] as? List<*>)?.forEach(::collectRule)
    (config["sub-rules"] as? Map<*, *>)?.values?.forEach { list ->
        (list as? List<*>)?.forEach(::collectRule)
    }
    val dns = config["dns"] as? Map<*, *>
    val policy = dns?.get("nameserver-policy") as? Map<*, *>
    policy?.keys?.forEach { key ->
        val text = key as? String ?: return@forEach
        DNS_RULE_SET_REFERENCE.findAll(text).forEach { match ->
            val name = match.groupValues[1].trim()
            if (name.isNotEmpty()) referenced += name
        }
    }
    return referenced
}

private fun hasRuntimeProxyGroup(config: Map<String, Any?>, groupName: String): Boolean {
    val groups = config["proxy-groups"] as? List<*> ?: return false
    return groups.any { item ->
        (item as? Map<*, *>)?.get("name")?.toString() == groupName
    }
}

private fun normalizeHttpProviderProxy(provider: Map<*, *>, defaultProxy: String?): Map<Any?, Any?> {
    val copy = linkedMapOf<Any?, Any?>()
    provider.forEach { (k, v) ->
        if (k != DISABLED_RULE_PROVIDER_KEY) copy[k] = v
    }
    if (defaultProxy != null &&
        copy["type"]?.toString()?.equals("http", ignoreCase = true) == true &&
        copy["proxy"]?.toString().isNullOrBlank()
    ) {
        copy["proxy"] = defaultProxy
    }
    return copy
}

internal fun applyDefaultHttpProviderProxy(config: MutableMap<String, Any?>) {
    val defaultProxy = if (hasRuntimeProxyGroup(config, DEFAULT_HTTP_PROVIDER_PROXY_GROUP)) {
        DEFAULT_HTTP_PROVIDER_PROXY_GROUP
    } else {
        null
    }
    if (defaultProxy == null) return
    for (section in listOf("rule-providers", "proxy-providers")) {
        val providers = config[section] as? Map<*, *> ?: continue
        val updated = linkedMapOf<Any?, Any?>()
        providers.forEach { (name, value) ->
            updated[name] = if (value is Map<*, *>) {
                normalizeHttpProviderProxy(value, defaultProxy)
            } else {
                value
            }
        }
        config[section] = updated
    }
}

internal fun filterRuntimeRuleProviders(config: MutableMap<String, Any?>) {
    val providers = config["rule-providers"] as? Map<*, *> ?: return
    val required = referencedRuntimeRuleProviders(config)
    val filtered = linkedMapOf<Any?, Any?>()
    providers.forEach { (name, value) ->
        val key = name?.toString()
        if (value !is Map<*, *>) {
            filtered[name] = value
        } else if (key != null && key in required) {
            filtered[name] = value - DISABLED_RULE_PROVIDER_KEY
        }
    }
    if (filtered.isEmpty()) {
        config.remove("rule-providers")
    } else {
        config["rule-providers"] = filtered
    }
}
