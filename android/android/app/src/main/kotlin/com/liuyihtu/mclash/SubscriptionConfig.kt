package com.liuyihtu.mclash

import org.yaml.snakeyaml.DumperOptions
import org.yaml.snakeyaml.LoaderOptions
import org.yaml.snakeyaml.Yaml
import org.yaml.snakeyaml.constructor.SafeConstructor

internal object SubscriptionConfig {
    private const val VMESS_HOST_COMMENT_PREFIX = "# Mclash VMess HTTP/WS Host: "
    private const val legacyHostPrefix = "# Mclash HTTP/WS Host: "

    private fun hostCommentPrefix(line: String): String? = when {
        line.startsWith(VMESS_HOST_COMMENT_PREFIX) -> VMESS_HOST_COMMENT_PREFIX
        line.startsWith(legacyHostPrefix) -> legacyHostPrefix
        else -> null
    }

    fun runtimeHostComment(source: String, loader: Yaml): String =
        hostComment(readHost(source, loader))

    private fun hostComment(host: String): String = VMESS_HOST_COMMENT_PREFIX + quote(host)

    private fun readHost(source: String, loader: Yaml): String = source.removePrefix("\uFEFF").lineSequence()
        .mapNotNull { line -> hostCommentPrefix(line)?.let { line.removePrefix(it) } }
        .firstOrNull()?.let { loader.load<String>(it) }.orEmpty()

    private const val ipPrefix = "# Mclash 代理组 IP 筛选: "
    const val SOURCES_PREFIX = "# Mclash 订阅来源: "
    const val RAW_NAMES_PREFIX = "# Mclash 订阅节点原名: "
    private val BUILT_IN_POLICIES = setOf("DIRECT", "REJECT", "REJECT-DROP", "PASS", "COMPATIBLE", "GLOBAL")

    enum class CacheStatus { MISSING, EMPTY, VALID, CORRUPTED, READ_ERROR }

    data class CacheRead(
        val status: CacheStatus,
        val sources: LinkedHashMap<String, String> = linkedMapOf(),
    )

    sealed class SourceResolution {
        data class Resolved(val links: List<String>) : SourceResolution()
        data class Ambiguous(val message: String) : SourceResolution()
    }

    private data class DisambiguatedAssignment(
        val targetName: String,
        val rawName: String,
        val disambiguated: Boolean,
    )

    fun readSourceLinks(content: String?): List<String>? {
        if (content.isNullOrBlank()) return null
        val line = content.removePrefix("\uFEFF").lineSequence()
            .firstOrNull { it.startsWith(SOURCES_PREFIX) } ?: return null
        val loader = Yaml(SafeConstructor(LoaderOptions().apply {
            codePointLimit = 8 * 1024 * 1024
        }))
        val parsed = runCatching {
            loader.load<Any>(line.removePrefix(SOURCES_PREFIX))
        }.getOrNull() as? List<*> ?: return null
        val result = parsed.mapNotNull { (it as? String)?.trim()?.takeIf(String::isNotEmpty) }
        return result.takeIf { it.size == parsed.size && it.isNotEmpty() }
    }

    fun readRawNodeNames(content: String?): Map<String, String> {
        if (content.isNullOrBlank()) return emptyMap()
        val line = content.removePrefix("\uFEFF").lineSequence()
            .firstOrNull { it.startsWith(RAW_NAMES_PREFIX) } ?: return emptyMap()
        return runCatching {
            parseSourcesJsonStrict(line.removePrefix(RAW_NAMES_PREFIX))
        }.getOrDefault(linkedMapOf())
    }

    // Record local ownership before any subsequent airport edit can stamp a source.
    fun markLocalNodes(content: String): String {
        val clean = content.removePrefix("\uFEFF")
        val loader = Yaml(SafeConstructor(LoaderOptions().apply {
            codePointLimit = 8 * 1024 * 1024
            isAllowDuplicateKeys = false
        }))
        val config = loader.load<Map<*, *>>(clean)
        val names = (config["proxies"] as? List<*>).orEmpty()
            .mapNotNull { (it as? Map<*, *>)?.get("name") as? String }
        if (names.isEmpty()) return content
        val prefix = "# Mclash 手动节点: "
        val body = clean.lineSequence().filterNot { it.startsWith(prefix) }.joinToString("\n")
        return "$prefix[${names.joinToString(",", transform = ::quote)}]\n$body"
    }

    fun writeSourceLinks(content: String, links: List<String>): String {
        if (links.isEmpty()) return content
        val clean = content.removePrefix("\uFEFF")
        val sourcesLine = "$SOURCES_PREFIX[${links.joinToString(",", transform = ::quote)}]"
        val lines = clean.lineSequence().filterNot { it.startsWith(SOURCES_PREFIX) }.toList()
        val headerEnd = lines.indexOfFirst { !it.trimStart().startsWith("#") && it.isNotBlank() }
            .let { if (it < 0) lines.size else it }
        val result = ArrayList<String>(lines.size + 1)
        result.addAll(lines.subList(0, headerEnd))
        result.add(sourcesLine)
        result.addAll(lines.subList(headerEnd, lines.size))
        return result.joinToString("\n")
    }

    fun encodeSourcesJson(sources: Map<String, String>): String =
        "{" + sources.entries.joinToString(",") { (k, v) -> "${quote(k)}:${quote(v)}" } + "}"

    fun parseSourcesJsonStrict(raw: String): LinkedHashMap<String, String> {
        val text = raw.removePrefix("\uFEFF")
        val len = text.length
        var pos = 0
        fun skipWs() {
            while (pos < len && text[pos] in charArrayOf(' ', '\t', '\r', '\n')) pos++
        }
        fun parseString(): String {
            if (pos >= len || text[pos] != '"') throw IllegalArgumentException("JSON string expected")
            pos++
            val sb = StringBuilder()
            while (pos < len) {
                val c = text[pos++]
                when (c) {
                    '"' -> return sb.toString()
                    '\\' -> {
                        if (pos >= len) throw IllegalArgumentException("Unterminated escape")
                        when (val esc = text[pos++]) {
                            '"' -> sb.append('"')
                            '\\' -> sb.append('\\')
                            '/' -> sb.append('/')
                            'b' -> sb.append('\b')
                            'f' -> sb.append('\u000C')
                            'n' -> sb.append('\n')
                            'r' -> sb.append('\r')
                            't' -> sb.append('\t')
                            'u' -> {
                                if (pos + 4 > len) throw IllegalArgumentException("Invalid unicode escape")
                                val hex = text.substring(pos, pos + 4)
                                val code = hex.toIntOrNull(16)
                                    ?: throw IllegalArgumentException("Invalid unicode escape")
                                sb.append(code.toChar())
                                pos += 4
                            }
                            else -> throw IllegalArgumentException("Invalid escape: \\$esc")
                        }
                    }
                    else -> {
                        if (c.code < 0x20) throw IllegalArgumentException("Unescaped control char")
                        sb.append(c)
                    }
                }
            }
            throw IllegalArgumentException("Unterminated JSON string")
        }
        skipWs()
        if (pos >= len || text[pos] != '{') throw IllegalArgumentException("JSON object expected")
        pos++
        val result = linkedMapOf<String, String>()
        skipWs()
        if (pos < len && text[pos] == '}') {
            pos++
            skipWs()
            if (pos != len) throw IllegalArgumentException("Trailing JSON content")
            return result
        }
        while (true) {
            skipWs()
            val key = parseString()
            if (key.isBlank()) throw IllegalArgumentException("Blank cache key")
            if (result.containsKey(key)) throw IllegalArgumentException("Duplicate cache key")
            skipWs()
            if (pos >= len || text[pos] != ':') throw IllegalArgumentException("Colon expected")
            pos++
            skipWs()
            val value = parseString()
            result[key] = value
            skipWs()
            if (pos >= len) throw IllegalArgumentException("Unterminated JSON object")
            when (text[pos++]) {
                ',' -> continue
                '}' -> break
                else -> throw IllegalArgumentException("Expected ',' or '}'")
            }
        }
        skipWs()
        if (pos != len) throw IllegalArgumentException("Trailing JSON content")
        return result
    }

    fun decodeSourcesJson(raw: String): LinkedHashMap<String, String> = parseSourcesJsonStrict(raw)

    fun readCacheState(file: java.io.File): CacheRead {
        if (!file.exists()) return CacheRead(CacheStatus.MISSING)
        if (!file.isFile) return CacheRead(CacheStatus.READ_ERROR)
        val text = try {
            file.readBytes().decodeToString(throwOnInvalidSequence = true)
        } catch (_: java.nio.charset.CharacterCodingException) {
            return CacheRead(CacheStatus.CORRUPTED)
        } catch (_: Exception) {
            return CacheRead(CacheStatus.READ_ERROR)
        }
        if (text.removePrefix("\uFEFF").trim().isEmpty()) {
            return CacheRead(CacheStatus.CORRUPTED)
        }
        return try {
            val parsed = parseSourcesJsonStrict(text)
            if (parsed.isEmpty()) CacheRead(CacheStatus.EMPTY)
            else CacheRead(CacheStatus.VALID, parsed)
        } catch (_: Exception) {
            CacheRead(CacheStatus.CORRUPTED)
        }
    }

    private fun allocateUniqueNames(
        entries: List<Pair<String, String>>,
        blocked: Set<String>,
    ): List<DisambiguatedAssignment> {
        val claimed = HashSet<String>(entries.size * 2)
        val assigned = arrayOfNulls<DisambiguatedAssignment>(entries.size)
        for (i in entries.indices) {
            val (canonical, rawName) = entries[i]
            if (canonical !in blocked && canonical !in claimed) {
                claimed.add(canonical)
                assigned[i] = DisambiguatedAssignment(canonical, rawName, false)
            }
        }
        for (i in entries.indices) {
            if (assigned[i] != null) continue
            val (canonical, rawName) = entries[i]
            var suffix = 2
            var candidate = "$canonical ($suffix)"
            while (candidate in blocked || candidate in claimed) {
                suffix++
                candidate = "$canonical ($suffix)"
            }
            claimed.add(candidate)
            assigned[i] = DisambiguatedAssignment(candidate, rawName, true)
        }
        return assigned.map { it!! }
    }

    private fun hasModernSuperscriptMultiPrefix(name: String): Boolean {
        val caret = name.indexOf('^')
        if (caret <= 0) return false
        val digits = name.substring(0, caret).map { superscriptDigits.indexOf(it) }
        if (digits.isEmpty() || digits.any { it < 0 }) return false
        val number = digits.joinToString("").toIntOrNull() ?: return false
        return number >= 2
    }

    fun resolveSources(
        content: String?,
        cache: CacheRead,
        profileLinks: List<String>,
        infos: Map<String, String> = emptyMap(),
        websites: Map<String, String> = emptyMap(),
    ): SourceResolution {
        if (content.isNullOrBlank()) return SourceResolution.Resolved(emptyList())
        val loader = Yaml(SafeConstructor(LoaderOptions().apply {
            codePointLimit = 8 * 1024 * 1024
            isAllowDuplicateKeys = false
        }))
        val clean = content.removePrefix("\uFEFF")
        val parsed = runCatching { loader.load<Any>(clean) as? Map<*, *> }.getOrNull()
            ?: return SourceResolution.Ambiguous("配置文件格式无效，无法确认节点来源；原配置已保留")
        val manualPrefix = "# Mclash 手动节点: "
        val manualComment = clean.lineSequence().firstOrNull { it.startsWith(manualPrefix) }
        val manual = manualComment?.let {
            runCatching { loader.load<List<String>>(it.removePrefix(manualPrefix)) }.getOrNull()
        }.orEmpty().toSet()
        val nonManual = (parsed["proxies"] as? List<*>).orEmpty()
            .filterIsInstance<Map<*, *>>()
            .mapNotNull { it["name"] as? String }
            .filter { it !in manual }
        if (nonManual.isEmpty()) return SourceResolution.Resolved(emptyList())

        fun matchesCount(count: Int): Boolean {
            if (count <= 0) return false
            if (count == 1) return true
            return nonManual.all { airportNodeOrigin(it, count) != null }
        }

        val embedded = readSourceLinks(clean)
        if (embedded != null && matchesCount(embedded.size)) {
            return SourceResolution.Resolved(embedded)
        }
        if (cache.status == CacheStatus.VALID && matchesCount(cache.sources.size)) {
            return SourceResolution.Resolved(cache.sources.keys.toList())
        }
        if (cache.status == CacheStatus.CORRUPTED || cache.status == CacheStatus.READ_ERROR) {
            return SourceResolution.Ambiguous("订阅缓存已损坏或无法读取，无法确认节点来源；请先更新全部订阅以重建缓存，原配置已保留")
        }
        if (profileLinks.size == 1) {
            if (nonManual.any(::hasModernSuperscriptMultiPrefix)) {
                return SourceResolution.Ambiguous("无法确认现有节点的订阅来源，请先更新全部订阅后再操作；原配置已保留")
            }
            return SourceResolution.Resolved(profileLinks)
        }
        if (profileLinks.size >= 2) {
            val matchedIndices = nonManual.mapNotNull { airportNodeOrigin(it, profileLinks.size)?.first }
            if (matchedIndices.size == nonManual.size &&
                matchedIndices.toSet() == (0 until profileLinks.size).toSet()
            ) {
                return SourceResolution.Resolved(profileLinks)
            }
            val anyPrefixed = nonManual.any {
                airportNodeOrigin(it, maxOf(profileLinks.size, 99)) != null
            }
            if (!anyPrefixed) {
                val known = (infos.keys + websites.keys).filter { it in profileLinks }.distinct()
                if (known.size == 1) return SourceResolution.Resolved(known)
            }
        }
        return SourceResolution.Ambiguous("无法确认现有节点的订阅来源，请先更新全部订阅后再操作；原配置已保留")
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

    fun airportNodeOrigin(name: String, count: Int): Pair<Int, String>? {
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
        previous: List<*>,
        incomingByOrigin: Map<Pair<Int, String>, String>,
        manual: Set<String>,
        previousLinks: List<String>,
        links: List<String>,
        savedRawNames: Map<String, String>,
        reused: MutableSet<String>,
    ): Map<String, String> {
        if (previousLinks.isEmpty() || links.isEmpty()) return emptyMap()
        val incomingNames = incomingByOrigin.values.toSet()
        val newIndexes = links.withIndex().associate { it.value to it.index }
        return previous.filterIsInstance<Map<*, *>>().mapNotNull { node ->
            val name = node["name"] as? String ?: return@mapNotNull null
            if (name in manual) return@mapNotNull null
            val (oldIndex, parsedRaw) = airportNodeOrigin(name, previousLinks.size) ?: return@mapNotNull null
            val rawName = savedRawNames[name] ?: parsedRaw
            val newIndex = newIndexes[previousLinks[oldIndex]]
            val renamed = newIndex?.let { incomingByOrigin[it to rawName] }
            if (renamed == null) {
                if (name in incomingNames) reused.add(name)
                return@mapNotNull null
            }
            if (renamed != name && renamed !in manual) name to renamed else null
        }.toMap()
    }

    private fun renameRuleTarget(
        rule: String, renames: Map<String, String>, reused: Set<String> = emptySet(),
    ): String {
        val parts = rule.split(',').toMutableList()
        if (parts.size < 2 || parts.first().trim() == "SUB-RULE") return rule
        var target = parts.lastIndex
        while (target > 0 && parts[target].trim() in listOf("no-resolve", "src")) target--
        val policy = parts[target].trim()
        require(target == 0 || policy !in reused) {
            "规则引用的原节点 $policy 已移除，同名节点来源已变化，请先修改规则；原配置已保留"
        }
        val replacement = if (target > 0) renames[policy] else null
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
        val importingLocal = retainExistingNodes && readSourceLinks(previousConfig) == null
        val manualNames = if (importingLocal) {
            previousNodes.filterIsInstance<Map<*, *>>().mapNotNull { it["name"] as? String }
        } else manualComment?.let { loader.load<List<String>>(it.removePrefix(manualPrefix)) }.orEmpty()
        val manualNameSet = manualNames.toSet()
        val templateConfig = if (importingLocal) emptyMap<String, Any?>()
            else loader.load<Map<String, Any?>>(template)
        val initialGroups = ((previous?.get("proxy-groups") ?: templateConfig["proxy-groups"]) as? List<*>)
            .orEmpty().filterIsInstance<Map<*, *>>()
        val downloadedRawNames = downloaded.filterIsInstance<Map<*, *>>().mapNotNull { it["name"] as? String }
        val earlyReserved = BUILT_IN_POLICIES + initialGroups
            .filterNot { previous == null && it["name"] in downloadedRawNames && isDisabledDefaultGroup(it) }
            .mapNotNull { it["name"] as? String }
        require(downloadedRawNames.none { it in earlyReserved }) { "订阅节点名称与默认策略冲突" }

        val sourceCount = if (links.isEmpty()) 1 else links.size
        val downloadedMaps = downloaded.map { node ->
            require(node is Map<*, *>) { "订阅节点格式无效" }
            val name = node["name"] as? String
            require(!name.isNullOrBlank() && node["type"] is String) { "订阅节点缺少名称或类型" }
            node
        }
        val origins = downloadedMaps.map { node ->
            val name = node["name"] as String
            if (sourceCount <= 1) 0 to name
            else airportNodeOrigin(name, sourceCount) ?: (0 to name)
        }
        val assignments = allocateUniqueNames(
            entries = downloadedMaps.indices.map { i -> (downloadedMaps[i]["name"] as String) to origins[i].second },
            blocked = manualNameSet + earlyReserved,
        )
        val downloadedBatchRenames = linkedMapOf<String, String>()
        val incomingByOrigin = linkedMapOf<Pair<Int, String>, String>()
        val nextRawNames = linkedMapOf<String, String>()
        for (i in downloadedMaps.indices) {
            val originalDownloadedName = downloadedMaps[i]["name"] as String
            val assignment = assignments[i]
            if (assignment.targetName != originalDownloadedName) {
                downloadedBatchRenames[originalDownloadedName] = assignment.targetName
            }
            incomingByOrigin[origins[i].first to origins[i].second] = assignment.targetName
            if (assignment.disambiguated) {
                nextRawNames[assignment.targetName] = assignment.rawName
            }
        }
        val disambiguatedDownloaded = downloadedMaps.mapIndexed { i, node ->
            val targetName = assignments[i].targetName
            val upstream = node["dialer-proxy"] as? String
            val nextUpstream = if (upstream != null) downloadedBatchRenames[upstream] ?: upstream else null
            if (targetName == node["name"] && nextUpstream == upstream) {
                node
            } else {
                linkedMapOf<String, Any?>().apply {
                    node.forEach { (k, v) -> this[k as String] = v }
                    this["name"] = targetName
                    if (nextUpstream != null) this["dialer-proxy"] = nextUpstream
                }
            }
        }

        val savedRawNames = readRawNodeNames(previousConfig)
        // Check original rule targets before renaming surviving nodes.
        val reused = mutableSetOf<String>()
        val renames = subscriptionRenames(
            previousNodes,
            incomingByOrigin,
            manualNameSet,
            previousLinks,
            links,
            savedRawNames,
            reused,
        )
        fun rename(value: Any?): Any? = if (value is String) renames[value] ?: value else value
        fun renameMembers(roles: Map<String, List<String>>) =
            roles.mapValues { (_, members) -> members.map { renames[it] ?: it } }
        val manual = previousNodes.filterIsInstance<Map<*, *>>()
            .filter { it["name"] in manualNameSet }
            .map { node ->
                val upstream = rename(node["dialer-proxy"])
                if (upstream != node["dialer-proxy"]) node.toMutableMap().apply {
                    this["dialer-proxy"] = upstream
                } else node
            }
        val retainedNames = manual.map { it["name"] }.toSet()
        val nodes = manual + disambiguatedDownloaded
        val names = nodes.map { node ->
            val name = node["name"] as? String
            require(!name.isNullOrBlank() && node["type"] is String) { "订阅节点缺少名称或类型" }
            name
        }
        require(names.distinct().size == names.size) { "订阅节点名称重复" }
        val missing = previousNodes.filterIsInstance<Map<*, *>>().map { rename(it["name"]) }.toSet() - names.toSet()
        fun renameRules(rules: List<*>) = rules.map { entry ->
            val disabled = disabledRuleText(entry)
            when {
                entry is String -> renameRuleTarget(entry, renames, reused)
                disabled != null -> mapOf(DISABLED_RULE_KEY to renameRuleTarget(disabled, renames, reused))
                else -> entry
            }
        }
        val subRules = (previous?.get("sub-rules") as? Map<*, *>)?.mapValues { (_, rules) ->
            if (rules is List<*>) renameRules(rules) else rules
        }
        val rules = (previous?.get("rules") as? List<*>)?.let(::renameRules)
        val savedRules = rules.orEmpty() + subRules?.values.orEmpty().flatMap { (it as? List<*>).orEmpty() }
        for (rule in savedRules.mapNotNull { it as? String ?: disabledRuleText(it)?.takeIf(::isMatchRule) }) {
            val parts = rule.split(',').map { it.trim() }
            if (parts.first() == "SUB-RULE") continue
            val target = parts.dropLastWhile { it in listOf("no-resolve", "src") }.lastOrNull()
            require(target !in missing) { "节点 $target 已从订阅移除，但仍被规则引用，请先修改规则；原配置已保留" }
        }
        val config = if (importingLocal) linkedMapOf<String, Any?>()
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
                    val groupUpstream = rename(group[GROUP_CHAIN_UPSTREAM_KEY])
                    if (groupUpstream != group[GROUP_CHAIN_UPSTREAM_KEY]) {
                        this[GROUP_CHAIN_UPSTREAM_KEY] = groupUpstream
                    }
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
        val host = readHost(previousConfig ?: template, loader)
        config["proxies"] = if (host.isEmpty()) chainedNodes else {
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
        if ((config["proxy-groups"] as List<*>).filterIsInstance<Map<*, *>>()
                .any { GROUP_CHAIN_UPSTREAM_KEY in it }) {
            val runtime = config.toMutableMap()
            filterRuntimeGroups(runtime)
            applyGroupProxyChains(runtime)
        }
        val setMetadata = if (roleSets == null) "" else setsPrefix + "{" + roleSets.entries.joinToString(",") { (id, roles) ->
            quote(id) + ":{" + roles.entries.joinToString(",") { (role, members) -> quote(role) + ":[" + members.joinToString(",", transform = ::quote) + "]" } + "}"
        } + "}\n" + numberedChains.entries.joinToString("") { (id, chains) ->
            (if (roleSets[id]?.containsKey("back") == true) "# Mclash 后置链路 $id: {" else "# Mclash 链式节点 $id: {") + chains.entries.joinToString(",") { quote(it.key) + ":" + quote(it.value) } + "}\n"
        }
        val updatedGlobalMetadata = if (globalComment == null || globalRoles.isEmpty()) "" else
            globalPrefix + "{" + globalRoles.entries.joinToString(",") { (role, members) ->
                quote(role) + ":[" + members.joinToString(",", transform = ::quote) + "]"
            } + "}\n"
        val header = hostComment(host) + "\n" + setMetadata + updatedGlobalMetadata + filterPrefix + "{" + filters.entries.joinToString(",") { quote(it.key) + ":" + quote(it.value) } + "}" +
            (if (ipFilters.isEmpty()) "" else "\n$ipPrefix{" +
                ipFilters.entries.joinToString(",") { quote(it.key) + ":" + quote(it.value) } + "}") +
            (directComment?.let { "\n$it" } ?: "") +
            (rejectComment?.let { "\n$it" } ?: "") +
            (if (manualNames.isEmpty()) "" else "\n$manualPrefix[${manualNames.joinToString(",", transform = ::quote)}]") +
            (if (chainOverrides.isEmpty()) "" else "\n$chainPrefix{${chainOverrides.entries.joinToString(",") { quote(it.key) + ":" + quote(it.value) }}}") +
            (if (chainGroups.isEmpty()) "" else "\n$chainGroupPrefix{${chainGroups.entries.joinToString(",") { quote(it.key) + ":[" + it.value.joinToString(",", transform = ::quote) + "]" }}}") +
            (if (links.isEmpty()) "" else "\n$SOURCES_PREFIX[${links.joinToString(",", transform = ::quote)}]") +
            (if (nextRawNames.isEmpty()) "" else "\n$RAW_NAMES_PREFIX${encodeSourcesJson(nextRawNames)}")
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

    fun reorderAirports(
        content: String,
        previousLinks: List<String>,
        nextLinks: List<String>,
    ): String {
        if (previousLinks.isEmpty() || previousLinks.size != nextLinks.size) {
            return content
        }
        val clean = content.removePrefix("\uFEFF")
        val sourcesLine = "$SOURCES_PREFIX[${nextLinks.joinToString(",", transform = ::quote)}]"
        if (previousLinks == nextLinks) {
            return if (readSourceLinks(clean) == nextLinks) content else writeSourceLinks(clean, nextLinks)
        }
        val loader = Yaml(SafeConstructor(LoaderOptions().apply {
            codePointLimit = 8 * 1024 * 1024
            isAllowDuplicateKeys = false
        }))
        val parsed = loader.load<Any>(clean) as? Map<*, *>
            ?: throw IllegalArgumentException("配置内容无效，无法调整机场顺序；原配置已保留")
        val nodes = (parsed["proxies"] as? List<*>).orEmpty()
        if (nodes.isEmpty()) return writeSourceLinks(clean, nextLinks)
        val manualPrefix = "# Mclash 手动节点: "
        val manualComment = clean.lineSequence().firstOrNull { it.startsWith(manualPrefix) }
        val manual = manualComment?.let {
            runCatching { loader.load<List<String>>(it.removePrefix(manualPrefix)) }.getOrNull()
        }.orEmpty().toSet()
        val savedRawNames = readRawNodeNames(clean)
        val groupNames = (parsed["proxy-groups"] as? List<*>).orEmpty()
            .filterIsInstance<Map<*, *>>()
            .mapNotNull { it["name"] as? String }
            .toSet()
        val blocked = manual + BUILT_IN_POLICIES + groupNames
        val newIndexes = nextLinks.withIndex().associate { it.value to it.index }

        data class SubEntry(
            val oldName: String,
            val rawName: String,
            val newBucket: Int,
            val originalPos: Int,
            val canonical: String,
        )

        val subEntries = mutableListOf<SubEntry>()
        val nodeBucket = linkedMapOf<String, Int>()
        for ((pos, raw) in nodes.withIndex()) {
            val node = raw as? Map<*, *> ?: continue
            val name = node["name"] as? String ?: continue
            if (name in manual) continue
            val origin = airportNodeOrigin(name, previousLinks.size)
                ?: throw IllegalArgumentException("无法确认节点归属，请先更新全部订阅后再调整机场顺序；原配置已保留")
            val newIndex = newIndexes[previousLinks[origin.first]]
                ?: throw IllegalArgumentException("无法确认节点归属，请先更新全部订阅后再调整机场顺序；原配置已保留")
            val rawName = savedRawNames[name] ?: origin.second
            val canonical = airportNodeName(rawName, newIndex, nextLinks.size)
            nodeBucket[name] = newIndex
            subEntries.add(SubEntry(name, rawName, newIndex, pos, canonical))
        }
        if (subEntries.isEmpty()) return writeSourceLinks(clean, nextLinks)

        val orderedSubs = subEntries.sortedWith(compareBy<SubEntry> { it.newBucket }.thenBy { it.originalPos })
        val assignments = allocateUniqueNames(
            entries = orderedSubs.map { it.canonical to it.rawName },
            blocked = blocked,
        )
        val renames = linkedMapOf<String, String>()
        val nextRawNames = linkedMapOf<String, String>()
        val finalNamesCheck = HashSet<String>(nodes.size * 2)
        for (raw in nodes) {
            val name = (raw as? Map<*, *>)?.get("name") as? String ?: continue
            if (name in manual) {
                require(finalNamesCheck.add(name)) { "手动节点名称重复，无法调整机场顺序；原配置已保留" }
            }
        }
        for (i in orderedSubs.indices) {
            val entry = orderedSubs[i]
            val assignment = assignments[i]
            require(assignment.targetName !in blocked && finalNamesCheck.add(assignment.targetName)) {
                "节点重命名冲突，无法安全调整机场顺序；原配置已保留"
            }
            if (assignment.targetName != entry.oldName) {
                renames[entry.oldName] = assignment.targetName
            }
            if (assignment.disambiguated) {
                nextRawNames[assignment.targetName] = assignment.rawName
            }
        }
        fun rename(value: Any?): Any? = if (value is String) renames[value] ?: value else value
        val config = linkedMapOf<String, Any?>()
        parsed.forEach { (key, value) -> config[key as String] = value }

        val manualNodes = mutableListOf<Map<String, Any?>>()
        val buckets = Array(nextLinks.size) { mutableListOf<Map<String, Any?>>() }
        for (raw in nodes) {
            val node = raw as? Map<*, *> ?: continue
            val name = node["name"] as? String ?: continue
            val updated = linkedMapOf<String, Any?>()
            node.forEach { (k, v) -> updated[k as String] = v }
            if (name in manual) {
                if (updated.containsKey("dialer-proxy")) {
                    updated["dialer-proxy"] = rename(updated["dialer-proxy"])
                }
                manualNodes.add(updated)
            } else {
                updated["name"] = renames[name] ?: name
                if (updated.containsKey("dialer-proxy")) {
                    updated["dialer-proxy"] = rename(updated["dialer-proxy"])
                }
                buckets[nodeBucket[name]!!].add(updated)
            }
        }
        config["proxies"] = manualNodes + buckets.flatMap { it }

        val groups = (config["proxy-groups"] as? List<*>).orEmpty()
        if (groups.isNotEmpty()) {
            config["proxy-groups"] = groups.map { raw ->
                val group = raw as? Map<*, *> ?: return@map raw
                val updated = linkedMapOf<String, Any?>()
                group.forEach { (k, v) -> updated[k as String] = v }
                val members = updated["proxies"]
                if (members is List<*>) {
                    val renamedMembers = members.map(::rename).toMutableList()
                    val slots = mutableListOf<Int>()
                    val bucketed = mutableListOf<Triple<Int, Int, Any?>>()
                    for (k in members.indices) {
                        val rawMember = members[k] as? String
                        val bucket = if (rawMember != null) nodeBucket[rawMember] else null
                        if (bucket != null) {
                            slots.add(k)
                            bucketed.add(Triple(bucket, k, renamedMembers[k]))
                        }
                    }
                    if (slots.size > 1) {
                        bucketed.sortWith(compareBy<Triple<Int, Int, Any?>> { it.first }.thenBy { it.second })
                        for (k in slots.indices) {
                            renamedMembers[slots[k]] = bucketed[k].third
                        }
                    }
                    updated["proxies"] = renamedMembers
                }
                if (updated.containsKey("dialer-proxy")) {
                    updated["dialer-proxy"] = rename(updated["dialer-proxy"])
                }
                if (updated.containsKey(GROUP_CHAIN_UPSTREAM_KEY)) {
                    updated[GROUP_CHAIN_UPSTREAM_KEY] = rename(updated[GROUP_CHAIN_UPSTREAM_KEY])
                }
                updated
            }
        }

        fun renameRules(rules: List<*>) = rules.map { entry ->
            val disabled = disabledRuleText(entry)
            when {
                entry is String -> renameRuleTarget(entry, renames)
                disabled != null -> mapOf(DISABLED_RULE_KEY to renameRuleTarget(disabled, renames))
                else -> entry
            }
        }
        (config["rules"] as? List<*>)?.let { config["rules"] = renameRules(it) }
        (config["sub-rules"] as? Map<*, *>)?.let { subRules ->
            config["sub-rules"] = subRules.entries.associate { (k, v) ->
                k to if (v is List<*>) renameRules(v) else v
            }
        }

        val headerLines = clean.lineSequence().takeWhile { it.trimStart().startsWith("#") || it.isBlank() }.toList()
            .dropLastWhile { it.isBlank() }
            .filterNot { it.startsWith(SOURCES_PREFIX) || it.startsWith(RAW_NAMES_PREFIX) }
        val updatedHeader = headerLines.map { line ->
            when {
                line.startsWith("# Mclash 全局链路: ") -> {
                    val prefix = "# Mclash 全局链路: "
                    runCatching {
                        val roles = loader.load<Map<String, List<String>>>(line.removePrefix(prefix))
                        prefix + "{" + roles.entries.joinToString(",") { (role, members) ->
                            quote(role) + ":[" + members.joinToString(",") { quote(renames[it] ?: it) } + "]"
                        } + "}"
                    }.getOrDefault(line)
                }
                line.startsWith("# Mclash 链路设置: ") -> {
                    val prefix = "# Mclash 链路设置: "
                    runCatching {
                        val sets = loader.load<Map<String, Map<String, List<String>>>>(line.removePrefix(prefix))
                        prefix + "{" + sets.entries.joinToString(",") { (id, roles) ->
                            quote(id) + ":{" + roles.entries.joinToString(",") { (role, members) ->
                                quote(role) + ":[" + members.joinToString(",") { quote(renames[it] ?: it) } + "]"
                            } + "}"
                        } + "}"
                    }.getOrDefault(line)
                }
                line.startsWith("# Mclash 链路代理组: ") -> {
                    val prefix = "# Mclash 链路代理组: "
                    runCatching {
                        val map = loader.load<Map<String, List<String>>>(line.removePrefix(prefix))
                        prefix + "{" + map.entries.joinToString(",") { (groupName, members) ->
                            quote(groupName) + ":[" + members.joinToString(",") { quote(renames[it] ?: it) } + "]"
                        } + "}"
                    }.getOrDefault(line)
                }
                line.startsWith("# Mclash 节点链路: ") -> {
                    val prefix = "# Mclash 节点链路: "
                    runCatching {
                        val map = loader.load<Map<String, String>>(line.removePrefix(prefix))
                        prefix + "{" + map.entries.joinToString(",") { (k, v) ->
                            quote(renames[k] ?: k) + ":" + quote(renames[v] ?: v)
                        } + "}"
                    }.getOrDefault(line)
                }
                line.startsWith("# Mclash 链式节点 ") ||
                    line.startsWith("# Mclash 前置链路 ") ||
                    line.startsWith("# Mclash 后置链路 ") ||
                    line.startsWith("# Mclash 节点链路 ") -> {
                    val colon = line.indexOf(": ")
                    if (colon > 0) {
                        val prefix = line.substring(0, colon + 2)
                        runCatching {
                            val map = loader.load<Map<String, String>>(line.substring(colon + 2))
                            prefix + "{" + map.entries.joinToString(",") { (k, v) ->
                                quote(renames[k] ?: k) + ":" + quote(renames[v] ?: v)
                            } + "}"
                        }.getOrDefault(line)
                    } else line
                }
                else -> line
            }
        } + listOfNotNull(
            sourcesLine,
            if (nextRawNames.isEmpty()) null else "$RAW_NAMES_PREFIX${encodeSourcesJson(nextRawNames)}",
        )
        if ((config["proxy-groups"] as? List<*>).orEmpty().filterIsInstance<Map<*, *>>()
                .any { GROUP_CHAIN_UPSTREAM_KEY in it }) {
            val runtime = config.toMutableMap()
            filterRuntimeGroups(runtime)
            applyGroupProxyChains(runtime)
        }
        val dumped = Yaml(DumperOptions().apply {
            defaultFlowStyle = DumperOptions.FlowStyle.BLOCK
        }).dump(config)
        return updatedHeader.joinToString("\n") + "\n" + dumped
    }
}
