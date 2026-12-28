package com.liuyihtu.mclash

internal const val GROUP_CHAIN_UPSTREAM_KEY = "mclash-chain-upstream"

private val nonChainableTypes = setOf("direct", "dns", "pass", "pass-rule", "reject", "compatible")
private fun names(value: Any?): List<String> = (value as? List<*>).orEmpty().filterIsInstance<String>()
private fun entries(value: Any?): List<Map<*, *>> = (value as? List<*>).orEmpty().filterIsInstance<Map<*, *>>()
private fun fields(value: Map<*, *>): MutableMap<String, Any?> =
    value.entries.associateTo(linkedMapOf()) { (key, item) -> key as String to item }
private fun named(value: Any?): Map<String, MutableMap<String, Any?>> =
    entries(value).mapNotNull { item -> (item["name"] as? String)?.let { it to fields(item) } }.toMap()

internal fun applyGroupProxyChains(config: MutableMap<String, Any?>) {
    val groups = named(config["proxy-groups"])
    if (groups.values.none { GROUP_CHAIN_UPSTREAM_KEY in it }) return
    GroupChainConfig(config, groups).apply()
}

private class GroupChainConfig(
    private val runtime: MutableMap<String, Any?>,
    val groups: Map<String, MutableMap<String, Any?>>,
) {
    val nodes = named(runtime["proxies"])
    val providers = fields((runtime["proxy-providers"] as? Map<*, *>).orEmpty())
    private val usedNames = (nodes.keys + groups.keys + providers.keys).toMutableSet()
    private val prefix = generateSequence("🔗 ") { "🔗 $it" }
        .first { prefix -> usedNames.none { it.startsWith(prefix) } }
    val addedNodes = linkedMapOf<String, Map<String, Any?>>()
    val addedGroups = linkedMapOf<String, Map<String, Any?>>()
    val addedProviders = linkedMapOf<String, Map<String, Any?>>()

    fun allocate(label: String): String {
        val base = "$prefix$label"
        var candidate = base
        var index = 2
        while (!usedNames.add(candidate)) candidate = "$base (${index++})"
        return candidate
    }

    fun includesNodes(group: Map<String, Any?>) =
        group["include-all"] == true || group["include-all-proxies"] == true

    private fun includesProviders(group: Map<String, Any?>) =
        group["include-all"] == true || group["include-all-providers"] == true

    fun providerNames(group: Map<String, Any?>) =
        if (includesProviders(group)) providers.keys.sorted() else names(group["use"])

    fun apply() {
        val active = linkedMapOf<String, Map<String, Any?>>()
        for ((name, group) in groups) {
            val upstream = group[GROUP_CHAIN_UPSTREAM_KEY] ?: continue
            require(upstream is String && upstream != name && upstream != "GLOBAL" &&
                (upstream in groups || upstream in nodes)) { "代理组「$name」的前置代理无效，请重新选择" }
            val chain = GroupChain(this, name, upstream)
            active[name] = chain.group(group)
            require(chain.hasChainedMembers) { "代理组「$name」没有可使用链式代理的节点" }
        }

        val effectiveGroups = groups.mapValuesTo(linkedMapOf()) { (name, group) ->
            active[name] ?: isolate(group)
        }
        effectiveGroups.putAll(addedGroups)
        if ("GLOBAL" !in groups && (addedNodes.isNotEmpty() || addedGroups.isNotEmpty())) {
            effectiveGroups["GLOBAL"] = linkedMapOf(
                "name" to "GLOBAL",
                "type" to "select",
                "proxies" to (listOf("DIRECT", "REJECT") +
                    nodes.filterValues { it["type"] !in setOf("pass", "pass-rule") }.keys +
                    groups.keys),
            )
        }
        val effectiveNodes = nodes + addedNodes
        val effectiveProviders = providers + addedProviders
        checkCycles(active.keys, effectiveGroups, effectiveNodes, effectiveProviders)
        if (addedNodes.isNotEmpty()) runtime["proxies"] = effectiveNodes.values.toList()
        if (addedProviders.isNotEmpty()) runtime["proxy-providers"] = effectiveProviders
        runtime["proxy-groups"] = effectiveGroups.values.toList()
    }

    private fun isolate(original: Map<String, Any?>): Map<String, Any?> {
        val group = original.toMutableMap()
        group.remove(GROUP_CHAIN_UPSTREAM_KEY)
        if (addedProviders.isNotEmpty() && includesProviders(group)) {
            group["use"] = providerNames(group)
            if (group.remove("include-all") == true) group["include-all-proxies"] = true
            group.remove("include-all-providers")
        }
        if (addedNodes.isNotEmpty() && includesNodes(group)) {
            group["exclude-filter"] = listOfNotNull(
                (group["exclude-filter"] as? String)?.takeIf { it.isNotEmpty() }, "^$prefix",
            ).joinToString("`")
        }
        return group
    }

    private fun checkCycles(
        roots: Set<String>,
        groups: Map<String, Map<String, Any?>>,
        nodes: Map<String, Map<String, Any?>>,
        providers: Map<String, Any?>,
    ) {
        val graph = mutableMapOf<String, List<String>>()
        for ((name, node) in nodes) {
            (node["dialer-proxy"] as? String)?.let { graph[name] = listOf(it) }
        }
        for ((name, raw) in providers) {
            val provider = raw as? Map<*, *> ?: continue
            graph["\u0000$name"] = listOfNotNull(
                (provider["override"] as? Map<*, *>)?.get("dialer-proxy") as? String,
                provider["dialer-proxy"] as? String,
            ) + entries(provider["payload"]).mapNotNull { it["dialer-proxy"] as? String }
        }
        for ((name, group) in groups) {
            graph[name] = names(group["proxies"]) + listOfNotNull(group["empty-fallback"] as? String) +
                (if (includesNodes(group)) this.nodes.keys else emptySet()) +
                providerNames(group).map { "\u0000$it" }
        }
        val visited = mutableSetOf<String>()
        val visiting = mutableSetOf<String>()
        fun visit(name: String) {
            require(name !in visiting) { "前置代理与代理组形成循环，请重新选择" }
            if (!visited.add(name)) return
            visiting += name
            graph[name].orEmpty().forEach(::visit)
            visiting -= name
        }
        roots.forEach(::visit)
    }
}

private class GroupChain(
    private val config: GroupChainConfig,
    private val owner: String,
    private val upstream: String,
) {
    private val nodeAliases = mutableMapOf<String, String>()
    private val groupAliases = mutableMapOf<String, String>()
    private val providerAliases = mutableMapOf<String, String>()
    private var allNodesProvider: String? = null
    private val dynamicNodeNames = config.nodes.keys.filter { it != upstream }.sorted()

    val hasChainedMembers: Boolean
        get() = nodeAliases.isNotEmpty() || providerAliases.isNotEmpty() ||
            (allNodesProvider != null && dynamicNodeNames.any { config.nodes[it]?.get("type") !in nonChainableTypes })

    fun group(original: Map<String, Any?>): Map<String, Any?> {
        val result = (original - setOf(
            GROUP_CHAIN_UPSTREAM_KEY, "include-all", "include-all-proxies", "include-all-providers",
        )).toMutableMap()
        val providers = buildList {
            if (config.includesNodes(original) && dynamicNodeNames.isNotEmpty()) {
                add(allNodesProvider ?: makeAllNodesProvider().also { allNodesProvider = it })
            }
            config.providerNames(original).forEach { add(provider(it)) }
        }
        result["proxies"] = names(original["proxies"]).filter { it != upstream }.map(::member)
        if (providers.isEmpty()) result.remove("use") else result["use"] = providers
        val defaultSelected = original["default-selected"] as? String
        if (defaultSelected in nodeAliases || defaultSelected in groupAliases) {
            result["default-selected"] = member(defaultSelected!!)
        }
        val fallback = original["empty-fallback"] as? String
        result["empty-fallback"] = if (!fallback.isNullOrEmpty() && fallback != upstream) member(fallback) else "REJECT"
        return result
    }

    private fun member(name: String): String {
        config.nodes[name]?.let { node ->
            if (node["type"] in nonChainableTypes) return name
            return nodeAliases.getOrPut(name) {
                config.allocate("$name · $owner").also { alias ->
                    config.addedNodes[alias] = node + mapOf("name" to alias, "dialer-proxy" to upstream)
                }
            }
        }
        config.groups[name]?.let { child ->
            require(name != owner) { "前置代理与代理组形成循环，请重新选择" }
            groupAliases[name]?.let { return it }
            val alias = config.allocate("$name · $owner")
            groupAliases[name] = alias
            config.addedGroups[alias] = group(child) + mapOf("name" to alias, "hidden" to true)
            return alias
        }
        return name
    }

    private fun provider(name: String): String = providerAliases.getOrPut(name) {
        val original = config.providers[name] as? Map<*, *> ?: error("找不到代理集合「$name」")
        val alias = config.allocate("$name · $owner")
        val override = fields((original["override"] as? Map<*, *>).orEmpty())
        override["dialer-proxy"] = upstream
        (override["override-expr"] as? List<*>)?.let { expressions ->
            val quoted = upstream.replace("\\", "\\\\").replace("\"", "\\\"").replace("\n", "\\n")
            override["override-expr"] = expressions + ".\"dialer-proxy\" = \"$quoted\""
        }
        val clone = fields(original)
        clone.remove("dialer-proxy")
        clone["override"] = override
        if (original["type"] == "http") {
            var hash = 0x811c9dc5u
            "$alias\u0000${original["url"]}".forEach { hash = (hash xor it.code.toUInt()) * 0x01000193u }
            clone["path"] = "proxies/mclash-chain-${hash.toString(16)}.yaml"
        }
        config.addedProviders[alias] = clone
        alias
    }

    private fun makeAllNodesProvider(): String {
        val alias = config.allocate("$owner · 节点")
        config.addedProviders[alias] = mapOf(
            "type" to "inline",
            "payload" to dynamicNodeNames.map { name ->
                val node = config.nodes.getValue(name)
                if (node["type"] in nonChainableTypes) node else node + ("dialer-proxy" to upstream)
            },
        )
        return alias
    }
}
