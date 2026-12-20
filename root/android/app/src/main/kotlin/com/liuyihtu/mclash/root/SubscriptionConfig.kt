package com.liuyihtu.mclash.root

import org.yaml.snakeyaml.DumperOptions
import org.yaml.snakeyaml.LoaderOptions
import org.yaml.snakeyaml.Yaml
import org.yaml.snakeyaml.constructor.SafeConstructor

internal object SubscriptionConfig {
    private const val ipPrefix = "# Mclash 代理组 IP 筛选: "

    // Runtime comments describe effective settings; editor-only chain roles stay in the profile.
    fun runtimeMetadata(source: String): String {
        val generic = "# Mclash 代理组正则: "
        val regions = linkedMapOf("🚀 国内" to "# Mclash 国内正则: ", "🌍 国外" to "# Mclash 国外正则: ")
        val lines = source.removePrefix("\uFEFF").replace("# Mclash 前置链路 ", "# Mclash 链式节点 ").lineSequence().toList()
        val loader = Yaml(SafeConstructor(LoaderOptions().apply { codePointLimit = 8 * 1024 * 1024 }))
        val saved = lines.firstOrNull { it.startsWith(generic) }
        val legacy = regions.filterValues { prefix -> lines.any { it.startsWith(prefix) } }
        val hasFilters = saved != null || legacy.isNotEmpty()
        val filters = linkedMapOf<String, String>()
        if (saved != null) filters.putAll(loader.load<Map<String, String>>(saved.removePrefix(generic)))
        for ((name, prefix) in legacy) {
            if (saved == null || filters.containsKey(name)) {
                filters[name] = loader.load<String>(lines.first { it.startsWith(prefix) }.removePrefix(prefix))
            }
        }
        val setsPrefix = "# Mclash 链路设置: "
        val setsLine = lines.firstOrNull { it.startsWith(setsPrefix) }
        val sets = setsLine?.let { loader.load<Map<String, Map<String, List<String>>>>(it.removePrefix(setsPrefix)) }.orEmpty()
        val globalPrefix = "# Mclash 全局链路: "
        val global = lines.firstOrNull { it.startsWith(globalPrefix) }
            ?.let { loader.load<Map<String, List<String>>>(it.removePrefix(globalPrefix)) }.orEmpty()
        val frontPrefix = "# Mclash 链式节点 "
        val backPrefix = "# Mclash 后置链路 "
        val numberedPrefix = "# Mclash 节点链路 "
        val aggregatePrefix = "# Mclash 节点链路: "
        fun chainPrefix(line: String) = listOf(frontPrefix, backPrefix, numberedPrefix).firstOrNull { line.startsWith(it) }
        val chains = lines.mapNotNull { line ->
            val prefix = chainPrefix(line) ?: return@mapNotNull null
            if (prefix != numberedPrefix) line else {
                val id = line.removePrefix(prefix).substringBefore(":")
                (if (sets[id]?.containsKey("back") == true) backPrefix else frontPrefix) + line.removePrefix(prefix)
            }
        }.toMutableList()
        if (chains.isEmpty()) {
            val aggregate = lines.firstOrNull { it.startsWith(aggregatePrefix) }
                ?.let { loader.load<Map<String, String>>(it.removePrefix(aggregatePrefix)) }
            if (aggregate != null) {
                fun comment(prefix: String, id: Int, edges: Map<String, String>) = prefix + "$id: {" +
                    edges.entries.joinToString(",") { quote(it.key) + ":" + quote(it.value) } + "}"
                val back = global["back"].orEmpty().toSet()
                val front = global["front"].orEmpty()
                if (back.isEmpty()) chains += comment(frontPrefix, 1, aggregate)
                else if (front.isEmpty()) chains += comment(backPrefix, 1, aggregate)
                else {
                    chains += comment(frontPrefix, 1, aggregate.filterKeys { it !in back })
                    chains += comment(backPrefix, 2, aggregate.filterKeys { it in back })
                }
            }
        }
        val body = lines.filterNot { line ->
            line.startsWith(setsPrefix) || line.startsWith(aggregatePrefix) || chainPrefix(line) != null ||
                line.startsWith(globalPrefix) || line.startsWith(generic) ||
                regions.values.any { line.startsWith(it) } || line.startsWith("# Mclash 代理组「")
        }.joinToString("\n")
        val header = if (hasFilters) generic + "{" + filters.entries.joinToString(",") { quote(it.key) + ":" + quote(it.value) } + "}\n" else ""
        val normalized = header + chains.joinToString("") { "$it\n" } + body
        val config = loader.load<Map<String, Any?>>(source.removePrefix("\uFEFF"))
        val sections = (config.keys.filter { it in listOf("proxies", "proxy-groups", "rules") } +
            listOf("proxies", "proxy-groups", "rules")).distinct()
        fun action(line: String): Pair<String, Int>? = when {
            line.startsWith("# Mclash 手动节点: ") -> "proxies" to 0
            line.startsWith("# Mclash HTTP/WS Host: ") -> "proxies" to 1
            line.startsWith(frontPrefix) -> "proxies" to 2
            line.startsWith(backPrefix) -> "proxies" to 3
            line.startsWith("# Mclash 链路代理组: ") -> "proxy-groups" to 0
            line.startsWith(ipPrefix) -> "proxy-groups" to 1
            line.startsWith(generic) -> "proxy-groups" to 2
            else -> null
        }
        val metadata = normalized.lineSequence().filter { it.startsWith("# Mclash ") }.toList()
            .sortedWith(compareBy<String> { line ->
                action(line)?.let { (section, index) -> sections.indexOf(section) * 10 + index } ?: 1000
            }.thenBy { line -> chainPrefix(line)?.let { line.removePrefix(it).substringBefore(":").toIntOrNull() } ?: 0 })
        val yaml = normalized.lineSequence().filterNot { it.startsWith("# Mclash ") }.joinToString("\n")
        return metadata.joinToString("") { "$it\n" } + yaml
    }

    fun links(value: String): List<String> {
        val urls = value.lineSequence().map { it.trim() }.filter { it.isNotEmpty() }.distinct().toList()
        require(urls.isNotEmpty()) { "请输入订阅链接" }
        urls.forEachIndexed { index, link ->
            val uri = runCatching { java.net.URI(link) }.getOrNull()
            require(uri != null && !uri.host.isNullOrEmpty() && uri.scheme in listOf("http", "https")) {
                "第 ${index + 1} 个订阅链接无效，请输入 HTTP 或 HTTPS 链接"
            }
        }
        return urls
    }

    private const val superscriptDigits = "⁰¹²³⁴⁵⁶⁷⁸⁹"

    private fun airportNodeName(name: String, index: Int, count: Int): String =
        if (count == 1) name else (index + 1).toString()
            .map { superscriptDigits[it.digitToInt()] }.joinToString("") + "^" + name

    private fun previousAirportNode(name: String, count: Int): Pair<Int, String>? {
        if (count == 1) return 0 to name
        val caret = name.indexOf('^')
        if (caret > 0) {
            val digits = name.substring(0, caret).map { superscriptDigits.indexOf(it) }
            if (digits.all { it >= 0 }) {
                val number = digits.joinToString("").toIntOrNull()
                if (number != null && number in 1..count) return number - 1 to name.substring(caret + 1)
            }
        }
        val dash = name.indexOf('-')
        val oldNumber = if (dash > 0) name.substring(0, dash).toIntOrNull() else null
        return if (oldNumber != null && oldNumber in 1..count) oldNumber - 1 to name.substring(dash + 1) else null
    }

    private fun subscriptionRenames(
        previous: List<*>, downloaded: List<*>, manual: Set<String>,
        previousLinks: List<String>, links: List<String>,
    ): Map<String, String> {
        if (previousLinks.isEmpty() || links.isEmpty()) return emptyMap()
        val downloadedNames = downloaded.filterIsInstance<Map<*, *>>().map { it["name"] }.toSet()
        val newIndexes = links.withIndex().associate { it.value to it.index }
        return previous.filterIsInstance<Map<*, *>>().mapNotNull { node ->
            val name = node["name"] as? String ?: return@mapNotNull null
            if (name in manual) return@mapNotNull null
            val (oldIndex, rawName) = previousAirportNode(name, previousLinks.size) ?: return@mapNotNull null
            val newIndex = newIndexes[previousLinks[oldIndex]] ?: return@mapNotNull null
            val renamed = airportNodeName(rawName, newIndex, links.size)
            if (renamed != name && renamed in downloadedNames && renamed !in manual) name to renamed else null
        }.toMap()
    }

    private fun renameRuleTarget(rule: String, renames: Map<String, String>): String {
        val parts = rule.split(',').toMutableList()
        if (parts.size < 2 || parts.first().trim() == "SUB-RULE") return rule
        var target = parts.lastIndex
        while (target > 0 && parts[target].trim() in listOf("no-resolve", "src")) target--
        val replacement = if (target > 0) renames[parts[target].trim()] else null
        if (replacement == null) return rule
        parts[target] = replacement
        return parts.joinToString(",")
    }

    // Extract only nodes before local overrides; prefix names only for multiple sources.
    fun mergeSources(sources: List<String>): String {
        require(sources.isNotEmpty()) { "请输入订阅链接" }
        val loader = Yaml(SafeConstructor(LoaderOptions().apply {
            codePointLimit = 8 * 1024 * 1024
            isAllowDuplicateKeys = false
        }))
        val batches = sources.mapIndexed { index, content ->
            val source = loader.load<Any>(content.removePrefix("\uFEFF")) as? Map<*, *>
                ?: error("第 ${index + 1} 个订阅内容必须是 mihomo YAML 配置")
            val nodes = source["proxies"] as? List<*>
            require(!nodes.isNullOrEmpty()) { "第 ${index + 1} 个订阅没有可内置的 proxies 节点" }
            val batch = nodes.map { node ->
                require(node is Map<*, *>) { "第 ${index + 1} 个订阅节点格式无效" }
                require(node["name"] is String && (node["name"] as String).isNotBlank() && node["type"] is String) {
                    "第 ${index + 1} 个订阅节点缺少名称或类型"
                }
                node.entries.associate { it.key as String to it.value }.toMutableMap()
            }
            require(batch.map { it["name"] }.distinct().size == batch.size) {
                "第 ${index + 1} 个订阅节点名称重复"
            }
            val nodeNames = batch.map { it["name"] }.toSet()
            val groupNames = (source["proxy-groups"] as? List<*>).orEmpty()
                .filterIsInstance<Map<*, *>>().map { it["name"] }.toSet()
            for (node in batch) {
                val upstream = node["dialer-proxy"]
                if (upstream in groupNames && upstream !in nodeNames) node.remove("dialer-proxy")
            }
            batch
        }
        val merged = batches.flatMapIndexed { index, batch ->
            val renamed = batch.associate { (it["name"] as String) to airportNodeName(it["name"] as String, index, sources.size) }
            for (node in batch) {
                node["name"] = renamed[node["name"]]
                val upstream = node["dialer-proxy"] as? String
                if (upstream in renamed) node["dialer-proxy"] = renamed[upstream]
            }
            batch
        }
        return Yaml(DumperOptions().apply {
            defaultFlowStyle = DumperOptions.FlowStyle.BLOCK
        }).dump(mapOf("proxies" to merged))
    }

    fun build(
        template: String, subscription: String, previousConfig: String? = null,
        previousLinks: List<String> = emptyList(), links: List<String> = emptyList(),
        retainExistingNodes: Boolean = false,
    ): String {
        val loader = Yaml(SafeConstructor(LoaderOptions().apply {
            codePointLimit = 8 * 1024 * 1024
            isAllowDuplicateKeys = false
        }))
        val source = loader.load<Any>(mergeSources(listOf(subscription))) as? Map<*, *>
            ?: error("订阅内容必须是 mihomo YAML 配置")
        val downloaded = source["proxies"] as? List<*>
        require(!downloaded.isNullOrEmpty()) { "订阅没有可内置的 proxies 节点，请使用包含节点的 Mihomo 订阅" }
        val manualPrefix = "# Mclash 手动节点: "
        val manualComment = previousConfig?.lineSequence()?.firstOrNull { it.startsWith(manualPrefix) }
        val previous = previousConfig?.let { loader.load<Any>(it) } as? Map<*, *>
        val previousNodes = (previous?.get("proxies") as? List<*>).orEmpty()
        val manualNames = if (retainExistingNodes) {
            previousNodes.filterIsInstance<Map<*, *>>().mapNotNull { it["name"] as? String }
        } else manualComment?.let { loader.load<List<String>>(it.removePrefix(manualPrefix)) }.orEmpty()
        val renames = subscriptionRenames(previousNodes, downloaded, manualNames.toSet(), previousLinks, links)
        fun rename(value: Any?): Any? = if (value is String) renames[value] ?: value else value
        fun renameMembers(roles: Map<String, List<String>>) =
            roles.mapValues { (_, members) -> members.map { renames[it] ?: it } }
        val manual = previousNodes.filterIsInstance<Map<*, *>>()
            .filter { it["name"] in manualNames }
            .map { node ->
                val upstream = rename(node["dialer-proxy"])
                if (upstream != node["dialer-proxy"]) node.toMutableMap().apply {
                    this["dialer-proxy"] = upstream
                } else node
            }
        val retainedNames = manual.map { it["name"] }.toSet()
        val nodes = manual + downloaded.filter { (it as? Map<*, *>)?.get("name") !in retainedNames }
        val names = nodes.map { node ->
            require(node is Map<*, *>) { "订阅节点格式无效" }
            val name = node["name"] as? String
            require(!name.isNullOrBlank() && node["type"] is String) { "订阅节点缺少名称或类型" }
            name
        }
        require(names.distinct().size == names.size) { "订阅节点名称重复" }
        val missing = previousNodes.filterIsInstance<Map<*, *>>().map { rename(it["name"]) }.toSet() - names.toSet()
        fun renameRules(rules: List<*>) = rules.map { if (it is String) renameRuleTarget(it, renames) else it }
        val subRules = (previous?.get("sub-rules") as? Map<*, *>)?.mapValues { (_, rules) ->
            if (rules is List<*>) renameRules(rules) else rules
        }
        val rules = (previous?.get("rules") as? List<*>)?.map { entry ->
            val disabled = disabledRuleText(entry)
            when {
                entry is String -> renameRuleTarget(entry, renames)
                disabled != null -> mapOf(DISABLED_RULE_KEY to renameRuleTarget(disabled, renames))
                else -> entry
            }
        }
        val savedRules = rules.orEmpty() + subRules?.values.orEmpty().flatMap { (it as? List<*>).orEmpty() }
        for (rule in savedRules.mapNotNull { it as? String ?: disabledRuleText(it)?.takeIf(::isMatchRule) }) {
            val parts = rule.split(',').map { it.trim() }
            if (parts.first() == "SUB-RULE") continue
            val target = parts.dropLastWhile { it in listOf("no-resolve", "src") }.lastOrNull()
            require(target !in missing) { "节点 $target 已从订阅移除，但仍被规则引用，请先修改规则；原配置已保留" }
        }
        val config = if (retainExistingNodes) linkedMapOf<String, Any?>()
            else loader.load<Map<String, Any?>>(template).toMutableMap()
        previous?.forEach { (key, value) -> config[key as String] = value }
        if (previous != null && !previous.containsKey(DEFAULT_GROUPS_VERSION_KEY)) {
            config.remove(DEFAULT_GROUPS_VERSION_KEY)
        }
        if (rules != null) config["rules"] = rules
        if (subRules != null) config["sub-rules"] = subRules
        val globalPrefix = "# Mclash 全局链路: "
        val globalComment = previousConfig?.lineSequence()?.firstOrNull { it.startsWith(globalPrefix) }
        val globalRoles = globalComment?.let { renameMembers(loader.load<Map<String, List<String>>>(it.removePrefix(globalPrefix))) }.orEmpty()
        val setsPrefix = "# Mclash 链路设置: "
        val setsComment = previousConfig?.lineSequence()?.firstOrNull { it.startsWith(setsPrefix) }
        val roleSets = setsComment?.let { loader.load<Map<String, Map<String, List<String>>>>(it.removePrefix(setsPrefix)) }
            ?.mapValues { (_, roles) -> renameMembers(roles).mapValues { (_, members) -> members.filter { it in names } } }
        val numberedChains = linkedMapOf<String, Map<String, String>>()
        val chainGroupPrefix = "# Mclash 链路代理组: "
        val chainGroupComment = previousConfig?.lineSequence()?.firstOrNull { it.startsWith(chainGroupPrefix) }
        val oldChainGroups = chainGroupComment?.let { renameMembers(loader.load<Map<String, List<String>>>(it.removePrefix(chainGroupPrefix))) }.orEmpty()
        val chainGroups = oldChainGroups.toMutableMap()
        val chainPrefix = "# Mclash 节点链路: "
        val chainComment = previousConfig?.lineSequence()?.firstOrNull { it.startsWith(chainPrefix) }
        val chainOverrides = chainComment?.let { loader.load<Map<String, String>>(it.removePrefix(chainPrefix)).entries.associate { (node, upstream) ->
            (renames[node] ?: node) to (renames[upstream] ?: upstream)
        } }.orEmpty().toMutableMap()
        val baseGroups = (config["proxy-groups"] as? List<*>).orEmpty().map { it as Map<*, *> }
            .filter { it["name"] !in oldChainGroups }
            .filterNot { previous == null && it["name"] in names && isDisabledDefaultGroup(it) }
            .map { group ->
                group.toMutableMap().apply {
                    val members = group["proxies"]
                    if (members is List<*>) this["proxies"] = members.map(::rename)
                    val upstream = rename(group["dialer-proxy"])
                    if (upstream != group["dialer-proxy"]) this["dialer-proxy"] = upstream
                }
            }
        if (globalRoles.isNotEmpty() || roleSets != null) {
            chainGroups.clear()
            chainOverrides.clear()
            val allRoleNodes = roleSets?.values?.flatMap { it["front"].orEmpty() + it["back"].orEmpty() }.orEmpty().toSet()
            if (roleSets != null) {
                val fronts = roleSets.values.flatMap { it["front"].orEmpty() }.toSet()
                val backs = roleSets.values.flatMap { it["back"].orEmpty() }.toSet()
                require(fronts.intersect(backs).isEmpty()) { "前置和后置不能选择同一个节点" }
            }
            for ((setId, roles) in (roleSets ?: mapOf("" to globalRoles))) {
                val ownChains = linkedMapOf<String, String>()
                fun assign(target: String, upstream: String) {
                    require(chainOverrides[target] == null || chainOverrides[target] == upstream) { "节点 $target 被多条链路连接到不同入口，请调整选择；原配置已保留" }
                    chainOverrides[target] = upstream
                    ownChains[target] = upstream
                }
                val front = roles["front"].orEmpty().filter { it in names }
                val back = roles["back"].orEmpty().filter { it in names }
                require(front.none { it in back }) { "前置和后置不能选择同一个节点" }
                val normal = names.filter { it !in front && it !in back }
                require(normal.isNotEmpty()) { "请保留至少一个节点作为作用对象" }
                val usedNames = names.toMutableSet().apply { addAll(baseGroups.map { (it as Map<*, *>)["name"] as String }) }
                fun connect(targets: List<String>, upstreams: List<String>, base: String) {
                    if (upstreams.isEmpty() || targets.isEmpty()) return
                    var upstream = upstreams.first()
                    if (upstreams.size > 1) {
                        val label = if (setId.isEmpty()) base else "$base (链路 $setId)"
                        upstream = label
                        var index = 2
                        while (upstream in usedNames) upstream = "$label (${index++})"
                        usedNames.add(upstream)
                        chainGroups[upstream] = upstreams
                    }
                    for (target in targets) assign(target, upstream)
                }
                for (index in 1 until front.size) assign(front[index], front[index - 1])
                if (front.isNotEmpty()) connect((roles["frontTargets"] ?: normal).filter { it in normal && it !in allRoleNodes }, listOf(front.last()), "🔗 链式节点")
                connect(back, (roles["backTargets"] ?: normal).filter { it in normal && it !in allRoleNodes }, "🔗 后置入口")
                if (setId.isNotEmpty()) numberedChains[setId] = ownChains
            }
        }
        val iconKeys = listOf("icon", "mclash-inactive-icon", "mclash-icon-position")
        val savedChainIcons = (config["proxy-groups"] as? List<*>).orEmpty()
            .filterIsInstance<Map<*, *>>()
            .mapNotNull { group ->
                val name = group["name"] as? String
                if (name != null && name in chainGroups) {
                    name to iconKeys.mapNotNull { key -> (group[key] as? String)?.let { key to it } }.toMap()
                } else null
            }.toMap()
        val groups = baseGroups + chainGroups.map { (name, members) ->
            buildMap {
                put("name", name)
                put("type", "select")
                put("proxies", members.filter { it in names }.ifEmpty { listOf("DIRECT") })
                savedChainIcons[name]?.let { putAll(it) }
            }
        }
        val reserved = setOf("DIRECT", "REJECT", "REJECT-DROP", "PASS", "COMPATIBLE", "GLOBAL") +
            groups.map { (it as Map<*, *>)["name"] }
        require(names.none { it in reserved }) { "订阅节点名称与默认策略冲突" }
        val hasLocalProviders = previous?.get("proxy-providers") is Map<*, *>
        if (!hasLocalProviders) config.remove("proxy-providers")
        val chainedNodes = nodes.map { item ->
            @Suppress("UNCHECKED_CAST")
            val node = item as Map<String, Any?>
            val upstream = chainOverrides[node["name"]]
            if ((node["name"] !in retainedNames || roleSets != null) && upstream != null && (upstream in names || groups.any { (it as Map<*, *>)["name"] == upstream })) node.toMutableMap().apply { this["dialer-proxy"] = upstream }
            else node
        }
        val hostPrefix = "# Mclash HTTP/WS Host: "
        val hostComment = (previousConfig ?: template).lineSequence()
            .firstOrNull { it.startsWith(hostPrefix) }
        val host = hostComment?.let { loader.load<String>(it.removePrefix(hostPrefix)) }
        config["proxies"] = if (host.isNullOrEmpty()) chainedNodes else {
            require(host.none { it.isWhitespace() || it in "/\\?#" }) { "Host 格式无效" }
            chainedNodes.map { item ->
                @Suppress("UNCHECKED_CAST")
                val node = item as Map<String, Any?>
                val network = node["network"]
                if (node["type"] != "vmess" || (network != "http" && network != "ws")) node
                else {
                    val key = if (network == "http") "http-opts" else "ws-opts"
                    @Suppress("UNCHECKED_CAST")
                    val options = (node[key] as? Map<String, Any?>).orEmpty().toMutableMap()
                    @Suppress("UNCHECKED_CAST")
                    val headers = (options["headers"] as? Map<String, Any?>).orEmpty().toMutableMap()
                    headers.keys.filter { it.equals("host", ignoreCase = true) }.forEach { headers.remove(it) }
                    headers["Host"] = if (network == "http") listOf(host) else host
                    options["headers"] = headers
                    node.toMutableMap().apply { this[key] = options }
                }
            }
        }
        val regionNames = listOf("🚀 国内", "🌍 国外")
        val prefixes = listOf("# Mclash 国内正则: ", "# Mclash 国外正则: ")
        val filterPrefix = "# Mclash 代理组正则: "
        val filterSource = previousConfig ?: template
        val ipComment = filterSource.lineSequence().firstOrNull { it.startsWith(ipPrefix) }
        val ipFilters = ipComment?.let { loader.load<Map<String, String>>(it.removePrefix(ipPrefix)) }
            .orEmpty().filterValues(GroupIpFilter::isActive)
        val directPrefix = "# Mclash 代理组 DIRECT: "
        val directComment = filterSource.lineSequence().firstOrNull { it.startsWith(directPrefix) }
        val directOptions = directComment?.let { loader.load<Map<String, Boolean>>(it.removePrefix(directPrefix)) }.orEmpty()
        val rejectPrefix = "# Mclash 代理组 REJECT: "
        val rejectComment = filterSource.lineSequence().firstOrNull { it.startsWith(rejectPrefix) }
        val rejectOptions = rejectComment?.let { loader.load<Map<String, Boolean>>(it.removePrefix(rejectPrefix)) }.orEmpty()

        val genericComment = filterSource.lineSequence().firstOrNull { it.startsWith(filterPrefix) }
        val filters = mutableMapOf<String, String>()
        if (genericComment != null) {
            filters.putAll(loader.load<Map<String, String>>(genericComment.removePrefix(filterPrefix)))
        } else {
            for (item in groups.filterIsInstance<Map<*, *>>()) {
                val name = item["name"] as String
                val region = regionNames.indexOf(name)
                val comment = if (region < 0) null else filterSource.lineSequence().firstOrNull { it.startsWith(prefixes[region]) }
                if (comment != null) filters[name] = loader.load<String>(comment.removePrefix(prefixes[region]))
                else if (item["filter"] is String || region >= 0) filters[name] = item["filter"] as? String ?: ""
            }
        }
        for (index in regionNames.indices) {
            val comment = filterSource.lineSequence().firstOrNull { it.startsWith(prefixes[index]) }
            if (filters.containsKey(regionNames[index]) && comment != null) filters[regionNames[index]] = loader.load<String>(comment.removePrefix(prefixes[index]))
        }
        for (group in groups.filterIsInstance<Map<*, *>>().filter(::usesOptionalDefaultMembers)) {
            filters.putIfAbsent(group["name"] as String, "")
        }
        filters.keys.retainAll(groups.map { (it as Map<*, *>)["name"] })
        val validMembers = names.toSet() + reserved
        config["proxy-groups"] = groups.map { item ->
            @Suppress("UNCHECKED_CAST")
            val group = (item as Map<String, Any?>).toMutableMap()
            val name = group["name"] as String
            val usesProviders = hasLocalProviders && (
                (group["use"] as? List<*>)?.isNotEmpty() == true ||
                    group["include-all"] == true || group["include-all-providers"] == true
                )
            if (usesProviders) {
                if (group["proxies"] is List<*>) {
                    group["proxies"] = (group["proxies"] as List<*>).filter { it in validMembers }
                }
            } else if (filters.containsKey(name)) {
                val expression = filters.getValue(name).trim()
                val pattern = Regex(expression)
                val members = (group["proxies"] as? List<*>).orEmpty()
                val builtins = listOfNotNull(
                    "DIRECT".takeIf { directOptions[name] ?: members.contains("DIRECT") },
                    "REJECT".takeIf { rejectOptions[name] ?: members.contains("REJECT") },
                )
                val ipFilter = ipFilters[name]
                val regionalMembers = if (expression.isEmpty()) emptyList() else regionNames.filter {
                    it != name && it in reserved && pattern.containsMatchIn(it)
                }
                val selected = builtins + regionalMembers + chainedNodes.mapNotNull { node ->
                    val nodeName = node["name"] as String
                    nodeName.takeIf {
                        pattern.containsMatchIn(it) &&
                            GroupIpFilter.matches(node["server"], ipFilter, node["port"])
                    }
                }
                for (key in listOf("filter", "use", "include-all-proxies", "include-all", "include-all-providers", "empty-fallback")) group.remove(key)
                require(selected.isNotEmpty() || (ipFilter.isNullOrEmpty() && directOptions[name] != false && rejectOptions[name] != false)) { "$name 未匹配到节点，请调整 IP 筛选或正则表达式，或添加内置策略" }
                group["proxies"] = selected.ifEmpty { listOf("DIRECT") }
            } else {
                val selected = (group["proxies"] as? List<*>).orEmpty().filter { it in validMembers }
                group.remove("use")
                group["proxies"] = selected.ifEmpty { listOf("DIRECT") }
            }
            group
        }
        val graph = mutableMapOf<String, List<String>>()
        for (node in chainedNodes) {
            (node["dialer-proxy"] as? String)?.let { graph[node["name"] as String] = listOf(it) }
        }
        for (group in (config["proxy-groups"] as List<*>).filterIsInstance<Map<*, *>>()) {
            graph[group["name"] as String] = (group["proxies"] as? List<*>).orEmpty().filterIsInstance<String>()
        }
        val active = mutableSetOf<String>()
        val complete = mutableSetOf<String>()
        fun visit(name: String) {
            require(name !in active) { "代理链路形成循环，请选择其他节点" }
            if (!complete.add(name)) return
            active.add(name)
            for (child in graph[name].orEmpty()) visit(child)
            active.remove(name)
        }
        for (name in graph.keys) visit(name)
        val setMetadata = if (roleSets == null) "" else setsPrefix + "{" + roleSets.entries.joinToString(",") { (id, roles) ->
            quote(id) + ":{" + roles.entries.joinToString(",") { (role, members) -> quote(role) + ":[" + members.joinToString(",", transform = ::quote) + "]" } + "}"
        } + "}\n" + numberedChains.entries.joinToString("") { (id, chains) ->
            (if (roleSets[id]?.containsKey("back") == true) "# Mclash 后置链路 $id: {" else "# Mclash 链式节点 $id: {") + chains.entries.joinToString(",") { quote(it.key) + ":" + quote(it.value) } + "}\n"
        }
        val header = setMetadata + (globalComment?.let { "$it\n" } ?: "") + filterPrefix + "{" + filters.entries.joinToString(",") { quote(it.key) + ":" + quote(it.value) } + "}" +
            (if (ipFilters.isEmpty()) "" else "\n$ipPrefix{" +
                ipFilters.entries.joinToString(",") { quote(it.key) + ":" + quote(it.value) } + "}") +
            (directComment?.let { "\n$it" } ?: "") +
            (rejectComment?.let { "\n$it" } ?: "") +
            (if (host.isNullOrEmpty()) "" else "\n$hostPrefix${quote(host)}") +
            (if (manualNames.isEmpty()) "" else "\n$manualPrefix[${manualNames.joinToString(",", transform = ::quote)}]") +
            (if (chainOverrides.isEmpty()) "" else "\n$chainPrefix{${chainOverrides.entries.joinToString(",") { quote(it.key) + ":" + quote(it.value) }}}") +
            (if (chainGroups.isEmpty()) "" else "\n$chainGroupPrefix{${chainGroups.entries.joinToString(",") { quote(it.key) + ":[" + it.value.joinToString(",", transform = ::quote) + "]" }}}")
        return Yaml(DumperOptions().apply {
            defaultFlowStyle = DumperOptions.FlowStyle.BLOCK
        }).dump(config).let { "$header\n$it" }
    }

    private fun quote(value: String): String = buildString {
        append('"')
        for (char in value) {
            when (char) {
                '\\' -> append("\\\\")
                '"' -> append("\\\"")
                '\n' -> append("\\n")
                '\r' -> append("\\r")
                '\t' -> append("\\t")
                else -> if (char.code < 32) append("\\u%04x".format(char.code)) else append(char)
            }
        }
        append('"')
    }
}
