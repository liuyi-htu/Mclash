package com.liuyihtu.mclash.root

internal const val DISABLED_RULE_KEY = "mclash-disabled"

internal fun disabledRuleText(entry: Any?): String? =
    (entry as? Map<*, *>)?.takeIf { it.size == 1 }?.get(DISABLED_RULE_KEY) as? String

internal fun isMatchRule(rule: String): Boolean = rule.substringBefore(',').trim().equals("MATCH", ignoreCase = true)

internal fun filterRuntimeRules(config: MutableMap<String, Any?>) {
    val rules = config["rules"] as? List<*> ?: return
    if (rules.none { disabledRuleText(it) != null }) return
    config["rules"] = buildList {
        for (entry in rules) {
            val disabled = disabledRuleText(entry)
            if (disabled == null) add(entry)
            else if (isMatchRule(disabled)) add(disabled)
        }
    }
}
