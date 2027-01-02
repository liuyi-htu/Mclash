package com.liuyihtu.mclash

import org.yaml.snakeyaml.DumperOptions
import org.yaml.snakeyaml.LoaderOptions
import org.yaml.snakeyaml.Yaml
import org.yaml.snakeyaml.constructor.SafeConstructor
import java.io.File
import java.nio.file.Files
import java.security.MessageDigest

/**
 * Generic description of a companion shared library or auxiliary file required by a core.
 */
internal data class CoreDependency(
    val fileName: String,
    val label: String = fileName,
    val downloadUrl: String = "",
    val expectedSha256: String = "",
    val requiredForModes: Set<String> = emptySet(),
    val requiredForTunStacks: Set<String> = emptySet(),
    val requireSharedObject: Boolean = true,
    val require16kAlignment: Boolean = true,
) {
    init {
        require(isSafeFileName(fileName, allowReserved = false)) { "依赖文件名无效或为保留名称：$fileName" }
        val trimmedUrl = downloadUrl.trim()
        require(trimmedUrl.isEmpty() || trimmedUrl.startsWith("https://")) {
            "依赖组件下载地址必须使用 HTTPS：$fileName"
        }
        val trimmedSha = expectedSha256.trim()
        if (trimmedSha.isNotEmpty()) {
            CoreArchive.normalizeSha256(trimmedSha)
        }
        val normalizedModes = requiredForModes.map { it.lowercase() }.toSet()
        require(normalizedModes.all { it in CoreCapabilities.ALL_PROXY_MODES }) {
            "依赖组件关联的代理模式无效：$requiredForModes"
        }
        val normalizedStacks = requiredForTunStacks.map { it.lowercase() }.toSet()
        require(normalizedStacks.all { it in RootRuntimeConfig.TUN_STACKS }) {
            "依赖组件关联的 TUN 协议栈无效：$requiredForTunStacks"
        }
    }

    fun isRequiredFor(proxyMode: String, tunStack: String): Boolean {
        val mode = proxyMode.lowercase()
        val stack = tunStack.lowercase()
        val modeMatches = requiredForModes.isEmpty() || mode in requiredForModes
        val stackMatches = requiredForTunStacks.isEmpty() ||
            (mode == "tun" && stack in requiredForTunStacks)
        if (requiredForModes.isEmpty() && requiredForTunStacks.isEmpty()) {
            return true
        }
        if (requiredForTunStacks.isNotEmpty() && mode != "tun") {
            return false
        }
        return modeMatches && stackMatches
    }

    fun toMap(): Map<String, Any> = linkedMapOf(
        "fileName" to fileName,
        "label" to label.ifBlank { fileName },
        "downloadUrl" to downloadUrl.trim(),
        "expectedSha256" to expectedSha256.trim(),
        "requiredForModes" to requiredForModes.sorted(),
        "requiredForTunStacks" to requiredForTunStacks.sorted(),
        "requireSharedObject" to requireSharedObject,
        "require16kAlignment" to require16kAlignment,
    )

    companion object {
        val RESERVED_NAMES = setOf(
            "entry.json",
            "entry.yaml",
            "active",
            "previous",
            "selected_core",
            "previous_core",
            "registry",
            "descriptors",
            "verified",
            "download.bin",
            "core.exec",
            "runtime.yaml",
            "supervisor.sh",
            "ready",
            "stop",
        )

        internal fun isSafeFileName(raw: String, allowReserved: Boolean = true): Boolean {
            val name = raw.trim()
            if (name != raw) return false
            if (name.isEmpty() ||
                name == "." ||
                name == ".." ||
                name.contains("/") ||
                name.contains("\\") ||
                name.contains("\u0000") ||
                !name.matches(Regex("[A-Za-z0-9._-]+"))
            ) {
                return false
            }
            if (!allowReserved && name.lowercase() in RESERVED_NAMES) {
                return false
            }
            return true
        }

        fun fromMap(map: Map<*, *>): CoreDependency = CoreDependency(
            fileName = map["fileName"]?.toString()?.trim().orEmpty(),
            label = map["label"]?.toString()?.trim().orEmpty().ifEmpty {
                map["fileName"]?.toString()?.trim().orEmpty()
            },
            downloadUrl = map["downloadUrl"]?.toString()?.trim().orEmpty(),
            expectedSha256 = map["expectedSha256"]?.toString()?.trim().orEmpty(),
            requiredForModes = (map["requiredForModes"] as? Iterable<*>)
                ?.mapNotNull { it?.toString()?.trim()?.lowercase()?.takeIf(String::isNotEmpty) }
                ?.toSet()
                .orEmpty(),
            requiredForTunStacks = (map["requiredForTunStacks"] as? Iterable<*>)
                ?.mapNotNull { it?.toString()?.trim()?.lowercase()?.takeIf(String::isNotEmpty) }
                ?.toSet()
                .orEmpty(),
            requireSharedObject = map["requireSharedObject"] as? Boolean ?: true,
            require16kAlignment = map["require16kAlignment"] as? Boolean ?: true,
        )
    }
}

/**
 * Declared capabilities for a Mihomo CLI/YAML/API-compatible core.
 */
internal data class CoreCapabilities(
    val supportedProxyModes: Set<String> = ALL_PROXY_MODES,
    val supportedTunStacks: Set<String> = RootRuntimeConfig.TUN_STACKS,
    val supportsIpv6: Boolean = true,
    val supportsConfigTest: Boolean = true,
    val supportsVersionFlag: Boolean = true,
    val supportsControlApi: Boolean = true,
) {
    init {
        val normalizedModes = supportedProxyModes.map { it.lowercase() }.toSet()
        require(normalizedModes.isNotEmpty() && normalizedModes.all { it in ALL_PROXY_MODES }) {
            "支持的代理模式必须为 tproxy 或 tun"
        }
        val normalizedStacks = supportedTunStacks.map { it.lowercase() }.toSet()
        require(normalizedStacks.all { it in RootRuntimeConfig.TUN_STACKS }) {
            "支持的 TUN 协议栈包含无效项：$supportedTunStacks"
        }
        if ("tun" in normalizedModes) {
            require(normalizedStacks.isNotEmpty()) {
                "启用 TUN 模式时至少需要支持一种 TUN 协议栈"
            }
        }
    }

    fun toMap(): Map<String, Any> = linkedMapOf(
        "supportedProxyModes" to supportedProxyModes.sorted(),
        "supportedTunStacks" to supportedTunStacks.sorted(),
        "supportsIpv6" to supportsIpv6,
        "supportsConfigTest" to supportsConfigTest,
        "supportsVersionFlag" to supportsVersionFlag,
        "supportsControlApi" to supportsControlApi,
    )

    companion object {
        val ALL_PROXY_MODES = setOf("tproxy", "tun")

        /**
         * Conservative defaults for newly added custom cores so we never assume
         * unsupported modes, TUN stacks, IPv6, or control API support.
         */
        fun customDefault(): CoreCapabilities = CoreCapabilities(
            supportedProxyModes = setOf("tproxy"),
            supportedTunStacks = emptySet(),
            supportsIpv6 = false,
            supportsConfigTest = true,
            supportsVersionFlag = true,
            supportsControlApi = false,
        )

        fun fromMap(map: Map<*, *>?, conservative: Boolean = false): CoreCapabilities {
            val fallback = if (conservative) customDefault() else CoreCapabilities()
            if (map == null) return fallback
            val modes = (map["supportedProxyModes"] as? Iterable<*>)
                ?.mapNotNull { it?.toString()?.trim()?.lowercase()?.takeIf(String::isNotEmpty) }
                ?.toSet()
                ?.ifEmpty { fallback.supportedProxyModes }
                ?: fallback.supportedProxyModes
            val stacks = (map["supportedTunStacks"] as? Iterable<*>)
                ?.mapNotNull { it?.toString()?.trim()?.lowercase()?.takeIf(String::isNotEmpty) }
                ?.toSet()
                ?: (if ("tun" in modes) fallback.supportedTunStacks else emptySet())
            return CoreCapabilities(
                supportedProxyModes = modes,
                supportedTunStacks = stacks,
                supportsIpv6 = map["supportsIpv6"] as? Boolean ?: fallback.supportsIpv6,
                supportsConfigTest = map["supportsConfigTest"] as? Boolean ?: fallback.supportsConfigTest,
                supportsVersionFlag = map["supportsVersionFlag"] as? Boolean ?: fallback.supportsVersionFlag,
                supportsControlApi = map["supportsControlApi"] as? Boolean ?: fallback.supportsControlApi,
            )
        }
    }
}

/**
 * Runtime-observed capabilities from actual ELF inspection, CLI probing, and API checks.
 * Kept strictly separate from declared capabilities in CoreCapabilities.
 */
internal data class CoreVerifiedCapabilities(
    val checked: Boolean = false,
    val elfAbiOk: Boolean? = null,
    val versionFlagOk: Boolean? = null,
    val configTestOk: Boolean? = null,
    val controlApiOk: Boolean? = null,
    val detectedVersion: String = "",
    val detectedKind: String = "",
    val detectedPrerelease: Boolean? = null,
    val dependenciesOk: Map<String, Boolean> = emptyMap(),
    val binarySha256: String = "",
    val dependencySha256s: Map<String, String> = emptyMap(),
    val descriptorFingerprint: String = "",
    val environmentKey: String = "",
    val checkedAtMillis: Long = 0L,
    val notes: List<String> = emptyList(),
) {
    fun matches(
        expectedBinarySha256: String,
        expectedDependencySha256s: Map<String, String>,
        expectedDescriptorFingerprint: String,
        expectedEnvironmentKey: String,
    ): Boolean {
        if (!checked) return false
        if (binarySha256.isEmpty() || !binarySha256.equals(expectedBinarySha256, ignoreCase = true)) {
            return false
        }
        if (descriptorFingerprint.isEmpty() || descriptorFingerprint != expectedDescriptorFingerprint) {
            return false
        }
        if (environmentKey.isEmpty() || environmentKey != expectedEnvironmentKey) {
            return false
        }
        if (dependencySha256s.size != expectedDependencySha256s.size) {
            return false
        }
        return expectedDependencySha256s.all { (k, v) ->
            dependencySha256s[k]?.equals(v, ignoreCase = true) == true
        }
    }

    fun toMap(): Map<String, Any?> = linkedMapOf(
        "checked" to checked,
        "elfAbiOk" to elfAbiOk,
        "versionFlagOk" to versionFlagOk,
        "configTestOk" to configTestOk,
        "controlApiOk" to controlApiOk,
        "detectedVersion" to detectedVersion,
        "detectedKind" to detectedKind,
        "detectedPrerelease" to detectedPrerelease,
        "dependenciesOk" to dependenciesOk.toSortedMap(),
        "binarySha256" to binarySha256,
        "dependencySha256s" to dependencySha256s.toSortedMap(),
        "descriptorFingerprint" to descriptorFingerprint,
        "environmentKey" to environmentKey,
        "checkedAtMillis" to checkedAtMillis,
        "notes" to notes,
    )

    fun toSerializedString(): String {
        val dumper = Yaml(DumperOptions().apply {
            defaultFlowStyle = DumperOptions.FlowStyle.BLOCK
            isPrettyFlow = true
        })
        return dumper.dump(toMap())
    }

    companion object {
        fun parse(text: String): CoreVerifiedCapabilities {
            val loader = Yaml(SafeConstructor(LoaderOptions().apply {
                codePointLimit = 64 * 1024
                isAllowDuplicateKeys = false
            }))
            val map = loader.load<Any>(text) as? Map<*, *> ?: return CoreVerifiedCapabilities()
            return fromMap(map)
        }

        fun fromMap(map: Map<*, *>?): CoreVerifiedCapabilities {
            if (map == null) return CoreVerifiedCapabilities()
            fun readBoolMap(key: String): Map<String, Boolean> = (map[key] as? Map<*, *>)?.entries
                ?.mapNotNull { entry ->
                    val k = entry.key?.toString()?.takeIf(String::isNotEmpty) ?: return@mapNotNull null
                    k to (entry.value == true)
                }?.toMap().orEmpty()
            fun readStringMap(key: String): Map<String, String> = (map[key] as? Map<*, *>)?.entries
                ?.mapNotNull { entry ->
                    val k = entry.key?.toString()?.takeIf(String::isNotEmpty) ?: return@mapNotNull null
                    k to (entry.value?.toString().orEmpty())
                }?.toMap().orEmpty()
            val notes = (map["notes"] as? Iterable<*>)
                ?.mapNotNull { it?.toString()?.takeIf(String::isNotEmpty) }
                .orEmpty()
            return CoreVerifiedCapabilities(
                checked = map["checked"] as? Boolean ?: false,
                elfAbiOk = map["elfAbiOk"] as? Boolean,
                versionFlagOk = map["versionFlagOk"] as? Boolean,
                configTestOk = map["configTestOk"] as? Boolean,
                controlApiOk = map["controlApiOk"] as? Boolean,
                detectedVersion = map["detectedVersion"]?.toString().orEmpty(),
                detectedKind = map["detectedKind"]?.toString().orEmpty(),
                detectedPrerelease = map["detectedPrerelease"] as? Boolean,
                dependenciesOk = readBoolMap("dependenciesOk"),
                binarySha256 = map["binarySha256"]?.toString().orEmpty(),
                dependencySha256s = readStringMap("dependencySha256s"),
                descriptorFingerprint = map["descriptorFingerprint"]?.toString().orEmpty(),
                environmentKey = map["environmentKey"]?.toString().orEmpty(),
                checkedAtMillis = (map["checkedAtMillis"] as? Number)?.toLong() ?: 0L,
                notes = notes,
            )
        }
    }
}

/**
 * Unified declarative metadata for any Root-mode core compatible with Mihomo CLI/YAML/API.
 * Core lifecycle code never branches on specific core names such as "mihomo" or "mclash".
 */
internal data class CoreDescriptor(
    val id: String,
    val displayName: String = id,
    val executableName: String = defaultExecutableName(id),
    val bundled: Boolean = false,
    val versionRegex: String = "",
    val updateChannelUrl: String = "",
    val githubReleaseRepo: String = "",
    val releaseAssetTemplate: String = "",
    val includePrereleases: Boolean = false,
    val mirrorUrl: String = CoreUpdater.DEFAULT_MIRROR_URL,
    val useMirror: Boolean = true,
    val dependencies: List<CoreDependency> = emptyList(),
    val capabilities: CoreCapabilities = CoreCapabilities.customDefault(),
) {
    init {
        require(isSafeCoreId(id)) { "内核名称只能包含字母、数字、点、下划线和连字符" }
        require(CoreDependency.isSafeFileName(executableName, allowReserved = false)) {
            "可执行文件名无效或为保留名称：$executableName"
        }
        val trimmedUrl = updateChannelUrl.trim()
        require(trimmedUrl.isEmpty() || trimmedUrl.startsWith("https://")) { "内核下载地址必须使用 HTTPS" }
        val trimmedRepo = githubReleaseRepo.trim()
        require(trimmedRepo.isEmpty() || trimmedRepo.matches(Regex("[A-Za-z0-9._-]+/[A-Za-z0-9._-]+"))) {
            "GitHub 仓库格式必须为 owner/repo"
        }
        if (versionRegex.isNotBlank()) {
            runCatching { Regex(versionRegex) }
                .getOrElse { throw IllegalArgumentException("版本识别正则无效：${it.message}") }
        }
        val depNames = dependencies.map { it.fileName }
        require(depNames.size == depNames.toSet().size) { "依赖组件文件名不能重复" }
        require(executableName !in depNames) { "依赖组件文件名不能与内核可执行文件相同" }
    }

    fun resolvedGithubRepo(overrideUrl: String? = null): String? {
        val url = overrideUrl?.trim().orEmpty()
        if (url.isNotEmpty()) {
            return parseGithubRepoFromReleaseUrl(url)
        }
        if (githubReleaseRepo.isNotBlank()) return githubReleaseRepo.trim()
        return parseGithubRepoFromReleaseUrl(updateChannelUrl)
    }

    fun resolvedAssetName(version: String, abi: String): String? {
        if (releaseAssetTemplate.isBlank()) return null
        val arch = when (abi) {
            "arm64-v8a" -> "arm64-v8"
            "x86_64" -> "amd64"
            else -> abi
        }
        return releaseAssetTemplate
            .replace("{version}", version)
            .replace("{abi}", abi)
            .replace("{arch}", arch)
    }

    fun toMap(): Map<String, Any> = linkedMapOf(
        "id" to id,
        "displayName" to displayName.ifBlank { id },
        "executableName" to executableName,
        "bundled" to bundled,
        "versionRegex" to versionRegex,
        "updateChannelUrl" to updateChannelUrl,
        "githubReleaseRepo" to githubReleaseRepo,
        "releaseAssetTemplate" to releaseAssetTemplate,
        "includePrereleases" to includePrereleases,
        "mirrorUrl" to mirrorUrl,
        "useMirror" to useMirror,
        "dependencies" to dependencies.map { it.toMap() },
        "capabilities" to capabilities.toMap(),
    )

    /** Stable SHA-256 fingerprint of fields affecting runtime compatibility and probing. */
    fun fingerprint(): String {
        val relevant = linkedMapOf(
            "id" to id,
            "executableName" to executableName,
            "versionRegex" to versionRegex,
            "dependencies" to dependencies.map { it.toMap() },
            "capabilities" to capabilities.toMap(),
        )
        val dumper = Yaml(DumperOptions().apply {
            defaultFlowStyle = DumperOptions.FlowStyle.BLOCK
            isPrettyFlow = true
        })
        val bytes = dumper.dump(relevant).toByteArray(Charsets.UTF_8)
        return MessageDigest.getInstance("SHA-256").digest(bytes)
            .joinToString("") { "%02x".format(it.toInt() and 255) }
    }

    fun toSerializedString(): String {
        val dumper = Yaml(DumperOptions().apply {
            defaultFlowStyle = DumperOptions.FlowStyle.BLOCK
            isPrettyFlow = true
        })
        return dumper.dump(toMap())
    }

    companion object {
        const val BUNDLED_DEFAULT_ID = "mclash"
        const val DEFAULT_MIHOMO_REPO = "MetaCubeX/mihomo"
        const val DEFAULT_MIHOMO_ASSET_TEMPLATE = "mihomo-android-{arch}-{version}.gz"
        const val DEFAULT_MCLASH_REPO = "liuyi-htu/mclash-core"
        const val DEFAULT_MCLASH_ASSET_TEMPLATE = "mclash-android-{arch}-{version}.gz"

        fun defaultExecutableName(id: String): String = "lib${id.lowercase().replace(Regex("[^a-z0-9_]"), "_")}.so"

        fun isSafeCoreId(raw: String?): Boolean {
            val id = raw?.trim().orEmpty()
            return id.isNotEmpty() &&
                id == raw &&
                id != "." &&
                id != ".." &&
                !id.contains("/") &&
                !id.contains("\\") &&
                !id.contains("\u0000") &&
                id.matches(Regex("[A-Za-z0-9._-]+"))
        }

        fun parseGithubRepoFromReleaseUrl(url: String): String? {
            val trimmed = url.trim().removeSuffix("/")
            Regex("^https://github\\.com/([A-Za-z0-9._-]+/[A-Za-z0-9._-]+)/releases(?:/latest)?$")
                .matchEntire(trimmed)?.groupValues?.get(1)?.let { return it }
            Regex("^https://api\\.github\\.com/repos/([A-Za-z0-9._-]+/[A-Za-z0-9._-]+)/releases(?:/latest)?$")
                .matchEntire(trimmed)?.groupValues?.get(1)?.let { return it }
            return null
        }

        /** Built-in default core (Rust mclash) declared as ordinary descriptor data. */
        val BUNDLED_DEFAULT = CoreDescriptor(
            id = BUNDLED_DEFAULT_ID,
            displayName = "mclash",
            executableName = "libmclash.so",
            bundled = true,
            updateChannelUrl = "https://github.com/liuyi-htu/mclash-core/releases",
            githubReleaseRepo = DEFAULT_MCLASH_REPO,
            releaseAssetTemplate = DEFAULT_MCLASH_ASSET_TEMPLATE,
            includePrereleases = true,
            mirrorUrl = CoreUpdater.DEFAULT_MIRROR_URL,
            useMirror = true,
            dependencies = emptyList(),
            capabilities = CoreCapabilities(
                supportedProxyModes = setOf("tproxy", "tun"),
                supportedTunStacks = setOf("mips", "mixed", "system"),
                supportsIpv6 = true,
                supportsConfigTest = true,
                supportsVersionFlag = true,
                supportsControlApi = true,
            ),
        )

        /** Editable, downloadable preset for official Mihomo (not bundled in APK). */
        val MIHOMO_TEMPLATE = CoreDescriptor(
            id = "mihomo",
            displayName = "mihomo",
            executableName = "libmihomo.so",
            bundled = false,
            updateChannelUrl = "https://github.com/MetaCubeX/mihomo/releases/latest",
            githubReleaseRepo = DEFAULT_MIHOMO_REPO,
            releaseAssetTemplate = DEFAULT_MIHOMO_ASSET_TEMPLATE,
            includePrereleases = false,
            mirrorUrl = CoreUpdater.DEFAULT_MIRROR_URL,
            useMirror = true,
            dependencies = emptyList(),
            capabilities = CoreCapabilities(
                supportedProxyModes = setOf("tproxy", "tun"),
                supportedTunStacks = RootRuntimeConfig.TUN_STACKS,
                supportsIpv6 = true,
                supportsConfigTest = true,
                supportsVersionFlag = true,
                supportsControlApi = true,
            ),
        )

        /** Alias kept for compatibility with existing callers/tests. */
        val MCLASH_TEMPLATE = BUNDLED_DEFAULT

        fun builtInDescriptors(): List<CoreDescriptor> = listOf(BUNDLED_DEFAULT, MIHOMO_TEMPLATE)

        fun parse(text: String): CoreDescriptor {
            val loader = Yaml(SafeConstructor(LoaderOptions().apply {
                codePointLimit = 256 * 1024
                isAllowDuplicateKeys = false
            }))
            val parsed = loader.load<Any>(text) as? Map<*, *>
                ?: error("内核描述配置格式无效")
            return fromMap(parsed)
        }

        fun fromMap(map: Map<*, *>): CoreDescriptor {
            val id = map["id"]?.toString()?.trim().orEmpty()
            val bundled = map["bundled"] as? Boolean ?: (id == BUNDLED_DEFAULT_ID)
            val deps = (map["dependencies"] as? Iterable<*>)
                ?.mapNotNull { it as? Map<*, *> }
                ?.map(CoreDependency::fromMap)
                .orEmpty()
            return CoreDescriptor(
                id = id,
                displayName = map["displayName"]?.toString()?.trim().orEmpty().ifEmpty { id },
                executableName = map["executableName"]?.toString()?.trim().orEmpty()
                    .ifEmpty { defaultExecutableName(id) },
                bundled = bundled,
                versionRegex = map["versionRegex"]?.toString()?.trim().orEmpty(),
                updateChannelUrl = map["updateChannelUrl"]?.toString()?.trim().orEmpty(),
                githubReleaseRepo = map["githubReleaseRepo"]?.toString()?.trim().orEmpty(),
                releaseAssetTemplate = map["releaseAssetTemplate"]?.toString()?.trim().orEmpty(),
                includePrereleases = map["includePrereleases"] as? Boolean ?: false,
                mirrorUrl = map["mirrorUrl"]?.toString()?.trim().orEmpty()
                    .ifEmpty { CoreUpdater.DEFAULT_MIRROR_URL },
                useMirror = map["useMirror"] as? Boolean ?: true,
                dependencies = deps,
                capabilities = CoreCapabilities.fromMap(
                    map["capabilities"] as? Map<*, *>,
                    conservative = !bundled,
                ),
            )
        }
    }
}

/**
 * Runtime compatibility check result comparing a CoreDescriptor's declared AND verified
 * capabilities against current Root settings.
 */
internal data class CoreCompatibilityReport(
    val compatible: Boolean,
    val blockingIssues: List<String>,
    val warnings: List<String>,
    val missingDependencies: List<String>,
    val declaredCapabilities: CoreCapabilities = CoreCapabilities.customDefault(),
    val verifiedCapabilities: CoreVerifiedCapabilities = CoreVerifiedCapabilities(),
) {
    fun toMap(): Map<String, Any?> = linkedMapOf(
        "compatible" to compatible,
        "blockingIssues" to blockingIssues,
        "warnings" to warnings,
        "missingDependencies" to missingDependencies,
        "declaredCapabilities" to declaredCapabilities.toMap(),
        "verifiedCapabilities" to verifiedCapabilities.toMap(),
    )
}

internal object CoreCompatibility {
    fun evaluate(
        descriptor: CoreDescriptor,
        entryDir: File?,
        proxyMode: String,
        tunStack: String,
        ipv6Enabled: Boolean,
        requireDependencies: Boolean = true,
        verifiedCapabilities: CoreVerifiedCapabilities = CoreVerifiedCapabilities(),
    ): CoreCompatibilityReport {
        val blocking = mutableListOf<String>()
        val warnings = mutableListOf<String>()
        val missingDeps = mutableListOf<String>()
        val mode = proxyMode.lowercase()
        val stack = tunStack.lowercase()
        val caps = descriptor.capabilities

        if (mode !in caps.supportedProxyModes.map { it.lowercase() }) {
            blocking.add("内核「${descriptor.displayName}」未声明支持当前代理模式：${mode.uppercase()}")
        } else if (mode == "tun" && stack !in caps.supportedTunStacks.map { it.lowercase() }) {
            blocking.add("内核「${descriptor.displayName}」未声明支持当前 TUN 协议栈：$stack")
        }

        if (ipv6Enabled && !caps.supportsIpv6) {
            blocking.add("内核「${descriptor.displayName}」未声明支持 IPv6，请先关闭 IPv6 或切换其他内核")
        }

        if (requireDependencies) {
            for (dep in descriptor.dependencies) {
                if (!dep.isRequiredFor(mode, stack)) continue
                val file = entryDir?.let { File(it, dep.fileName) }
                if (file == null || Files.isSymbolicLink(file.toPath()) || !file.isFile || !file.canRead()) {
                    missingDeps.add(dep.fileName)
                    blocking.add("当前 ${mode.uppercase()}${if (mode == "tun") " ($stack)" else ""} 模式缺少配套组件「${dep.label}」（${dep.fileName}），请在「内核管理」中安装")
                } else if (verifiedCapabilities.dependenciesOk[dep.fileName] == false) {
                    missingDeps.add(dep.fileName)
                    blocking.add("配套组件「${dep.label}」（${dep.fileName}）未通过 ELF/ABI/对齐校验")
                }
            }
        }

        // Declared vs verified capability checks
        if (verifiedCapabilities.elfAbiOk == false) {
            blocking.add("内核可执行文件未通过 ELF/ABI 校验")
        }
        if (caps.supportsConfigTest && verifiedCapabilities.configTestOk == false) {
            blocking.add("声明支持 -t 配置校验，但实际校验执行失败")
        }
        if (!verifiedCapabilities.checked) {
            warnings.add("尚未完成实际能力探测（仅基于声明配置评估）")
        } else {
            if (caps.supportsVersionFlag && verifiedCapabilities.versionFlagOk == false) {
                warnings.add("声明支持 -v 版本检测，但实际探测未识别版本")
            }
            if (caps.supportsControlApi && verifiedCapabilities.controlApiOk == false) {
                warnings.add("声明兼容 Mihomo 控制 API，但实际 /version 探测失败")
            }
        }

        if (!caps.supportsConfigTest) {
            warnings.add("该内核未声明支持 -t 配置校验，启动前将跳过校验步骤")
        }
        if (!caps.supportsVersionFlag) {
            warnings.add("该内核未声明支持 -v 版本检测，可能无法校验更新版本")
        }
        if (!caps.supportsControlApi) {
            warnings.add("该内核未声明兼容 Mihomo 控制 API，实时版本读取、模式同步与网络刷新可能不可用")
        }
        verifiedCapabilities.notes.forEach { note ->
            if (note.isNotBlank() && note !in warnings) warnings.add(note)
        }

        return CoreCompatibilityReport(
            compatible = blocking.isEmpty(),
            blockingIssues = blocking,
            warnings = warnings,
            missingDependencies = missingDeps,
            declaredCapabilities = caps,
            verifiedCapabilities = verifiedCapabilities,
        )
    }
}
