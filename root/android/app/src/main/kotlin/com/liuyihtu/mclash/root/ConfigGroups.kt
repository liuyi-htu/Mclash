package com.liuyihtu.mclash.root

internal const val DEFAULT_GROUPS_VERSION_KEY = "mclash-default-groups-version"
private const val DISABLED_GROUP_KEY = "mclash-disabled"
private val optionalDefaultGroups = setOf("🧠 AI 服务", "AI 服务", "🎬 YouTube", "✈️ Telegram", "YouTube", "Telegram")

internal fun isRuntimeGroupEnabled(group: Map<*, *>): Boolean =
    group[DISABLED_GROUP_KEY] != true || group["name"] == "🚀 国内" || group["name"] == "🌍 国外"

internal fun isDisabledDefaultGroup(group: Map<*, *>): Boolean =
    group["name"] in optionalDefaultGroups && group[DISABLED_GROUP_KEY] == true

internal fun filterRuntimeGroups(config: MutableMap<String, Any?>) {
    config.remove(DEFAULT_GROUPS_VERSION_KEY)
    val groups = config["proxy-groups"] as? List<*> ?: return
    if (groups.none { it is Map<*, *> && it.containsKey(DISABLED_GROUP_KEY) }) return
    config["proxy-groups"] = groups.filter { it !is Map<*, *> || isRuntimeGroupEnabled(it) }
        .map { group -> if (group is Map<*, *>) group - DISABLED_GROUP_KEY else group }
}

internal fun usesOptionalDefaultMembers(group: Map<*, *>): Boolean =
    group["name"] in optionalDefaultGroups && group["include-all-proxies"] == true &&
        (group["proxies"] as? List<*>).orEmpty().all { it == "🌍 国外" }
