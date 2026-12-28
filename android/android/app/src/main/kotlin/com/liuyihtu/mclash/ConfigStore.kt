package com.liuyihtu.mclash

import android.content.Context
import android.net.Uri
import android.provider.OpenableColumns
import org.json.JSONArray
import org.json.JSONObject
import org.yaml.snakeyaml.LoaderOptions
import org.yaml.snakeyaml.Yaml
import org.yaml.snakeyaml.constructor.SafeConstructor
import java.io.File
import java.net.URL
import java.util.UUID
import java.util.zip.GZIPInputStream

internal data class ConfigProfile(
    val id: String,
    val name: String,
    val type: String,
    val url: String?,
    val updatedAt: Long,
    val subscriptionUserInfo: String? = null,
    val subscriptionNames: Map<String, String> = emptyMap(),
    val subscriptionResolveDomains: Map<String, Boolean> = emptyMap(),
    val subscriptionInfos: Map<String, String> = emptyMap(),
    val subscriptionWebsites: Map<String, String> = emptyMap(),
)

internal class ConfigStore(private val context: Context) {
    private val preferences = AppPreferences(context)
    private val mihomoDirectory = File(context.filesDir, "mihomo")
    private val configsDirectory = File(mihomoDirectory, "configs")
    private val legacyConfigFile = File(mihomoDirectory, "config.yaml")

    init {
        RootCoreProcess.initialize(context)
        migrateLegacyConfig()
        normalizeLocalProfileNames()
    }

    val configFile: File
        get() {
            val active = activeProfile()
            return if (active == null) {
                File(configsDirectory, "missing.yaml")
            } else {
                profileFile(active.id)
            }
        }

    fun exists(): Boolean = configFile.isFile && configFile.length() > 0

    /** Written only for a new service session, never by saved-profile edits. */
    fun recordRuntimeProfile(root: Boolean = false) {
        val profile = activeProfile() ?: return
        val snapshot = JSONObject().put("id", profile.id).put("name", profile.name)
        if (root) {
            snapshot.put("mode", preferences.rootProxyMode)
            snapshot.put("transport", preferences.transport)
        }
        writeAtomically(UnifiedProxy.runtimeFile(context, "runtime-profile.json", root),
            snapshot.toString().toByteArray(Charsets.UTF_8))
    }

    fun preserveRuntimeProfile() {
        val root = UnifiedProxy.rootActive
        if ((root || ProxyVpnService.running) &&
            !UnifiedProxy.runtimeFile(context, "runtime-profile.json", root).isFile) {
            recordRuntimeProfile(root)
        }
    }

    fun displayProfileName(): String? {
        preserveRuntimeProfile()
        if (UnifiedProxy.vpnActive || UnifiedProxy.rootActive) {
            val snapshot = UnifiedProxy.runtimeFile(context, "runtime-profile.json", UnifiedProxy.rootActive)
            val name = runCatching { JSONObject(snapshot.readText()).getString("name") }.getOrNull()
            if (name != null) return name
        }
        return activeProfile()?.name
    }


    fun displayRuntimeMode(): String {
        if (!UnifiedProxy.rootActive) return if (UnifiedProxy.vpnActive) "vpn" else preferences.transport
        val snapshot = UnifiedProxy.runtimeFile(context, "runtime-profile.json", true)
        return runCatching {
            val runtime = JSONObject(snapshot.readText())
            runtime.optString("transport").takeIf { it.isNotEmpty() }
                ?: runtime.getString("mode")
        }
            .getOrDefault(preferences.rootProxyMode)
    }

    fun proxyGroupOrder(): List<String> {
        if (!exists()) return emptyList()
        val source = if (UnifiedProxy.vpnActive || UnifiedProxy.rootActive)
            UnifiedProxy.runtimeFile(context, "runtime.yaml", UnifiedProxy.rootActive).takeIf(File::isFile) ?: configFile
            else configFile
        return parseProxyGroupOrder(
            source.readText(Charsets.UTF_8).removePrefix("\uFEFF"),
        )
    }

    fun activeProfile(): ConfigProfile? {
        val profiles = readProfiles()
        if (profiles.isEmpty()) return null

        val selected = profiles.firstOrNull { it.id == preferences.activeConfigId }
            ?: profiles.first()
        if (preferences.activeConfigId != selected.id) {
            preferences.activeConfigId = selected.id
            preferences.configFileName = selected.name
        }
        return selected
    }

    fun listMaps(): List<Map<String, Any?>> {
        val activeId = activeProfile()?.id
        return readProfiles().map { profile ->
            mapOf(
                "id" to profile.id,
                "name" to profile.name,
                "type" to profile.type,
                "url" to profile.url,
                "updatedAt" to profile.updatedAt,
                "subscriptionUserInfo" to profile.subscriptionUserInfo,
                "subscriptionNames" to profile.subscriptionNames,
                "subscriptionResolveDomains" to profile.subscriptionResolveDomains,
                "subscriptionInfos" to profile.subscriptionInfos,
                "subscriptionWebsites" to profile.subscriptionWebsites,
                "subscriptionSources" to listSubscriptionSources(profile),
                "active" to (profile.id == activeId),
                "exists" to profileFile(profile.id).isFile,
            )
        }
    }

    fun import(uris: List<Uri>): List<ConfigProfile> {
        require(uris.isNotEmpty()) { "未选择配置文件" }

        data class PendingConfig(val name: String, val bytes: ByteArray)

        val pending = uris.map { uri ->
            val fileName = displayName(uri)
            val extension = fileName
                .substringAfterLast('.', missingDelimiterValue = "")
                .lowercase()
            require(extension == "yaml" || extension == "yml") {
                "只支持 .yaml 或 .yml 文件：$fileName"
            }

            val bytes = context.contentResolver.openInputStream(uri)?.use { input ->
                readStreamWithLimit(input)
            } ?: error("无法读取配置文件：$fileName")
            validateYaml(bytes, "配置文件 $fileName")
            PendingConfig(defaultLocalName(fileName), bytes)
        }

        val profiles = readProfiles()
        val added = pending.map { item ->
            val profile = ConfigProfile(
                id = UUID.randomUUID().toString(),
                name = item.name,
                type = TYPE_LOCAL,
                url = null,
                updatedAt = System.currentTimeMillis(),
            )
            writeAtomically(profileFile(profile.id), item.bytes)
            profiles += profile
            profile
        }

        writeProfiles(profiles)
        if (added.isNotEmpty()) {
            select(added.first().id)
        }
        return added
    }

    @Synchronized
    fun addSubscription(name: String, rawUrl: String, subscriptionNames: Map<String, String>? = null, subscriptionResolveDomains: Map<String, Boolean>? = null): ConfigProfile {
        require(name.isNotBlank()) { "订阅名称不能为空" }
        require(rawUrl.isNotBlank()) { "订阅链接不能为空" }

        require(readProfiles().none { it.type == TYPE_SUBSCRIPTION }) {
            "只能添加一个机场配置，请在已有配置中添加机场"
        }

        val links = SubscriptionConfig.links(rawUrl)
        val profile = ConfigProfile(
            id = UUID.randomUUID().toString(),
            name = name,
            type = TYPE_SUBSCRIPTION,
            url = links.joinToString("\n"),
            updatedAt = System.currentTimeMillis(),
            subscriptionResolveDomains = subscriptionResolveDomains.orEmpty().filterKeys { it in links },
            subscriptionNames = subscriptionNames.orEmpty().filterKeys { it in links }.mapValues { it.value.trim() },
        )
        val profiles = readProfiles()
        profiles += profile
        writeConfigAndProfiles(profile.id, defaultConfigContent().toByteArray(Charsets.UTF_8), profiles, emptyMap())
        if (preferences.activeConfigId == null) select(profile.id)
        return profile
    }

    @Synchronized
    fun editSubscriptionAirport(id: String, oldUrl: String? = null, name: String? = null, url: String? = null, order: List<String>? = null, resolveDomains: Boolean? = null): ConfigProfile {
        val profiles = readProfiles()
        val index = profiles.indexOfFirst { it.id == id }
        require(index >= 0) { "找不到订阅配置" }
        val profile = profiles[index]
        val convertingLocal = profile.type == TYPE_LOCAL && oldUrl == null && order == null && url != null
        require(profile.type == TYPE_SUBSCRIPTION || convertingLocal) { "这不是订阅配置" }
        val links = if (convertingLocal) emptyList()
            else SubscriptionConfig.links(profile.url ?: error("订阅链接不存在"))
        val next = links.toMutableList()
        val names = profile.subscriptionNames.toMutableMap()
        val resolutions = profile.subscriptionResolveDomains.toMutableMap()
        val newUrl = url?.let { SubscriptionConfig.links(it).singleOrNull() ?: error("每个机场只能有一个订阅链接") }
        if (order != null) {
            require(order.size == links.size && order.toSet() == links.toSet()) { "机场排序无效" }
            next.clear()
            next.addAll(order)
        } else {
            if (oldUrl != null) require(oldUrl in links) { "找不到机场" }
            require(oldUrl != null || newUrl != null) { "订阅链接不能为空" }
            if (newUrl != null) {
                require(!name.isNullOrBlank()) { "机场名称不能为空" }
                require(newUrl == oldUrl || newUrl !in links) { "订阅链接重复" }
            }
            if (oldUrl == null) next.add(newUrl!!) else {
                val airportIndex = next.indexOf(oldUrl)
                if (newUrl == null) next.removeAt(airportIndex) else next[airportIndex] = newUrl
                names.remove(oldUrl)
                resolutions.remove(oldUrl)
            }
            if (newUrl != null) {
                names[newUrl] = name!!.trim()
                resolutions[newUrl] = resolveDomains ?: profile.subscriptionResolveDomains[oldUrl] ?: false
            }
        }
        require(next.isNotEmpty()) { "删除最后一个机场时请删除配置" }
        val updated = profile.copy(
            type = TYPE_SUBSCRIPTION,
            url = next.joinToString("\n"),
            updatedAt = System.currentTimeMillis(),
            subscriptionNames = names,
            subscriptionResolveDomains = resolutions,
            subscriptionUserInfo = next.singleOrNull()?.let(profile.subscriptionInfos::get),
            subscriptionInfos = profile.subscriptionInfos.filterKeys { it in next },
            subscriptionWebsites = profile.subscriptionWebsites.filterKeys { it in next },
        )
        profiles[index] = updated
        if (convertingLocal) {
            val local = SubscriptionConfig.markLocalNodes(getContent(id)).toByteArray(Charsets.UTF_8)
            validateYaml(local, "配置")
            writeConfigAndProfiles(id, local, profiles, emptyMap())
        } else if (order != null && next != links && profileFile(id).isFile) {
            val existing = getContent(id)
            val cacheRead = readSubscriptionCacheState(id)
            val resolved = SubscriptionConfig.resolveSources(
                existing,
                cacheRead,
                links,
                infos = profile.subscriptionInfos,
                websites = profile.subscriptionWebsites,
            )
            val actualSources = when (resolved) {
                is SubscriptionConfig.SourceResolution.Resolved -> resolved.links
                is SubscriptionConfig.SourceResolution.Ambiguous -> throw IllegalStateException(resolved.message)
            }
            if (actualSources.isEmpty()) {
                writeProfiles(profiles)
            } else {
                val nextSources = next.filter { it in actualSources } +
                    actualSources.filter { it !in next }
                val reorderedContent = SubscriptionConfig.reorderAirports(existing, actualSources, nextSources)
                val reorderedBytes = reorderedContent.toByteArray(Charsets.UTF_8)
                validateYaml(reorderedBytes, "配置")
                val reorderedSources = if (cacheRead.status != SubscriptionConfig.CacheStatus.VALID) null else linkedMapOf<String, String>().apply {
                    for (link in nextSources) {
                        cacheRead.sources[link]?.let { put(link, it) }
                    }
                    for ((link, body) in cacheRead.sources) {
                        putIfAbsent(link, body)
                    }
                }
                writeConfigAndProfiles(
                    id,
                    reorderedBytes,
                    profiles,
                    reorderedSources,
                )
            }
        } else {
            val linksChanged = next != links
            val existing = if (linksChanged && profileFile(id).isFile) runCatching { getContent(id) }.getOrNull() else null
            var stampedBytes: ByteArray? = null
            if (existing != null && SubscriptionConfig.readSourceLinks(existing) == null) {
                val cacheRead = readSubscriptionCacheState(id)
                val resolved = SubscriptionConfig.resolveSources(
                    existing,
                    cacheRead,
                    links,
                    infos = profile.subscriptionInfos,
                    websites = profile.subscriptionWebsites,
                )
                if (resolved is SubscriptionConfig.SourceResolution.Resolved && resolved.links.isNotEmpty()) {
                    val stamped = SubscriptionConfig.writeSourceLinks(existing, resolved.links)
                    val candidate = stamped.toByteArray(Charsets.UTF_8)
                    validateYaml(candidate, "配置")
                    stampedBytes = candidate
                }
            }
            if (stampedBytes != null) {
                writeConfigAndProfiles(id, stampedBytes, profiles, null)
            } else {
                writeProfiles(profiles)
            }
        }
        return updated
    }

    private fun readSubscriptionCacheState(id: String): SubscriptionConfig.CacheRead =
        SubscriptionConfig.readCacheState(subscriptionCacheFile(id))

    private fun listSubscriptionSources(profile: ConfigProfile): List<String> {
        if (profile.type != TYPE_SUBSCRIPTION) return emptyList()
        val file = profileFile(profile.id)
        val embedded = if (file.isFile && file.length() <= MAX_CONFIG_BYTES) {
            runCatching { SubscriptionConfig.readSourceLinks(file.readText(Charsets.UTF_8)) }.getOrNull()
        } else null
        if (!embedded.isNullOrEmpty()) return embedded
        val cacheRead = readSubscriptionCacheState(profile.id)
        return if (cacheRead.status == SubscriptionConfig.CacheStatus.VALID) {
            cacheRead.sources.keys.toList()
        } else emptyList()
    }

    @Synchronized
    fun refreshSubscription(id: String, url: String? = null): ConfigProfile {
        val profiles = readProfiles()
        val index = profiles.indexOfFirst { it.id == id }
        require(index >= 0) { "找不到订阅配置" }
        val profile = profiles[index]
        require(profile.type == TYPE_SUBSCRIPTION) { "这不是订阅配置" }
        val rawUrl = profile.url ?: error("订阅链接不存在")
        val profileLinks = SubscriptionConfig.links(rawUrl)
        val cacheRead = readSubscriptionCacheState(id)
        val existingContent = profileFile(id).takeIf(File::isFile)?.readText(Charsets.UTF_8)
        val partialRefresh = url != null && profileLinks.size > 1
        val resolvedSources = SubscriptionConfig.resolveSources(
            existingContent,
            cacheRead,
            profileLinks,
            infos = profile.subscriptionInfos,
            websites = profile.subscriptionWebsites,
        )
        if (partialRefresh) {
            if (cacheRead.status == SubscriptionConfig.CacheStatus.CORRUPTED ||
                cacheRead.status == SubscriptionConfig.CacheStatus.READ_ERROR
            ) {
                error("订阅缓存已损坏或无法读取，无法单独更新单个机场；请先更新全部订阅以重建缓存，原配置已保留")
            }
            if (resolvedSources is SubscriptionConfig.SourceResolution.Ambiguous) {
                error(resolvedSources.message)
            }
            val activeSources = (resolvedSources as SubscriptionConfig.SourceResolution.Resolved).links
            val missingOtherCache = profileLinks.any { other ->
                other != url && other in activeSources && !cacheRead.sources.containsKey(other)
            }
            if (missingOtherCache) {
                error("其他机场缺少订阅缓存，无法单独更新此机场；请先更新全部订阅，原配置已保留")
            }
        }
        val cachedSources = if (cacheRead.status == SubscriptionConfig.CacheStatus.VALID) {
            cacheRead.sources
        } else linkedMapOf()
        val previousLinks = when (resolvedSources) {
            is SubscriptionConfig.SourceResolution.Resolved -> resolvedSources.links
            is SubscriptionConfig.SourceResolution.Ambiguous ->
                SubscriptionConfig.readSourceLinks(existingContent).orEmpty()
        }
        val download = downloadSubscription(
            rawUrl,
            existingContent,
            url, cachedSources, profile.subscriptionInfos, resolveDomains = profile.subscriptionResolveDomains,
            previousLinks = previousLinks,
            cachedWebsites = profile.subscriptionWebsites,
            retainExistingNodes = cacheRead.status == SubscriptionConfig.CacheStatus.EMPTY,
        )
        val updated = profile.copy(updatedAt = System.currentTimeMillis(), subscriptionUserInfo = download.userInfo, subscriptionInfos = download.userInfos,
            subscriptionWebsites = download.websites)
        synchronized(storeLock) {
            val latest = readProfiles()
            val latestIndex = latest.indexOfFirst { it.id == id }
            check(latestIndex >= 0 && latest[latestIndex] == profile) { "配置已变化，请重新更新订阅" }
            latest[latestIndex] = updated
            writeConfigAndProfiles(id, download.bytes, latest, download.sources)
        }
        return updated
    }

    fun getContent(id: String): String {
        val profile = readProfiles().firstOrNull { it.id == id } ?: error("找不到配置")
        val file = profileFile(profile.id)
        require(file.isFile) { "配置文件不存在" }
        require(file.length() <= MAX_CONFIG_BYTES) { "配置内容超过 8 MB" }
        return file.readText(Charsets.UTF_8).removePrefix("\uFEFF")
    }

    fun saveContent(id: String?, content: String): ConfigProfile = synchronized(storeLock) {
        val profiles = readProfiles()
        val index = profiles.indexOfFirst { it.id == id }
        val profile = if (id == null) {
            check(profiles.isEmpty()) { "当前配置已变化，请重新扫码" }
            ConfigProfile(UUID.randomUUID().toString(), "本地配置", TYPE_LOCAL, null, System.currentTimeMillis())
        } else {
            require(index >= 0) { "找不到配置" }
            profiles[index].copy(updatedAt = System.currentTimeMillis())
        }
        val bytes = content.removePrefix("\uFEFF").toByteArray(Charsets.UTF_8)
        validateYaml(bytes, "配置")
        configsDirectory.mkdirs()
        val candidate = File.createTempFile("edit-", ".yaml", configsDirectory)
        try {
            candidate.writeBytes(bytes)
            if (UnifiedProxy.rootSelectedOrActive(context)) RootCoreProcess.validateConfig(context, candidate)
            else MihomoProcess.validateConfig(context, candidate)
        } finally {
            candidate.delete()
        }
        val target = profileFile(profile.id)
        if (target.isFile) {
            writeFileAtomically(File(target.path + ".bak"), target.readBytes())
        }
        if (index == -1) profiles += profile else profiles[index] = profile
        writeConfigAndProfiles(profile.id, bytes, profiles)
        if (id == null) activeProfile()
        profile
    }

    fun rename(id: String, rawName: String): ConfigProfile = synchronized(storeLock) {
        val name = rawName.trim()
        require(name.isNotEmpty()) { "配置名称不能为空" }

        val profiles = readProfiles()
        val index = profiles.indexOfFirst { it.id == id }
        require(index >= 0) { "找不到配置" }

        val updated = profiles[index].copy(name = name)
        profiles[index] = updated
        writeProfiles(profiles)

        if (preferences.activeConfigId == id) {
            preferences.configFileName = updated.name
        }
        QuickSettingsTileUpdater.request(context)
        updated
    }

    fun select(id: String) = synchronized(storeLock) {
        val profile = readProfiles().firstOrNull { it.id == id }
            ?: error("找不到配置")
        require(profileFile(profile.id).isFile) { "配置文件不存在，请重新导入或更新订阅" }
        check(!UnifiedProxy.vpnActive && !UnifiedProxy.rootActive) { "请先停止代理再修改配置" }
        writeAtomically(UnifiedProxy.runtimeFile(context, "runtime.yaml", preferences.transport != "vpn"),
            UnifiedProxy.previewConfig(context, profileFile(id)).toByteArray(Charsets.UTF_8))
        preferences.activeConfigId = profile.id
        preferences.configFileName = profile.name
        QuickSettingsTileUpdater.request(context)
    }

    fun delete(id: String) = synchronized(storeLock) {
        val profiles = readProfiles()
        val index = profiles.indexOfFirst { it.id == id }
        require(index >= 0) { "找不到配置" }

        val deletingActive = preferences.activeConfigId == id
        for (root in listOf(false, true)) {
            val runtime = UnifiedProxy.runtimeFile(context, "runtime.yaml", root)
            val snapshot = UnifiedProxy.runtimeFile(context, "runtime-profile.json", root)
            val runtimeOwner = runCatching { JSONObject(snapshot.readText()).optString("id") }.getOrNull()
            removeRuntimeFiles(runtime, snapshot, deletingActive || runtimeOwner == id)
        }
        removeProfileFiles(profileFile(id), subscriptionCacheFile(id))
        profiles.removeAt(index)
        writeProfiles(profiles)

        if (deletingActive) {
            val next = profiles.firstOrNull()
            preferences.activeConfigId = next?.id
            preferences.configFileName = next?.name
        }
        QuickSettingsTileUpdater.request(context)
    }

    private data class SubscriptionDownload(
        val bytes: ByteArray,
        val userInfo: String?,
        val sources: Map<String, String> = emptyMap(),
        val userInfos: Map<String, String> = emptyMap(),
        val website: String? = null,
        val websites: Map<String, String> = emptyMap(),
    )

    private fun downloadSubscription(rawUrl: String, previousConfig: String? = null, selectedUrl: String? = null, cachedSources: Map<String, String> = emptyMap(), cachedUserInfos: Map<String, String> = emptyMap(), resolveDomains: Map<String, Boolean> = emptyMap(), previousLinks: List<String> = emptyList(), cachedWebsites: Map<String, String> = emptyMap(), retainExistingNodes: Boolean = false): SubscriptionDownload {
        val urls = SubscriptionConfig.links(rawUrl)
        require(selectedUrl == null || selectedUrl in urls) { "订阅链接不存在" }
        var totalBytes = 0L
        val sources = linkedMapOf<String, SubscriptionDownload>()
        for ((index, url) in urls.withIndex()) {
            val downloading = selectedUrl == null || url == selectedUrl
            val route = if (downloading) subscriptionRoute() else null
            val source = if (route != null) {
                try {
                    downloadSubscriptionSource(url, route)
                } catch (error: Exception) {
                    if (urls.size == 1) throw error
                    error("第 ${index + 1} 个订阅下载失败：${error.message ?: "连接失败"}；原配置已保留")
                }
            } else {
                // The other cards may not have been updated yet.
                val cached = cachedSources[url] ?: continue
                SubscriptionDownload(cached.toByteArray(Charsets.UTF_8), cachedUserInfos[url], website = cachedWebsites[url])
            }
            totalBytes += source.bytes.size
            require(totalBytes <= MAX_CONFIG_BYTES) { "订阅总内容超过 8 MB" }
            val normalized = SubscriptionConfig.mergeSources(listOf(source.bytes.toString(Charsets.UTF_8)))
            val dnsRoute = route?.takeIf { resolveDomains[url] == true }
            val effective = if (dnsRoute == null) normalized else NodeDomainResolver.resolve(normalized, dnsRoute::lookup)
            sources[url] = source.copy(bytes = effective.toByteArray(Charsets.UTF_8))
        }
        val contents = sources.mapValues { (_, source) -> source.bytes.toString(Charsets.UTF_8) }
        val merged = SubscriptionConfig.mergeSources(contents.values.toList())
        return SubscriptionDownload(
            buildSubscriptionConfig(merged.toByteArray(Charsets.UTF_8), previousConfig, previousLinks, contents.keys.toList(), retainExistingNodes),
            urls.singleOrNull()?.let { sources[it]?.userInfo },
            contents,
            userInfos = sources.mapNotNull { (url, source) -> source.userInfo?.let { url to it } }.toMap(),
            websites = sources.mapNotNull { (url, source) -> source.website?.let { url to it } }.toMap(),
        )
    }

    private fun subscriptionRoute(): SubscriptionNetwork.Route {
        var state = UnifiedProxy.outboundStatus()
        if (state == "stopped") return SubscriptionNetwork.systemRoute { UnifiedProxy.outboundStatus() == "stopped" }
        // Subscription downloads run on a worker. Never downgrade a pending start.
        for (attempt in 1..5) {
            if (state != "starting") break
            Thread.sleep(200)
            state = UnifiedProxy.outboundStatus()
        }
        check(state == "running") { "代理状态不可用，请稍后重试" }
        return SubscriptionNetwork.fromRuntime(UnifiedProxy.runtimeFile(context, "runtime.yaml", UnifiedProxy.rootActive))
    }

    private fun downloadSubscriptionSource(
        rawUrl: String, route: SubscriptionNetwork.Route, redirectsLeft: Int = 5,
    ): SubscriptionDownload {
        val parsed = URL(rawUrl)
        require(parsed.protocol == "http" || parsed.protocol == "https") {
            "订阅链接只支持 http:// 或 https://"
        }

        val connection = route.open(parsed)
        connection.instanceFollowRedirects = false
        connection.connectTimeout = 15_000
        connection.readTimeout = 30_000
        connection.requestMethod = "GET"
        connection.setRequestProperty("User-Agent", "clash.meta")
        connection.setRequestProperty(
            "Accept",
            "application/yaml, text/yaml, text/plain, application/octet-stream, */*",
        )
        connection.setRequestProperty("Accept-Encoding", "gzip")

        try {
            val code = connection.responseCode
            if (code in setOf(301, 302, 303, 307, 308)) {
                check(redirectsLeft > 0) { "订阅重定向次数过多" }
                val location = connection.getHeaderField("Location") ?: error("订阅重定向地址无效")
                val next = URL(parsed, location)
                require(parsed.protocol != "https" || next.protocol == "https") { "订阅重定向不允许降级到 HTTP" }
                connection.disconnect()
                return downloadSubscriptionSource(next.toString(), route, redirectsLeft - 1)
            }
            require(code in 200..299) { "订阅下载失败：HTTP $code" }

            val contentLength = connection.contentLengthLong
            require(contentLength <= MAX_CONFIG_BYTES || contentLength < 0) {
                "订阅内容超过 8 MB"
            }

            val rawInput = connection.inputStream
            val input = if (
                connection.contentEncoding?.contains("gzip", ignoreCase = true) == true
            ) {
                GZIPInputStream(rawInput)
            } else {
                rawInput
            }

            val bytes = input.use(::readStreamWithLimit)

            return SubscriptionDownload(
                bytes = bytes,
                userInfo = connection.getHeaderField("Subscription-Userinfo"),
                website = connection.getHeaderField("Profile-Web-Page-Url")?.trim()?.takeIf(String::isNotEmpty),
            )
        } finally {
            connection.disconnect()
        }
    }

    private fun writeConfigAndProfiles(id: String, bytes: ByteArray, profiles: List<ConfigProfile>, sources: Map<String, String>? = null) = synchronized(storeLock) {
        val target = profileFile(id)
        val oldBytes = target.takeIf(File::isFile)?.readBytes()
        val cache = subscriptionCacheFile(id)
        val oldCache = if (sources != null && cache.exists()) cache.readBytes() else null
        val runtime = UnifiedProxy.runtimeFile(context, "runtime.yaml", preferences.transport != "vpn")
        val syncRuntime = preferences.activeConfigId == id && !UnifiedProxy.vpnActive && !UnifiedProxy.rootActive
        val oldRuntime = if (syncRuntime) runtime.takeIf(File::isFile)?.readBytes() else null
        writeAtomically(target, bytes)
        try {
            if (syncRuntime) {
                val generated = UnifiedProxy.previewConfig(context, target).toByteArray(Charsets.UTF_8)
                writeAtomically(runtime, generated)
            }
            if (sources != null) {
                writeAtomically(
                    cache,
                    SubscriptionConfig.encodeSourcesJson(sources).toByteArray(Charsets.UTF_8),
                )
            }
            writeProfiles(profiles)
        } catch (error: Throwable) {
            if (sources != null) {
                if (oldCache == null) cache.delete() else writeAtomically(cache, oldCache)
            }
            if (oldBytes == null) target.delete() else writeAtomically(target, oldBytes)
            if (syncRuntime) {
                if (oldRuntime == null) runtime.delete() else writeAtomically(runtime, oldRuntime)
            }
            throw error
        }
    }

    fun defaultConfigContent(): String =
        context.assets.open(DEFAULT_CONFIG_ASSET).bufferedReader().use { it.readText() }

    private fun buildSubscriptionConfig(
        bytes: ByteArray, previousConfig: String? = null,
        previousLinks: List<String> = emptyList(), links: List<String> = emptyList(),
        retainExistingNodes: Boolean = false,
    ): ByteArray {
        validateYaml(bytes, "订阅")
        val generated = SubscriptionConfig.build(defaultConfigContent(), bytes.toString(Charsets.UTF_8), previousConfig, previousLinks, links, retainExistingNodes)
            .toByteArray(Charsets.UTF_8)
        validateYaml(generated, "生成的订阅配置")
        return generated
    }

    private fun validateYaml(bytes: ByteArray, source: String) {
        require(bytes.isNotEmpty()) { "$source 内容为空" }
        require(bytes.size <= MAX_CONFIG_BYTES) { "$source 内容超过 8 MB" }

        val text = bytes.toString(Charsets.UTF_8).removePrefix("\uFEFF").trim()
        require(text.isNotEmpty()) { "$source 内容为空" }
        val start = text.take(1024).lowercase()
        require(!start.startsWith("<!doctype html") && !start.startsWith("<html")) {
            "$source 返回了 HTML 错误页"
        }
        require(!text.startsWith("{") && !text.startsWith("[")) {
            "$source 返回了 JSON 错误页"
        }
        require(MIHOMO_KEY_REGEX.containsMatchIn(text)) {
            "$source 没有返回 mihomo YAML；请确认机场提供 Mclash/Mihomo 订阅"
        }
    }

    private fun readStreamWithLimit(stream: java.io.InputStream): ByteArray =
        readConfigStream(stream, MAX_CONFIG_BYTES)

    private fun displayName(uri: Uri): String =
        context.contentResolver.query(
            uri,
            arrayOf(OpenableColumns.DISPLAY_NAME),
            null,
            null,
            null,
        )?.use { cursor ->
            val index = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
            if (cursor.moveToFirst() && index >= 0) cursor.getString(index) else null
        } ?: uri.lastPathSegment?.substringAfterLast('/') ?: "config.yaml"

    private fun writeAtomically(target: File, bytes: ByteArray) {
        writeFileAtomically(target, bytes)
    }

    private fun subscriptionCacheFile(id: String): File = File(configsDirectory, "$id.subscriptions.json")

    private fun profileFile(id: String): File =
        File(configsDirectory, "$id.yaml")

    private fun readProfiles(): MutableList<ConfigProfile> {
        val array = runCatching { JSONArray(preferences.configProfilesJson) }
            .getOrElse { JSONArray() }
        val profiles = mutableListOf<ConfigProfile>()

        for (index in 0 until array.length()) {
            val item = array.optJSONObject(index) ?: continue
            val id = item.optString("id")
            val name = item.optString("name")
            val type = item.optString("type")
            if (id.isBlank() || name.isBlank()) continue
            if (type != TYPE_LOCAL && type != TYPE_SUBSCRIPTION) continue

            val url = if (item.isNull("url")) {
                null
            } else {
                item.optString("url").takeIf { it.isNotEmpty() }
            }
            profiles += ConfigProfile(
                id = id,
                name = name,
                type = type,
                url = url,
                updatedAt = item.optLong("updatedAt", 0L),
                subscriptionUserInfo = if (item.isNull("subscriptionUserInfo")) null
                    else item.optString("subscriptionUserInfo"),
                subscriptionResolveDomains = item.optJSONObject("subscriptionResolveDomains")?.let { values ->
                    values.keys().asSequence().associateWith { values.optBoolean(it, false) }
                }.orEmpty(),
                subscriptionNames = item.optJSONObject("subscriptionNames")?.let { names ->
                    names.keys().asSequence().associateWith { names.getString(it) }
                }.orEmpty(),
                subscriptionInfos = item.optJSONObject("subscriptionInfos")?.let { infos ->
                    infos.keys().asSequence().associateWith { infos.getString(it) }
                }.orEmpty(),
                subscriptionWebsites = item.optJSONObject("subscriptionWebsites")?.let { websites ->
                    websites.keys().asSequence().associateWith { websites.getString(it) }
                }.orEmpty(),
            )
        }
        return profiles
    }

    private fun writeProfiles(profiles: List<ConfigProfile>) {
        val array = JSONArray()
        profiles.forEach { profile ->
            array.put(
                JSONObject()
                    .put("id", profile.id)
                    .put("name", profile.name)
                    .put("type", profile.type)
                    .put("url", profile.url ?: JSONObject.NULL)
                    .put("updatedAt", profile.updatedAt)
                    .put("subscriptionUserInfo", profile.subscriptionUserInfo ?: JSONObject.NULL)
                    .put("subscriptionNames", JSONObject(profile.subscriptionNames))
                    .put("subscriptionResolveDomains", JSONObject(profile.subscriptionResolveDomains))
                    .put("subscriptionInfos", JSONObject(profile.subscriptionInfos))
                    .put("subscriptionWebsites", JSONObject(profile.subscriptionWebsites)),
            )
        }
        preferences.configProfilesJson = array.toString()
    }

    private fun defaultLocalName(fileName: String): String {
        val withoutExtension = when {
            fileName.endsWith(".yaml", ignoreCase = true) -> fileName.dropLast(5)
            fileName.endsWith(".yml", ignoreCase = true) -> fileName.dropLast(4)
            else -> fileName
        }.trim()

        return withoutExtension.ifEmpty { "本地配置" }
    }

    private fun normalizeLocalProfileNames() {
        val profiles = readProfiles()
        var changed = false

        for (index in profiles.indices) {
            val profile = profiles[index]
            if (profile.type != TYPE_LOCAL) continue

            val normalized = defaultLocalName(profile.name)
            if (normalized != profile.name) {
                profiles[index] = profile.copy(name = normalized)
                changed = true
            }
        }

        if (!changed) return
        writeProfiles(profiles)

        val active = profiles.firstOrNull { it.id == preferences.activeConfigId }
        if (active != null) {
            preferences.configFileName = active.name
        }
        QuickSettingsTileUpdater.request(context)
    }

    private fun parseProxyGroupOrder(content: String): List<String> = runCatching {
        val config = Yaml(SafeConstructor(LoaderOptions())).load<Any>(content) as? Map<*, *>
        (config?.get("proxy-groups") as? List<*>).orEmpty()
            .filterIsInstance<Map<*, *>>()
            .filter(::isRuntimeGroupEnabled)
            .mapNotNull { it["name"] as? String }
            .distinct()
    }.getOrDefault(emptyList())

    private fun migrateLegacyConfig() {
        configsDirectory.mkdirs()
        if (readProfiles().isNotEmpty()) return
        if (!legacyConfigFile.isFile || legacyConfigFile.length() <= 0) return

        val profile = ConfigProfile(
            id = UUID.randomUUID().toString(),
            name = preferences.configFileName ?: "config.yaml",
            type = TYPE_LOCAL,
            url = null,
            updatedAt = legacyConfigFile.lastModified().takeIf { it > 0 }
                ?: System.currentTimeMillis(),
        )
        writeAtomically(profileFile(profile.id), legacyConfigFile.readBytes())
        writeProfiles(listOf(profile))
        preferences.activeConfigId = profile.id
        preferences.configFileName = profile.name
        legacyConfigFile.delete()
    }

    companion object {
        private val storeLock = Any()
        const val TYPE_LOCAL = "local"
        const val TYPE_SUBSCRIPTION = "subscription"
        private const val DEFAULT_CONFIG_ASSET = "default-config.yaml"
        private const val MAX_CONFIG_BYTES = 8 * 1024 * 1024
        private val MIHOMO_KEY_REGEX = Regex(
            "(?m)^\\s*(proxies|proxy-providers|proxy-groups|rules|rule-providers|mixed-port|port|socks-port|mode|dns|tun)\\s*:",
        )
    }
}

internal fun removeProfileFiles(
    profile: File,
    subscriptionCache: File,
    runtime: File,
    runtimeProfile: File,
    removeRuntime: Boolean,
) {
    removeRuntimeFiles(runtime, runtimeProfile, removeRuntime)
    removeProfileFiles(profile, subscriptionCache)
}

private fun removeProfileFiles(profile: File, subscriptionCache: File) {
    for (file in listOf(profile, subscriptionCache)) {
        removeConfigFile(File(file.path + ".bak"))
        removeConfigFile(File(file.path + ".tmp"))
    }
    removeConfigFile(subscriptionCache)
    removeConfigFile(profile)
}

private fun removeRuntimeFiles(runtime: File, snapshot: File, removeRuntime: Boolean) {
    for (file in listOf(runtime, snapshot)) {
        removeConfigFile(File(file.path + ".bak"))
        removeConfigFile(File(file.path + ".tmp"))
    }
    if (removeRuntime) {
        removeConfigFile(runtime)
        removeConfigFile(snapshot)
    }
}

private fun removeConfigFile(file: File) {
    check(!file.exists() || file.delete()) { "无法删除配置文件：${file.name}" }
}
