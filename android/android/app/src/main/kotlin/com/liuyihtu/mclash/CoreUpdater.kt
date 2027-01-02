package com.liuyihtu.mclash

import android.content.Context
import android.os.Build
import org.json.JSONArray
import org.json.JSONObject
import org.yaml.snakeyaml.DumperOptions
import org.yaml.snakeyaml.LoaderOptions
import org.yaml.snakeyaml.Yaml
import org.yaml.snakeyaml.constructor.SafeConstructor
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.IOException
import java.net.HttpURLConnection
import java.net.Proxy
import java.net.URI
import java.net.URL
import java.nio.file.Files
import java.util.UUID
import java.util.concurrent.TimeUnit
import java.util.zip.GZIPInputStream

/**
 * Complete atomic snapshot covering selection pointers, registry entries,
 * previous rollback pointers, and verified capability caches.
 */
internal data class CoreSwitchSnapshot(
    val activeCoreId: String,
    val activeSelectionDir: String?,
    val activeRegistryEntry: String?,
    val targetCoreId: String = activeCoreId,
    val targetRegistryEntry: String? = activeRegistryEntry,
    val previousCoreId: String? = null,
    val previousSelectionDir: String? = null,
    val activeVerifiedYaml: String? = null,
    val targetVerifiedYaml: String? = null,
) {
    fun pinnedEntries(): Set<String> = buildSet {
        activeSelectionDir?.takeIf(String::isNotEmpty)?.let(::add)
        activeRegistryEntry?.takeIf(String::isNotEmpty)?.let(::add)
        targetRegistryEntry?.takeIf(String::isNotEmpty)?.let(::add)
        previousSelectionDir?.takeIf(String::isNotEmpty)?.let(::add)
    }
}

internal object CoreUpdater {
    const val DEFAULT_CORE_ID = CoreDescriptor.BUNDLED_DEFAULT_ID
    const val DEFAULT_DOWNLOAD_URL = "https://github.com/MetaCubeX/mihomo/releases/latest"
    const val DEFAULT_MIRROR_URL = "https://v6.gh-proxy.org/"
    private const val MAX_REDIRECTS = 5
    private val LEGACY_EXECUTABLES = listOf("libmihomo.so", "libmclash.so")
    private val ENTRY_DIR_REGEX = Regex("core-[a-f0-9-]{36}")

    private fun home(context: Context) = File(context.filesDir, "mihomo-root/core").apply { mkdirs() }
    private fun descriptorsDir(coreRoot: File) = File(coreRoot, "descriptors").apply { mkdirs() }
    private fun verifiedDir(coreRoot: File) = File(coreRoot, "verified").apply { mkdirs() }
    private fun descriptorFile(coreRoot: File, coreId: String) =
        File(descriptorsDir(coreRoot), "${safeCoreId(coreId)}.json")
    private fun verifiedFile(coreRoot: File, coreId: String) =
        File(verifiedDir(coreRoot), "${safeCoreId(coreId)}.yaml")
    private fun registryDir(coreRoot: File) = File(coreRoot, "registry").apply { mkdirs() }
    private fun registryFile(coreRoot: File, coreId: String) = File(registryDir(coreRoot), safeCoreId(coreId))
    private fun selectedCoreFile(coreRoot: File) = File(coreRoot, "selected_core")
    private fun previousCoreFile(coreRoot: File) = File(coreRoot, "previous_core")
    private fun selection(coreRoot: File) = File(coreRoot, "active")
    private fun previousSelection(coreRoot: File) = File(coreRoot, "previous")

    internal fun safeCoreId(raw: String?): String {
        val id = raw?.trim().orEmpty().ifEmpty { DEFAULT_CORE_ID }
        require(CoreDescriptor.isSafeCoreId(id)) { "内核名称只能包含字母、数字、点、下划线和连字符" }
        return id
    }

    private fun readEntryMeta(entryDir: File): Map<String, String> {
        for (name in listOf("entry.yaml", "entry.json")) {
            val file = File(entryDir, name)
            if (!file.isFile || Files.isSymbolicLink(file.toPath())) continue
            val parsed = runCatching {
                val loader = Yaml(SafeConstructor(LoaderOptions().apply {
                    codePointLimit = 32 * 1024
                    isAllowDuplicateKeys = false
                }))
                loader.load<Any>(file.readText()) as? Map<*, *>
            }.getOrNull() ?: continue
            return parsed.entries.mapNotNull { (k, v) ->
                val key = k?.toString()?.trim()?.takeIf(String::isNotEmpty) ?: return@mapNotNull null
                key to (v?.toString()?.trim().orEmpty())
            }.toMap()
        }
        return emptyMap()
    }

    private fun writeEntryMeta(
        entryDir: File, coreId: String, executableName: String, sha256: String = "",
        releaseAssetUrl: String? = null, releaseAssetSha256: String? = null,
    ) {
        val data = linkedMapOf<String, Any>(
            "coreId" to safeCoreId(coreId),
            "executableName" to executableName,
            "installedAtMillis" to System.currentTimeMillis(),
        )
        if (sha256.isNotBlank()) data["sha256"] = sha256
        if (releaseAssetUrl != null && releaseAssetSha256 != null) {
            data["releaseAssetUrl"] = releaseAssetUrl
            data["releaseAssetSha256"] = releaseAssetSha256
        }
        val dumper = Yaml(DumperOptions().apply {
            defaultFlowStyle = DumperOptions.FlowStyle.BLOCK
            isPrettyFlow = true
        })
        writeFileAtomically(File(entryDir, "entry.yaml"), dumper.dump(data).toByteArray(Charsets.UTF_8))
    }

    internal fun listDescriptorsInRoot(coreRoot: File): List<CoreDescriptor> {
        val byId = linkedMapOf<String, CoreDescriptor>()
        CoreDescriptor.builtInDescriptors().forEach { byId[it.id] = it }
        descriptorsDir(coreRoot).listFiles()?.sortedBy { it.name }?.forEach { file ->
            if (!file.isFile || Files.isSymbolicLink(file.toPath()) || !file.name.endsWith(".json")) return@forEach
            val parsed = runCatching { CoreDescriptor.parse(file.readText()) }.getOrNull()
                ?: return@forEach
            val expectedId = file.name.removeSuffix(".json")
            if (parsed.id != expectedId) return@forEach
            val normalized = if (parsed.id == DEFAULT_CORE_ID && !parsed.bundled) {
                parsed.copy(bundled = true)
            } else {
                parsed
            }
            byId[normalized.id] = normalized
        }
        // Keep legacy registry entries visible with conservative defaults if no descriptor exists.
        registryDir(coreRoot).listFiles()?.sortedBy { it.name }?.forEach { entry ->
            if (entry.isFile && !Files.isSymbolicLink(entry.toPath()) &&
                CoreDescriptor.isSafeCoreId(entry.name) && entry.name !in byId
            ) {
                val template = if (entry.name == CoreDescriptor.MCLASH_TEMPLATE.id) {
                    CoreDescriptor.MCLASH_TEMPLATE
                } else {
                    CoreDescriptor(id = entry.name)
                }
                byId[entry.name] = template
            }
        }
        return byId.values.toList()
    }

    fun listDescriptors(context: Context): List<CoreDescriptor> = listDescriptorsInRoot(home(context))

    fun descriptor(context: Context, coreId: String): CoreDescriptor =
        descriptorInRoot(home(context), coreId)

    internal fun descriptorInRoot(coreRoot: File, coreId: String): CoreDescriptor {
        val safe = safeCoreId(coreId)
        val file = descriptorFile(coreRoot, safe)
        if (file.isFile && !Files.isSymbolicLink(file.toPath())) {
            val parsed = CoreDescriptor.parse(file.readText())
            check(parsed.id == safe) { "内核描述文件 ID 不匹配：$safe" }
            return if (parsed.id == DEFAULT_CORE_ID && !parsed.bundled) {
                parsed.copy(bundled = true)
            } else {
                parsed
            }
        }
        CoreDescriptor.builtInDescriptors().firstOrNull { it.id == safe }?.let { return it }
        if (safe == CoreDescriptor.MCLASH_TEMPLATE.id) return CoreDescriptor.MCLASH_TEMPLATE
        return CoreDescriptor(id = safe)
    }

    @Synchronized
    internal fun saveDescriptorInRoot(coreRoot: File, descriptor: CoreDescriptor): CoreDescriptor {
        val normalized = if (descriptor.id == DEFAULT_CORE_ID) {
            descriptor.copy(bundled = true)
        } else {
            descriptor
        }
        val prevFingerprint = runCatching { descriptorInRoot(coreRoot, normalized.id).fingerprint() }.getOrNull()
        writeFileAtomically(
            descriptorFile(coreRoot, normalized.id),
            normalized.toSerializedString().toByteArray(Charsets.UTF_8),
        )
        // Invalidate cached probe results whenever runtime-relevant descriptor fields change.
        if (prevFingerprint != normalized.fingerprint()) {
            verifiedFile(coreRoot, normalized.id).takeIf { it.exists() }?.delete()
        }
        return normalized
    }

    @Synchronized
    fun saveDescriptor(context: Context, descriptor: CoreDescriptor): CoreDescriptor =
        saveDescriptorInRoot(home(context), descriptor)

    internal fun computeEnvironmentKey(
        proxyMode: String,
        tunStack: String,
        ipv6Enabled: Boolean,
        abi: String,
        configFile: File? = null,
    ): String {
        val cfgHash = configFile
            ?.takeIf { it.isFile && !Files.isSymbolicLink(it.toPath()) }
            ?.let { runCatching { CoreArchive.sha256(it) }.getOrNull() }
            .orEmpty()
        val stack = if (proxyMode.equals("tun", ignoreCase = true)) tunStack.lowercase() else "none"
        return "mode=${proxyMode.lowercase()}|stack=$stack|ipv6=$ipv6Enabled|abi=$abi|cfg=$cfgHash"
    }

    internal fun computeDependencySha256s(
        descriptor: CoreDescriptor,
        entryDir: File?,
    ): Map<String, String> {
        if (entryDir == null) return emptyMap()
        val result = linkedMapOf<String, String>()
        for (dep in descriptor.dependencies) {
            val file = runCatching { CoreArchive.resolveContainedFile(entryDir, dep.fileName) }.getOrNull()
            if (file != null && file.isFile && file.canRead() && !Files.isSymbolicLink(file.toPath())) {
                runCatching { CoreArchive.sha256(file) }.getOrNull()?.let { result[dep.fileName] = it }
            }
        }
        return result
    }

    internal fun loadVerifiedCapabilitiesInRoot(coreRoot: File, coreId: String): CoreVerifiedCapabilities {
        val file = verifiedFile(coreRoot, coreId)
        if (!file.isFile || Files.isSymbolicLink(file.toPath())) return CoreVerifiedCapabilities()
        return runCatching { CoreVerifiedCapabilities.parse(file.readText()) }
            .getOrDefault(CoreVerifiedCapabilities())
    }

    /**
     * Loads cached verified capabilities ONLY if the binary SHA-256, dependency SHA-256s,
     * descriptor fingerprint, and runtime test environment all match exactly.
     * When validating a staged candidate, pass [candidateBinary] and [candidateEntryDir]
     * so the old committed core's probe cache can never be reused for the candidate.
     */
    internal fun loadValidVerifiedCapabilitiesInRoot(
        coreRoot: File,
        coreId: String,
        bundledDir: File? = null,
        proxyMode: String,
        tunStack: String,
        ipv6Enabled: Boolean,
        abi: String,
        configFile: File? = null,
        candidateBinary: File? = null,
        candidateEntryDir: File? = null,
        expectedDescriptor: CoreDescriptor? = null,
    ): CoreVerifiedCapabilities {
        val cached = loadVerifiedCapabilitiesInRoot(coreRoot, coreId)
        if (!cached.checked) return cached
        val desc = expectedDescriptor ?: descriptorInRoot(coreRoot, coreId)
        val bin = candidateBinary ?: runCatching { binaryForInRoot(coreRoot, coreId, bundledDir) }.getOrNull()
            ?: return CoreVerifiedCapabilities()
        if (Files.isSymbolicLink(bin.toPath()) || !bin.isFile || !bin.canRead()) {
            return CoreVerifiedCapabilities()
        }
        val binSha = runCatching { CoreArchive.sha256(bin) }.getOrNull()
            ?: return CoreVerifiedCapabilities()
        val entryDir = if (candidateBinary != null) {
            candidateEntryDir ?: candidateBinary.parentFile
        } else {
            entryDirInRoot(coreRoot, coreId)
        }
        val depShas = computeDependencySha256s(desc, entryDir)
        val envKey = computeEnvironmentKey(proxyMode, tunStack, ipv6Enabled, abi, configFile)
        return if (cached.matches(binSha, depShas, desc.fingerprint(), envKey)) {
            cached
        } else {
            CoreVerifiedCapabilities()
        }
    }

    internal fun saveVerifiedCapabilitiesInRoot(
        coreRoot: File,
        coreId: String,
        capabilities: CoreVerifiedCapabilities,
    ) {
        writeFileAtomically(
            verifiedFile(coreRoot, coreId),
            capabilities.toSerializedString().toByteArray(Charsets.UTF_8),
        )
    }

    internal fun saveVerifiedCapabilities(context: Context, coreId: String, capabilities: CoreVerifiedCapabilities) =
        saveVerifiedCapabilitiesInRoot(home(context), coreId, capabilities)

    /**
     * Strictly resolves the installed entry directory for [coreId] from registry/<coreId>.
     * Never falls back to the global `active` pointer, so a bundled core can never borrow
     * another core's executable directory.
     */
    internal fun registeredEntry(coreRoot: File, coreId: String): String? {
        val safe = safeCoreId(coreId)
        val file = registryFile(coreRoot, safe)
        if (!file.isFile || Files.isSymbolicLink(file.toPath())) return null
        return file.readText().trim().takeIf { ENTRY_DIR_REGEX.matches(it) }
    }

    private fun readRegistryRaw(coreRoot: File, coreId: String): String? =
        registeredEntry(coreRoot, coreId)

    private fun findBinaryInEntry(entryDir: File, descriptor: CoreDescriptor): File? {
        if (!entryDir.isDirectory || Files.isSymbolicLink(entryDir.toPath())) return null
        val meta = readEntryMeta(entryDir)
        val metaCoreId = meta["coreId"]
        if (!metaCoreId.isNullOrEmpty() && metaCoreId != descriptor.id) {
            return null
        }
        val preferred = runCatching {
            CoreArchive.resolveContainedFile(entryDir, descriptor.executableName, allowNonExistent = true)
        }.getOrNull()
        if (preferred != null && preferred.isFile && preferred.canExecute()) {
            return preferred
        }
        val metaExec = meta["executableName"]
        val depNames = descriptor.dependencies.map { it.fileName }.toSet()
        if (!metaExec.isNullOrEmpty() &&
            CoreDependency.isSafeFileName(metaExec, allowReserved = false) &&
            metaExec !in depNames
        ) {
            val file = runCatching {
                CoreArchive.resolveContainedFile(entryDir, metaExec, allowNonExistent = true)
            }.getOrNull()
            if (file != null && file.isFile && file.canExecute()) return file
        }
        return null
    }

    internal fun entryDirInRoot(coreRoot: File, coreId: String): File? {
        val entry = registeredEntry(coreRoot, coreId) ?: return null
        val dir = File(coreRoot, entry)
        if (!dir.isDirectory || Files.isSymbolicLink(dir.toPath())) return null
        if (dir.canonicalFile.parentFile != coreRoot.canonicalFile) return null
        return dir
    }

    internal fun isInstalledInRoot(coreRoot: File, coreId: String, bundledDir: File? = null): Boolean {
        val safe = safeCoreId(coreId)
        val desc = descriptorInRoot(coreRoot, safe)
        val entryDir = entryDirInRoot(coreRoot, safe)
        if (entryDir != null && findBinaryInEntry(entryDir, desc) != null) return true
        if (desc.bundled) {
            val bundled = bundledDir?.let { File(it, desc.executableName) }
            return bundled == null || (!Files.isSymbolicLink(bundled.toPath()) && bundled.isFile && bundled.canExecute())
        }
        return false
    }

    fun isInstalled(context: Context, coreId: String): Boolean =
        isInstalledInRoot(home(context), coreId, File(context.applicationInfo.nativeLibraryDir))

    internal fun activeCoreInRoot(coreRoot: File, bundledDir: File? = null): String {
        val file = selectedCoreFile(coreRoot)
        val saved = if (file.isFile && !Files.isSymbolicLink(file.toPath())) file.readText().trim() else null
        return if (!saved.isNullOrEmpty() && CoreDescriptor.isSafeCoreId(saved) &&
            isInstalledInRoot(coreRoot, saved, bundledDir)
        ) {
            saved
        } else {
            DEFAULT_CORE_ID
        }
    }

    fun activeCore(context: Context): String =
        activeCoreInRoot(home(context), File(context.applicationInfo.nativeLibraryDir))

    fun activeDescriptor(context: Context): CoreDescriptor = descriptor(context, activeCore(context))

    fun installedCores(context: Context): List<String> {
        val root = home(context)
        val bundledDir = File(context.applicationInfo.nativeLibraryDir)
        return listDescriptorsInRoot(root)
            .filter { isInstalledInRoot(root, it.id, bundledDir) }
            .map { it.id }
    }

    fun knownExecutableNames(context: Context): Set<String> {
        val names = linkedSetOf<String>()
        names.addAll(LEGACY_EXECUTABLES)
        val root = home(context)
        listDescriptorsInRoot(root).forEach { desc ->
            if (CoreDependency.isSafeFileName(desc.executableName, allowReserved = false)) {
                names.add(desc.executableName)
            }
            entryDirInRoot(root, desc.id)?.let { dir ->
                findBinaryInEntry(dir, desc)?.name?.let(names::add)
            }
        }
        return names
    }

    fun installedDependencies(context: Context, coreId: String): Map<String, Boolean> {
        val root = home(context)
        val desc = descriptorInRoot(root, coreId)
        val entryDir = entryDirInRoot(root, coreId)
        return desc.dependencies.associate { dep ->
            val file = entryDir?.let { runCatching { CoreArchive.resolveContainedFile(it, dep.fileName) }.getOrNull() }
            dep.fileName to (file != null && file.isFile && file.canRead())
        }
    }

    fun snapshot(context: Context, targetCoreId: String? = null): CoreSwitchSnapshot =
        snapshotInRoot(home(context), targetCoreId, File(context.applicationInfo.nativeLibraryDir))

    internal fun snapshotInRoot(
        coreRoot: File,
        targetCoreId: String? = null,
        bundledDir: File? = null,
    ): CoreSwitchSnapshot {
        val activeId = activeCoreInRoot(coreRoot, bundledDir)
        val targetId = targetCoreId?.let(::safeCoreId) ?: activeId
        val prevCore = previousCoreFile(coreRoot)
            .takeIf { it.isFile && !Files.isSymbolicLink(it.toPath()) }
            ?.readText()?.trim()?.takeIf(CoreDescriptor::isSafeCoreId)
        val prevSel = previousSelection(coreRoot)
            .takeIf { it.isFile && !Files.isSymbolicLink(it.toPath()) }
            ?.readText()?.trim()?.takeIf { ENTRY_DIR_REGEX.matches(it) }
        val activeVerified = verifiedFile(coreRoot, activeId)
            .takeIf { it.isFile && !Files.isSymbolicLink(it.toPath()) }
            ?.readText()
        val targetVerified = verifiedFile(coreRoot, targetId)
            .takeIf { it.isFile && !Files.isSymbolicLink(it.toPath()) }
            ?.readText()
        return CoreSwitchSnapshot(
            activeCoreId = activeId,
            activeSelectionDir = selectionNameInRoot(coreRoot),
            activeRegistryEntry = readRegistryRaw(coreRoot, activeId),
            targetCoreId = targetId,
            targetRegistryEntry = readRegistryRaw(coreRoot, targetId),
            previousCoreId = prevCore,
            previousSelectionDir = prevSel,
            activeVerifiedYaml = activeVerified,
            targetVerifiedYaml = targetVerified,
        )
    }

    fun selectionName(context: Context): String? = selectionNameInRoot(home(context))

    private fun selectionNameInRoot(coreRoot: File): String? {
        val file = selection(coreRoot)
        if (!file.isFile || Files.isSymbolicLink(file.toPath())) return null
        return file.readText().trim().takeIf { ENTRY_DIR_REGEX.matches(it) }
    }

    internal fun isNewerVersion(current: String, latest: String): Boolean {
        val cmp = compareSemver(current, latest)
        return if (cmp != null) cmp < 0 else current != latest
    }

    /** Compares version strings ignoring an optional leading 'v' prefix (e.g. "v0.14.1" == "0.14.1"). */
    internal fun versionsEqual(a: String, b: String): Boolean {
        val na = a.trim().removePrefix("v").removePrefix("V")
        val nb = b.trim().removePrefix("v").removePrefix("V")
        return na.equals(nb, ignoreCase = true)
    }

    /** Release digest describes the downloaded archive, not the installed ELF. */
    internal fun previewAssetChanged(
        current: String, latest: String, prerelease: Boolean,
        remoteUrl: String, remoteDigest: String,
        installedUrl: String?, installedDigest: String?,
    ): Boolean {
        if (!prerelease || !versionsEqual(current, latest)) return false
        val normalized = CoreArchive.normalizeSha256(remoteDigest)
        return remoteUrl != installedUrl || normalized != installedDigest
    }

    private fun matchingReleaseAsset(release: JSONObject, desc: CoreDescriptor, abi: String): JSONObject {
        val expectedName = desc.resolvedAssetName(release.getString("tag_name"), abi)
            ?: error("无法生成 Release 资产文件名")
        val assets = release.getJSONArray("assets")
        val matches = (0 until assets.length()).map { assets.getJSONObject(it) }
            .filter { it.getString("name") == expectedName }
        require(matches.size == 1) { "Release 缺少匹配的资产：$expectedName" }
        return matches.single()
    }

    internal fun verifiedReleaseMetadata(root: File, coreId: String, bundledDir: File): Map<String, String> {
        val entry = entryDirInRoot(root, coreId) ?: return emptyMap()
        val meta = readEntryMeta(entry)
        val binary = runCatching { binaryForInRoot(root, coreId, bundledDir) }.getOrNull() ?: return emptyMap()
        val actualSha = runCatching { CoreArchive.sha256(binary) }.getOrNull() ?: return emptyMap()
        return if (meta["sha256"] == actualSha) meta else emptyMap()
    }

    internal fun normalizeMirror(mirrorUrl: String?): String {
        val trimmed = mirrorUrl?.trim().orEmpty()
        if (trimmed.isEmpty()) return DEFAULT_MIRROR_URL
        require(trimmed.startsWith("https://")) { "加速下载地址必须使用 HTTPS" }
        val uri = URI(trimmed)
        require(!uri.host.isNullOrBlank()) { "加速下载地址无效" }
        return if (trimmed.endsWith("/")) trimmed else "$trimmed/"
    }

    internal fun applyMirror(url: String, useMirror: Boolean, mirrorUrl: String?): String {
        require(url.startsWith("https://")) { "下载地址必须使用 HTTPS" }
        if (!useMirror) return url
        val mirror = normalizeMirror(mirrorUrl)
        return if (url.startsWith(mirror)) url else "$mirror$url"
    }

    fun pruneOldCores(context: Context, pinnedEntries: Set<String> = emptySet()) =
        pruneOldCores(home(context), pinnedEntries)

    internal fun pruneOldCores(coreRoot: File, pinnedEntries: Set<String> = emptySet()) {
        val keep = mutableSetOf<String>()
        keep.addAll(pinnedEntries.filter { ENTRY_DIR_REGEX.matches(it) })
        File(coreRoot, "active").takeIf { it.isFile && !Files.isSymbolicLink(it.toPath()) }
            ?.readText()?.trim()?.takeIf { ENTRY_DIR_REGEX.matches(it) }?.let(keep::add)
        File(coreRoot, "previous").takeIf { it.isFile && !Files.isSymbolicLink(it.toPath()) }
            ?.readText()?.trim()?.takeIf { ENTRY_DIR_REGEX.matches(it) }?.let(keep::add)
        File(coreRoot, "registry").takeIf { it.isDirectory }?.listFiles()?.forEach { entry ->
            if (entry.isFile && !Files.isSymbolicLink(entry.toPath())) {
                entry.readText().trim().takeIf { ENTRY_DIR_REGEX.matches(it) }?.let(keep::add)
            }
        }
        coreRoot.listFiles()?.forEach { entry ->
            if (entry.isDirectory && !Files.isSymbolicLink(entry.toPath()) &&
                entry.name.startsWith("core-") && entry.name !in keep
            ) {
                entry.deleteRecursively()
            }
        }
    }

    private fun writeOrDelete(file: File, value: String?) {
        if (value == null) {
            check(!file.exists() || file.delete()) { "无法清理状态文件：${file.name}" }
        } else {
            writeFileAtomically(file, value.toByteArray(Charsets.UTF_8))
        }
    }

    fun restoreSelection(context: Context, name: String?) = restoreSelectionInRoot(home(context), name)

    internal fun restoreSelectionInRoot(coreRoot: File, name: String?) {
        if (name != null) require(ENTRY_DIR_REGEX.matches(name)) { "无效的内核目录标识：$name" }
        writeOrDelete(selection(coreRoot), name)
    }

    fun restoreSnapshot(context: Context, snapshot: CoreSwitchSnapshot) =
        restoreSnapshotInRoot(home(context), snapshot)

    internal fun restoreSnapshotInRoot(coreRoot: File, snapshot: CoreSwitchSnapshot) {
        writeFileAtomically(
            selectedCoreFile(coreRoot),
            safeCoreId(snapshot.activeCoreId).toByteArray(Charsets.UTF_8),
        )
        restoreSelectionInRoot(coreRoot, snapshot.activeSelectionDir)
        writeOrDelete(registryFile(coreRoot, snapshot.activeCoreId), snapshot.activeRegistryEntry)
        writeOrDelete(verifiedFile(coreRoot, snapshot.activeCoreId), snapshot.activeVerifiedYaml)
        if (snapshot.targetCoreId != snapshot.activeCoreId) {
            writeOrDelete(registryFile(coreRoot, snapshot.targetCoreId), snapshot.targetRegistryEntry)
            writeOrDelete(verifiedFile(coreRoot, snapshot.targetCoreId), snapshot.targetVerifiedYaml)
        }
        writeOrDelete(previousCoreFile(coreRoot), snapshot.previousCoreId)
        writeOrDelete(previousSelection(coreRoot), snapshot.previousSelectionDir)
    }

    @Synchronized
    internal fun selectCoreInRoot(coreRoot: File, coreId: String, bundledDir: File? = null): String {
        val safe = safeCoreId(coreId)
        check(isInstalledInRoot(coreRoot, safe, bundledDir)) { "内核 $safe 尚未安装，请先在「内核管理」中下载" }
        val snap = snapshotInRoot(coreRoot, targetCoreId = safe, bundledDir = bundledDir)
        val previousId = snap.activeCoreId
        val previousDir = snap.activeSelectionDir
        val entry = registeredEntry(coreRoot, safe)
        try {
            writeFileAtomically(previousCoreFile(coreRoot), previousId.toByteArray(Charsets.UTF_8))
            writeOrDelete(previousSelection(coreRoot), previousDir)
            writeFileAtomically(selectedCoreFile(coreRoot), safe.toByteArray(Charsets.UTF_8))
            writeOrDelete(selection(coreRoot), entry)
            return safe
        } catch (failure: Throwable) {
            runCatching { restoreSnapshotInRoot(coreRoot, snap) }
            throw failure
        }
    }

    @Synchronized
    fun selectCore(context: Context, coreId: String): String =
        selectCoreInRoot(home(context), coreId, File(context.applicationInfo.nativeLibraryDir))

    /**
     * Testable atomic transaction for switching, updating, or installing dependencies.
     * Guarantees restoration of the complete [CoreSwitchSnapshot] (including registry entries,
     * active/selected_core, previous pointers, verified caches, and prior running state) on ANY
     * failure in BOTH running and stopped states — including partial write failures inside [applySwitch].
     */
    internal fun <T> executeSwitchWithRollback(
        snapshot: CoreSwitchSnapshot,
        resume: Boolean,
        validate: () -> Unit,
        pause: () -> Unit,
        applySwitch: () -> T,
        restart: () -> Unit,
        restore: (CoreSwitchSnapshot) -> Unit,
        onCommit: () -> Unit = {},
    ): T {
        validate()
        var paused = false
        var switched = false
        var result: T? = null
        try {
            if (resume) {
                pause()
                paused = true
            }
            result = applySwitch()
            switched = true
            if (resume) {
                restart()
                paused = false
            }
            onCommit()
            return result
        } catch (failure: Throwable) {
            if (switched) {
                runCatching { if (resume) pause() }
                var restoreError: Throwable? = null
                try {
                    restore(snapshot)
                } catch (err: Throwable) {
                    restoreError = err
                }
                if (resume) {
                    try {
                        restart()
                    } catch (restartFailure: Throwable) {
                        val extra = restoreError?.let { "；恢复状态异常：${it.message}" }.orEmpty()
                        throw IllegalStateException(
                            "操作失败（${failure.message}），已尝试恢复原内核与注册信息$extra，但恢复代理失败：${restartFailure.message}",
                            failure,
                        )
                    }
                    throw IllegalStateException("操作失败（${failure.message}），已恢复原内核并重新启动代理", failure)
                }
                if (restoreError != null) failure.addSuppressed(restoreError)
                throw failure
            } else {
                // Always restore snapshot on partial failure during applySwitch (even when stopped!).
                var restoreError: Throwable? = null
                try {
                    restore(snapshot)
                } catch (err: Throwable) {
                    restoreError = err
                }
                if (paused) {
                    runCatching { restart() }
                }
                if (restoreError != null) failure.addSuppressed(restoreError)
                throw failure
            }
        }
    }

    @Synchronized
    internal fun deleteCoreInRoot(coreRoot: File, coreId: String, bundledDir: File? = null) {
        val safe = safeCoreId(coreId)
        val desc = descriptorInRoot(coreRoot, safe)
        require(!desc.bundled) { "不能删除内置内核 ${desc.displayName}" }
        require(safe != activeCoreInRoot(coreRoot, bundledDir)) { "不能删除当前正在使用的内核" }
        registryFile(coreRoot, safe).takeIf { it.exists() }?.delete()
        descriptorFile(coreRoot, safe).takeIf { it.exists() }?.delete()
        verifiedFile(coreRoot, safe).takeIf { it.exists() }?.delete()
        runCatching { pruneOldCores(coreRoot) }
    }

    @Synchronized
    fun deleteCore(context: Context, coreId: String) {
        deleteCoreInRoot(home(context), coreId, File(context.applicationInfo.nativeLibraryDir))
        versionChecks(context).edit().remove(safeCoreId(coreId)).apply()
    }

    fun binary(context: Context): File = binaryFor(context, activeCore(context))

    fun binaryFor(context: Context, coreId: String): File =
        binaryForInRoot(home(context), coreId, File(context.applicationInfo.nativeLibraryDir))

    internal fun binaryForInRoot(coreRoot: File, coreId: String, bundledDir: File? = null): File {
        val safe = safeCoreId(coreId)
        val desc = descriptorInRoot(coreRoot, safe)
        val entryDir = entryDirInRoot(coreRoot, safe)
        val binary = if (entryDir != null) {
            findBinaryInEntry(entryDir, desc)
                ?: error("缺少可执行的内核文件：$safe")
        } else if (desc.bundled && bundledDir != null) {
            File(bundledDir, desc.executableName)
        } else {
            error("内核 $safe 尚未安装")
        }
        require(!Files.isSymbolicLink(binary.toPath())) { "拒绝执行符号链接内核文件：$safe" }
        require(binary.isFile && binary.canExecute()) { "缺少可执行的内核文件：$safe" }
        return binary
    }

    /**
     * Actually probes a core's ELF/ABI, dependencies, CLI flags (-v, -t), and (if running) control API.
     */
    fun probeCapabilities(
        context: Context,
        coreId: String,
        config: File? = null,
    ): CoreVerifiedCapabilities {
        val root = home(context)
        val bundledDir = File(context.applicationInfo.nativeLibraryDir)
        val settings = AppPreferences(context)
        val abi = Build.SUPPORTED_ABIS.firstOrNull().orEmpty()
        val expectedMachine = CoreArchive.expectedElfMachine(Build.SUPPORTED_ABIS.toList())
        val isActiveAndRunning = safeCoreId(coreId) == activeCoreInRoot(root, bundledDir) &&
            RootCoreProcess.probeRunning()
        val envKey = computeEnvironmentKey(
            proxyMode = settings.rootProxyMode,
            tunStack = settings.rootTunStack,
            ipv6Enabled = settings.rootIpv6,
            abi = abi,
            configFile = config,
        )
        return probeCapabilitiesInRoot(
            coreRoot = root,
            coreId = coreId,
            bundledDir = bundledDir,
            expectedMachine = expectedMachine,
            environmentKey = envKey,
            runConfigTest = if (config != null) { bin, desc ->
                runCatching { RootCoreProcess.validateWithBinary(context, config, bin, desc, skipCompatibilityGate = true) }.isSuccess
            } else null,
            runApiProbe = if (isActiveAndRunning) {
                { runCatching { controllerVersion(RootCoreProcess.runningConnection(context)) }.getOrNull() }
            } else null,
        )
    }

    internal fun probeCapabilitiesInRoot(
        coreRoot: File,
        coreId: String,
        bundledDir: File? = null,
        expectedMachine: Byte = CoreArchive.ELF_MACHINE_ARM64,
        environmentKey: String = "",
        useRootForVersion: Boolean = true,
        runConfigTest: ((File, CoreDescriptor) -> Boolean)? = null,
        runApiProbe: (() -> String?)? = null,
    ): CoreVerifiedCapabilities {
        val safe = safeCoreId(coreId)
        val desc = descriptorInRoot(coreRoot, safe)
        val notes = mutableListOf<String>()
        if (!isInstalledInRoot(coreRoot, safe, bundledDir)) {
            val result = CoreVerifiedCapabilities(
                checked = true,
                descriptorFingerprint = desc.fingerprint(),
                environmentKey = environmentKey,
                checkedAtMillis = System.currentTimeMillis(),
                notes = listOf("内核尚未安装"),
            )
            saveVerifiedCapabilitiesInRoot(coreRoot, safe, result)
            return result
        }
        val bin = runCatching { binaryForInRoot(coreRoot, safe, bundledDir) }.getOrNull()
        if (bin == null) {
            val result = CoreVerifiedCapabilities(
                checked = true,
                elfAbiOk = false,
                descriptorFingerprint = desc.fingerprint(),
                environmentKey = environmentKey,
                checkedAtMillis = System.currentTimeMillis(),
                notes = listOf("未找到可执行内核文件"),
            )
            saveVerifiedCapabilitiesInRoot(coreRoot, safe, result)
            return result
        }
        val binarySha = runCatching { CoreArchive.sha256(bin) }.getOrDefault("")
        val elfOk = runCatching {
            CoreArchive.verifyElf(bin, expectedMachine = expectedMachine, label = desc.displayName)
        }.onFailure { notes.add(it.message ?: "ELF/ABI 校验失败") }.isSuccess

        val entryDir = entryDirInRoot(coreRoot, safe)
        val depsOk = linkedMapOf<String, Boolean>()
        val depShas = linkedMapOf<String, String>()
        for (dep in desc.dependencies) {
            val file = entryDir?.let { runCatching { CoreArchive.resolveContainedFile(it, dep.fileName) }.getOrNull() }
            if (file == null || !file.isFile || !file.canRead()) {
                depsOk[dep.fileName] = false
                continue
            }
            runCatching { CoreArchive.sha256(file) }.getOrNull()?.let { depShas[dep.fileName] = it }
            val ok = runCatching {
                CoreArchive.verifyElf(
                    file,
                    expectedMachine = expectedMachine,
                    requireSharedObject = dep.requireSharedObject,
                    require16kAlignment = dep.require16kAlignment,
                    label = dep.label,
                )
            }.onFailure { notes.add("${dep.label} 校验失败：${it.message}") }.isSuccess
            depsOk[dep.fileName] = ok
        }

        var versionFlagOk: Boolean? = null
        var detectedVersion = ""
        var detectedKind = ""
        if (desc.capabilities.supportsVersionFlag) {
            val verResult = runCatching { runVersionCommand(bin, useRoot = useRootForVersion) }
            val raw = verResult.getOrNull()
            if (raw != null) {
                val parsedVer = runCatching { CoreArchive.version(raw, desc.versionRegex) }.getOrNull()
                if (parsedVer != null) {
                    versionFlagOk = true
                    detectedVersion = parsedVer
                    detectedKind = CoreArchive.detectKind(raw, fallback = desc.id)
                } else {
                    versionFlagOk = false
                    notes.add("执行 -v 未能解析出版本号")
                }
            } else {
                versionFlagOk = false
                notes.add(verResult.exceptionOrNull()?.message ?: "执行 -v 失败")
            }
        }

        val configTestOk: Boolean? = if (desc.capabilities.supportsConfigTest && runConfigTest != null) {
            runConfigTest(bin, desc).also { ok ->
                if (!ok) notes.add("实际执行 -t 配置校验失败")
            }
        } else {
            null
        }

        var controlApiOk: Boolean? = null
        if (desc.capabilities.supportsControlApi && runApiProbe != null) {
            val apiVer = runApiProbe()
            controlApiOk = apiVer != null
            if (apiVer != null && detectedVersion.isEmpty()) {
                detectedVersion = apiVer
            } else if (apiVer == null) {
                notes.add("运行中 /version 控制 API 探测失败")
            }
        }

        val previousVerified = loadVerifiedCapabilitiesInRoot(coreRoot, safe)
        val preservedPrerelease = previousVerified.takeIf {
            it.binarySha256.isNotEmpty() && it.binarySha256.equals(binarySha, ignoreCase = true)
        }?.detectedPrerelease
        val verified = CoreVerifiedCapabilities(
            checked = true,
            elfAbiOk = elfOk,
            versionFlagOk = versionFlagOk,
            configTestOk = configTestOk,
            controlApiOk = controlApiOk,
            detectedVersion = detectedVersion,
            detectedKind = detectedKind,
            detectedPrerelease = preservedPrerelease,
            dependenciesOk = depsOk,
            binarySha256 = binarySha,
            dependencySha256s = depShas,
            descriptorFingerprint = desc.fingerprint(),
            environmentKey = environmentKey,
            checkedAtMillis = System.currentTimeMillis(),
            notes = notes,
        )
        saveVerifiedCapabilitiesInRoot(coreRoot, safe, verified)
        return verified
    }

    fun checkCompatibility(context: Context, coreId: String): CoreCompatibilityReport {
        val settings = AppPreferences(context)
        val root = home(context)
        val bundledDir = File(context.applicationInfo.nativeLibraryDir)
        val abi = Build.SUPPORTED_ABIS.firstOrNull().orEmpty()
        val configFile = ConfigStore(context).configFile.takeIf { it.isFile }
        val desc = descriptorInRoot(root, coreId)
        val entryDir = entryDirInRoot(root, coreId)
        val verified = loadValidVerifiedCapabilitiesInRoot(
            coreRoot = root,
            coreId = coreId,
            bundledDir = bundledDir,
            proxyMode = settings.rootProxyMode,
            tunStack = settings.rootTunStack,
            ipv6Enabled = settings.rootIpv6,
            abi = abi,
            configFile = configFile,
        )
        return CoreCompatibility.evaluate(
            descriptor = desc,
            entryDir = entryDir,
            proxyMode = settings.rootProxyMode,
            tunStack = settings.rootTunStack,
            ipv6Enabled = settings.rootIpv6,
            requireDependencies = isInstalled(context, coreId),
            verifiedCapabilities = verified,
        )
    }

    fun describeAll(context: Context): List<Map<String, Any?>> {
        val root = home(context)
        val bundledDir = File(context.applicationInfo.nativeLibraryDir)
        val active = activeCoreInRoot(root, bundledDir)
        val settings = AppPreferences(context)
        val abi = Build.SUPPORTED_ABIS.firstOrNull().orEmpty()
        val configFile = ConfigStore(context).configFile.takeIf { it.isFile }
        val running = RootCoreProcess.probeRunning()
        return listDescriptorsInRoot(root).map { desc ->
            val installed = isInstalledInRoot(root, desc.id, bundledDir)
            val entryDir = entryDirInRoot(root, desc.id)
            val verified = loadValidVerifiedCapabilitiesInRoot(
                coreRoot = root,
                coreId = desc.id,
                bundledDir = bundledDir,
                proxyMode = settings.rootProxyMode,
                tunStack = settings.rootTunStack,
                ipv6Enabled = settings.rootIpv6,
                abi = abi,
                configFile = configFile,
            )
            val rawVerified = loadVerifiedCapabilitiesInRoot(root, desc.id)
            val versionCheck = lastVersionCheck(context, desc)
            val binarySha = if (installed && (rawVerified.checked || versionCheck != null)) {
                runCatching { CoreArchive.sha256(binaryForInRoot(root, desc.id, bundledDir)) }.getOrNull()
            } else null
            val lastProbe = rawVerified.takeIf {
                it.checked && it.descriptorFingerprint == desc.fingerprint() &&
                    (!installed || binarySha != null && it.binarySha256.equals(binarySha, ignoreCase = true))
            }
            val displayedProbe = if (verified.checked) verified else lastProbe ?: verified
            val compatibility = CoreCompatibility.evaluate(
                descriptor = desc,
                entryDir = entryDir,
                proxyMode = settings.rootProxyMode,
                tunStack = settings.rootTunStack,
                ipv6Enabled = settings.rootIpv6,
                requireDependencies = installed,
                verifiedCapabilities = verified,
            )
            val depStatus = desc.dependencies.associate { dep ->
                val f = entryDir?.let { runCatching { CoreArchive.resolveContainedFile(it, dep.fileName) }.getOrNull() }
                dep.fileName to (f != null && f.isFile && f.canRead())
            }
            val currentVer = if (!installed) {
                "未安装"
            } else {
                versionCheck?.takeIf { binarySha != null && it.optString("binarySha") == binarySha }
                    ?.optString("current")?.takeIf(String::isNotEmpty)
                    ?: displayedProbe.detectedVersion.takeIf(String::isNotEmpty)
                    ?: runCatching {
                    currentVersion(context, desc, running = running, isActive = desc.id == active)
                }.getOrDefault("版本未知")
            }
            desc.toMap() + mapOf(
                "installed" to installed,
                "active" to (desc.id == active),
                "currentVersion" to currentVer,
                "installedDependencies" to depStatus,
                "verifiedCapabilities" to displayedProbe.toMap(),
                "latestCheckedVersion" to versionCheck?.optString("latest"),
                "compatibility" to compatibility.toMap(),
            )
        }
    }

    private fun versionChecks(context: Context) =
        context.getSharedPreferences("core_version_checks", Context.MODE_PRIVATE)

    private fun lastVersionCheck(context: Context, descriptor: CoreDescriptor): JSONObject? =
        runCatching {
            val json = versionChecks(context).getString(descriptor.id, null) ?: return null
            JSONObject(json).takeIf { it.optString("descriptor") == descriptor.fingerprint() }
        }.getOrNull()

    fun rememberVersionCheck(context: Context, coreId: String, info: Map<String, Any>) {
        val desc = descriptor(context, coreId)
        val latest = info["latestVersion"] as? String ?: return
        val binarySha = runCatching { CoreArchive.sha256(binaryFor(context, desc.id)) }.getOrNull()
        val result = JSONObject()
            .put("descriptor", desc.fingerprint())
            .put("binarySha", binarySha)
            .put("current", info["currentVersion"])
            .put("latest", latest)
        check(versionChecks(context).edit().putString(desc.id, result.toString()).commit()) {
            "无法保存版本检测结果"
        }
    }

    private fun currentVersion(
        context: Context,
        descriptor: CoreDescriptor,
        running: Boolean = RootCoreProcess.probeRunning(),
        isActive: Boolean = descriptor.id == activeCore(context),
    ): String {
        if (!isInstalled(context, descriptor.id)) return "未安装"
        if (isActive && running && descriptor.capabilities.supportsControlApi) {
            val apiVersion = runCatching { controllerVersion(RootCoreProcess.runningConnection(context)) }.getOrNull()
            if (apiVersion != null) return apiVersion
        }
        if (!descriptor.capabilities.supportsVersionFlag) return "不支持 -v 检测"
        return binaryVersion(binaryFor(context, descriptor.id), descriptor.versionRegex)
    }

    internal const val VERSION_PROBE_TIMEOUT_SECONDS = 5L
    internal const val VERSION_OUTPUT_MAX_BYTES = 64 * 1024

    /**
     * Executes `<bin> -v` with strict timeout, exit-code validation, bounded output,
     * and forced cleanup on hang/failure so custom cores can never freeze the app.
     */
    internal fun runVersionCommand(
        bin: File,
        timeoutSeconds: Long = VERSION_PROBE_TIMEOUT_SECONDS,
        useRoot: Boolean = true,
        outputLimitBytes: Int = VERSION_OUTPUT_MAX_BYTES,
    ): String {
        if (useRoot) {
            val rootResult = runCatching {
                RootShell.run(
                    "timeout -s KILL $timeoutSeconds ${RootShell.quote(bin.absolutePath)} -v",
                    timeoutSeconds + 2,
                )
            }
            if (rootResult.isSuccess) {
                val out = rootResult.getOrThrow()
                return if (out.length > outputLimitBytes) out.substring(0, outputLimitBytes) else out
            }
        }
        val tmpLog = File.createTempFile("core-ver-", ".log")
        var process: Process? = null
        try {
            process = ProcessBuilder(bin.absolutePath, "-v")
                .redirectErrorStream(true)
                .redirectOutput(tmpLog)
                .start()
            val finished = process.waitFor(timeoutSeconds, TimeUnit.SECONDS)
            if (!finished) {
                ProcessCleanup.terminate(process, gracefulSeconds = 0)
                throw IllegalStateException("执行 -v 超时（>${timeoutSeconds}s），已终止异常进程")
            }
            val code = process.exitValue()
            val output = readBoundedText(tmpLog, outputLimitBytes)
            check(code == 0) {
                "执行 -v 失败（退出码 $code）：${output.trim().take(240)}"
            }
            return output
        } finally {
            process?.let { child ->
                if (child.isAlive) {
                    runCatching { ProcessCleanup.terminate(child, gracefulSeconds = 0) }
                }
            }
            tmpLog.delete()
        }
    }

    private fun readBoundedText(file: File, maxBytes: Int): String {
        if (!file.isFile) return ""
        val buf = ByteArrayOutputStream()
        file.inputStream().use { input ->
            val chunk = ByteArray(4096)
            var remaining = maxBytes
            while (remaining > 0) {
                val read = input.read(chunk, 0, minOf(chunk.size, remaining))
                if (read < 0) break
                buf.write(chunk, 0, read)
                remaining -= read
            }
        }
        return buf.toString("UTF-8")
    }

    private fun binaryVersionRaw(bin: File): String = runVersionCommand(bin, useRoot = true)

    private fun binaryVersion(bin: File, versionRegex: String): String =
        CoreArchive.version(binaryVersionRaw(bin), versionRegex)

    private fun validateHttpsUrl(raw: String, label: String): String {
        val trimmed = raw.trim()
        require(trimmed.startsWith("https://")) { "请填写有效的 HTTPS $label" }
        val uri = URI(trimmed)
        require(uri.scheme.equals("https", ignoreCase = true) && !uri.host.isNullOrBlank()) { "$label 无效" }
        return trimmed
    }

    private fun downloadAndVerifyDependency(
        dependency: CoreDependency,
        url: String,
        target: File,
        expectedSha256: String?,
        expectedMachine: Byte,
        useMirror: Boolean,
        mirrorUrl: String?,
    ): Boolean {
        val trimmed = validateHttpsUrl(url, "组件下载地址：${dependency.label}")
        val digestRaw = expectedSha256?.trim()?.takeIf(String::isNotEmpty)
            ?: dependency.expectedSha256.trim().takeIf(String::isNotEmpty)
        val normalizedDigest = digestRaw?.let(CoreArchive::normalizeSha256)
        val tmp = File(target.parentFile, "dep-${UUID.randomUUID()}.tmp")
        val extracted = File(target.parentFile, "dep-ext-${UUID.randomUUID()}.tmp")
        try {
            request(trimmed, useMirror, mirrorUrl) { connection ->
                connection.inputStream.use { input -> tmp.outputStream().use { CoreArchive.copyLimited(input, it) } }
            }
            if (normalizedDigest != null) {
                CoreArchive.verifySha256(tmp, normalizedDigest)
            }
            if (CoreArchive.isGzip(tmp)) {
                GZIPInputStream(tmp.inputStream()).use { input ->
                    extracted.outputStream().use { CoreArchive.copyLimited(input, it) }
                }
            } else {
                tmp.copyTo(extracted, overwrite = true)
            }
            CoreArchive.verifyElf(
                extracted,
                expectedMachine = expectedMachine,
                requireSharedObject = dependency.requireSharedObject,
                require16kAlignment = dependency.require16kAlignment,
                label = dependency.label,
            )
            check(extracted.setReadable(true, false) && extracted.setExecutable(true, false)) {
                "无法设置组件权限：${dependency.label}"
            }
            if (!extracted.renameTo(target)) {
                extracted.copyTo(target, overwrite = true)
                extracted.delete()
            }
            return normalizedDigest != null
        } finally {
            tmp.delete()
            extracted.delete()
        }
    }

    @Synchronized
    fun installDependency(
        context: Context,
        coreId: String,
        fileName: String,
        downloadUrl: String,
        expectedSha256: String? = null,
        useMirror: Boolean = true,
        mirrorUrl: String? = null,
        config: File? = null,
        beforeSwitch: () -> Unit = {},
        deferPrune: Boolean = false,
    ): Map<String, Any> {
        requireProxyStable()
        val expectedMachine = CoreArchive.expectedElfMachine(Build.SUPPORTED_ABIS.toList())
        val root = home(context)
        val safe = safeCoreId(coreId)
        val desc = descriptorInRoot(root, safe)
        require(CoreDependency.isSafeFileName(fileName, allowReserved = false)) { "依赖文件名无效：$fileName" }
        val dep = desc.dependencies.firstOrNull { it.fileName == fileName }
            ?: error("内核 ${desc.displayName} 未声明依赖组件：$fileName")
        check(isInstalled(context, safe)) { "请先安装 ${desc.displayName} 内核，再安装 ${dep.label}" }
        val isActive = safe == activeCore(context)
        val oldBin = binaryFor(context, safe)
        val oldEntryDir = entryDirInRoot(root, safe)
        val directory = File(root, "core-${UUID.randomUUID()}").apply { check(mkdir()) }
        var activated = false
        try {
            val newBin = CoreArchive.resolveContainedFile(directory, desc.executableName)
            oldBin.copyTo(newBin, overwrite = true)
            check(newBin.setExecutable(true, true)) { "无法设置内核执行权限" }
            // Preserve all existing non-symlink dependencies.
            desc.dependencies.forEach { existing ->
                if (existing.fileName == dep.fileName) return@forEach
                val src = oldEntryDir?.let { runCatching { CoreArchive.resolveContainedFile(it, existing.fileName) }.getOrNull() }
                    ?: return@forEach
                if (src.isFile) {
                    val dst = CoreArchive.resolveContainedFile(directory, existing.fileName)
                    src.copyTo(dst, overwrite = true)
                    dst.setReadable(true, false)
                    dst.setExecutable(true, false)
                }
            }
            val targetDep = CoreArchive.resolveContainedFile(directory, dep.fileName)
            val shaVerified = downloadAndVerifyDependency(
                dep,
                downloadUrl,
                targetDep,
                expectedSha256,
                expectedMachine,
                useMirror,
                mirrorUrl,
            )
            val oldMeta = verifiedReleaseMetadata(root, safe, File(context.applicationInfo.nativeLibraryDir))
            writeEntryMeta(directory, safe, desc.executableName, CoreArchive.sha256(newBin),
                oldMeta["releaseAssetUrl"], oldMeta["releaseAssetSha256"])
            if (config != null) {
                RootCoreProcess.validateWithBinary(context, config, newBin, desc, useVerifiedCache = false)
            }
            if (isActive) beforeSwitch()
            commitEntry(root, safe, directory.name, isActive)
            activated = true
            // Clear previous capability cache before writing the fresh entry's probe result.
            verifiedFile(root, safe).takeIf { it.exists() }?.delete()
            if (!deferPrune) runCatching { pruneOldCores(root) }
            val installedDeps = desc.dependencies.associate { item ->
                val f = CoreArchive.resolveContainedFile(directory, item.fileName)
                item.fileName to (f.isFile && f.canRead())
            }
            val version = if (desc.capabilities.supportsVersionFlag) {
                runCatching { binaryVersion(newBin, desc.versionRegex) }.getOrDefault("版本未知")
            } else "不支持 -v 检测"
            return mapOf(
                "version" to version,
                "dependency" to dep.fileName,
                "dependencySha256" to CoreArchive.sha256(targetDep),
                "sha256Verified" to shaVerified,
                "installedDependencies" to installedDeps,
                "updated" to true,
                "active" to isActive,
            )
        } finally {
            if (!activated) directory.deleteRecursively()
        }
    }

    internal fun commitEntry(coreRoot: File, coreId: String, entryDirName: String, isActive: Boolean) {
        require(ENTRY_DIR_REGEX.matches(entryDirName)) { "无效的内核目录标识：$entryDirName" }
        val prevRegistry = readRegistryRaw(coreRoot, coreId)
        val prevActive = selectionNameInRoot(coreRoot)
        val prevSelectionBackup = previousSelection(coreRoot)
            .takeIf { it.isFile && !Files.isSymbolicLink(it.toPath()) }
            ?.readText()?.trim()?.takeIf { ENTRY_DIR_REGEX.matches(it) }
        try {
            writeFileAtomically(registryFile(coreRoot, coreId), entryDirName.toByteArray(Charsets.UTF_8))
            if (isActive) {
                writeOrDelete(previousSelection(coreRoot), prevActive)
                writeFileAtomically(selection(coreRoot), entryDirName.toByteArray(Charsets.UTF_8))
            }
        } catch (failure: Throwable) {
            runCatching { writeOrDelete(registryFile(coreRoot, coreId), prevRegistry) }
            if (isActive) {
                runCatching { writeOrDelete(previousSelection(coreRoot), prevSelectionBackup) }
                runCatching { writeOrDelete(selection(coreRoot), prevActive) }
            }
            throw failure
        }
    }

    @Synchronized
    fun update(
        context: Context,
        config: File?,
        coreId: String = DEFAULT_CORE_ID,
        downloadUrl: String? = null,
        useMirror: Boolean = true,
        mirrorUrl: String? = null,
        expectedSha256: String? = null,
        dependencyUpdates: Map<String, Map<String, String>> = emptyMap(),
        beforeSwitch: () -> Unit,
        deferPrune: Boolean = false,
    ): Map<String, Any> {
        requireProxyStable()
        val expectedMachine = CoreArchive.expectedElfMachine(Build.SUPPORTED_ABIS.toList())
        val abi = if (expectedMachine == CoreArchive.ELF_MACHINE_ARM64) "arm64-v8a" else "x86_64"
        val root = home(context)
        val safe = safeCoreId(coreId)
        val desc = descriptorInRoot(root, safe)
        val isActive = safe == activeCore(context)
        val requestedUrl = downloadUrl?.trim().orEmpty().ifEmpty { desc.updateChannelUrl.trim() }
        val repo = desc.resolvedGithubRepo(requestedUrl)
        val current = runCatching { currentVersion(context, desc) }.getOrDefault("未安装")

        val assetUrl: String
        val releaseVersion: String?
        val releaseIsPrerelease: Boolean?
        val normalizedDigest: String?
        val expectedSize: Long
        if (repo != null && desc.releaseAssetTemplate.isNotBlank()) {
            val release = latestRelease(repo, desc, abi, useMirror, mirrorUrl)
            releaseVersion = release.getString("tag_name")
            releaseIsPrerelease = release.optBoolean("prerelease", false)
            val samePreview = releaseIsPrerelease && versionsEqual(current, releaseVersion)
            val previewChanged = if (samePreview) {
                val asset = matchingReleaseAsset(release, desc, abi)
                val oldMeta = verifiedReleaseMetadata(root, safe, File(context.applicationInfo.nativeLibraryDir))
                previewAssetChanged(
                    current, releaseVersion, releaseIsPrerelease,
                    asset.getString("browser_download_url"), asset.getString("digest"),
                    oldMeta["releaseAssetUrl"], oldMeta["releaseAssetSha256"],
                )
            } else false
            if (current != "未安装" && current != "版本未知" && current != "不支持 -v 检测" &&
                !isNewerVersion(current, releaseVersion) && !previewChanged
            ) {
                val sameVersion = versionsEqual(current, releaseVersion)
                if (sameVersion) {
                    recordDetectedPrerelease(
                        root = root,
                        coreId = safe,
                        bundledDir = File(context.applicationInfo.nativeLibraryDir),
                        isPrerelease = releaseIsPrerelease,
                    )
                }
                return mapOf(
                    "version" to current,
                    "installed" to true,
                    "updated" to false,
                    "active" to isActive,
                    "currentIsPrerelease" to if (sameVersion) {
                        releaseIsPrerelease
                    } else {
                        loadVerifiedCapabilitiesInRoot(root, safe).detectedPrerelease ?: false
                    },
                    "installedDependencies" to installedDependencies(context, safe),
                )
            }
            val asset = matchingReleaseAsset(release, desc, abi)
            assetUrl = validateHttpsUrl(asset.getString("browser_download_url"), "Release 下载地址")
            require(assetUrl.startsWith("https://github.com/$repo/releases/download/$releaseVersion/")) {
                "Release 下载地址无效"
            }
            expectedSize = asset.optLong("size", -1)
            require(expectedSize == -1L || expectedSize in 1..CoreArchive.MAX_BYTES) { "Release 资产大小无效" }
            val rawDigest = asset.optString("digest").takeIf(String::isNotEmpty)
                ?: error("Release 缺少 SHA-256 校验值")
            normalizedDigest = CoreArchive.normalizeSha256(rawDigest)
        } else {
            assetUrl = validateHttpsUrl(requestedUrl, "内核下载地址")
            releaseVersion = null
            releaseIsPrerelease = null
            normalizedDigest = expectedSha256?.trim()?.takeIf(String::isNotEmpty)?.let(CoreArchive::normalizeSha256)
            expectedSize = -1L
        }

        val directory = File(root, "core-${UUID.randomUUID()}").apply { check(mkdir()) }
        val archive = File(directory, "download.bin")
        val extracted = File(directory, "extract-${UUID.randomUUID()}.tmp")
        val candidate = CoreArchive.resolveContainedFile(directory, desc.executableName)
        var activated = false
        try {
            request(assetUrl, useMirror, mirrorUrl) { connection ->
                connection.inputStream.use { input -> archive.outputStream().use { CoreArchive.copyLimited(input, it) } }
            }
            check(expectedSize == -1L || archive.length() == expectedSize) { "内核下载不完整" }
            if (normalizedDigest != null) {
                CoreArchive.verifySha256(archive, normalizedDigest)
            }
            if (CoreArchive.isGzip(archive)) {
                GZIPInputStream(archive.inputStream()).use { input ->
                    extracted.outputStream().use { CoreArchive.copyLimited(input, it) }
                }
            } else {
                archive.copyTo(extracted, overwrite = true)
            }
            CoreArchive.verifyElf(extracted, expectedMachine, label = desc.displayName)
            check(extracted.setExecutable(true, true)) { "无法设置内核执行权限" }
            if (!extracted.renameTo(candidate)) {
                extracted.copyTo(candidate, overwrite = true)
                extracted.delete()
            }
            check(candidate.setExecutable(true, true)) { "无法设置内核执行权限" }

            val actualVersion: String
            val actualKind: String
            if (desc.capabilities.supportsVersionFlag) {
                val rawVersion = binaryVersionRaw(candidate)
                actualVersion = CoreArchive.version(rawVersion, desc.versionRegex)
                actualKind = CoreArchive.detectKind(rawVersion, fallback = desc.id)
                if (releaseVersion != null) {
                    check(versionsEqual(actualVersion, releaseVersion)) {
                        "内核版本 ($actualVersion) 与 Release ($releaseVersion) 不一致"
                    }
                }
            } else {
                actualVersion = releaseVersion ?: "自定义版本"
                actualKind = desc.id
            }

            // Copy forward existing dependencies and apply any requested updates.
            val oldEntryDir = entryDirInRoot(root, safe)
            val installedDeps = linkedMapOf<String, Boolean>()
            for (dep in desc.dependencies) {
                val targetDep = CoreArchive.resolveContainedFile(directory, dep.fileName)
                val updateSpec = dependencyUpdates[dep.fileName]
                val depUrl = updateSpec?.get("downloadUrl")?.trim().orEmpty()
                if (depUrl.isNotEmpty()) {
                    downloadAndVerifyDependency(
                        dependency = dep,
                        url = depUrl,
                        target = targetDep,
                        expectedSha256 = updateSpec?.get("expectedSha256"),
                        expectedMachine = expectedMachine,
                        useMirror = useMirror,
                        mirrorUrl = mirrorUrl,
                    )
                    installedDeps[dep.fileName] = true
                } else {
                    val existing = oldEntryDir?.let {
                        runCatching { CoreArchive.resolveContainedFile(it, dep.fileName) }.getOrNull()
                    }
                    if (existing != null && existing.isFile) {
                        existing.copyTo(targetDep, overwrite = true)
                        targetDep.setReadable(true, false)
                        targetDep.setExecutable(true, false)
                        installedDeps[dep.fileName] = true
                    } else {
                        installedDeps[dep.fileName] = false
                    }
                }
            }

            val newCandidateSha = CoreArchive.sha256(candidate)
            writeEntryMeta(directory, safe, desc.executableName, newCandidateSha,
                assetUrl.takeIf { releaseVersion != null }, normalizedDigest)
            val newDepShas = computeDependencySha256s(desc, directory)
            if (config != null) {
                RootCoreProcess.validateWithBinary(context, config, candidate, desc, useVerifiedCache = false)
            }
            if (isActive) {
                beforeSwitch()
            }
            archive.delete()
            commitEntry(root, safe, directory.name, isActive)
            activated = true
            // Clear previous capability cache before writing the fresh entry's probe result.
            verifiedFile(root, safe).takeIf { it.exists() }?.delete()
            if (!deferPrune) runCatching { pruneOldCores(root) }
            val settings = AppPreferences(context)
            val envKey = computeEnvironmentKey(
                proxyMode = settings.rootProxyMode,
                tunStack = settings.rootTunStack,
                ipv6Enabled = settings.rootIpv6,
                abi = abi,
                configFile = config,
            )
            val verified = CoreVerifiedCapabilities(
                checked = true,
                elfAbiOk = true,
                versionFlagOk = if (desc.capabilities.supportsVersionFlag) true else null,
                configTestOk = if (desc.capabilities.supportsConfigTest && config != null) true else null,
                detectedVersion = actualVersion,
                detectedKind = actualKind,
                detectedPrerelease = releaseIsPrerelease,
                dependenciesOk = installedDeps.filterValues { it },
                binarySha256 = newCandidateSha,
                dependencySha256s = newDepShas,
                descriptorFingerprint = desc.fingerprint(),
                environmentKey = envKey,
                checkedAtMillis = System.currentTimeMillis(),
                notes = if (normalizedDigest == null) listOf("本次更新未提供 SHA-256 校验值") else emptyList(),
            )
            saveVerifiedCapabilitiesInRoot(root, safe, verified)
            return mapOf(
                "version" to actualVersion,
                "coreKind" to actualKind,
                "sha256Verified" to (normalizedDigest != null),
                "installedDependencies" to installedDeps,
                "installed" to true,
                "updated" to true,
                "active" to isActive,
            )
        } finally {
            extracted.delete()
            if (!activated) directory.deleteRecursively()
        }
    }

    fun checkUpdate(
        context: Context,
        coreId: String = DEFAULT_CORE_ID,
        downloadUrl: String? = null,
        useMirror: Boolean = true,
        mirrorUrl: String? = null,
    ): Map<String, Any> {
        requireProxyStable()
        val root = home(context)
        val safe = safeCoreId(coreId)
        val desc = descriptorInRoot(root, safe)
        val installed = isInstalled(context, safe)
        val current = runCatching { currentVersion(context, desc) }.getOrDefault("未安装")
        val abi = Build.SUPPORTED_ABIS.firstOrNull().orEmpty()
        val kind = if (!installed) {
            desc.id
        } else if (desc.capabilities.supportsVersionFlag) {
            runCatching { CoreArchive.detectKind(binaryVersionRaw(binaryFor(context, safe)), desc.id) }
                .getOrDefault(desc.id)
        } else desc.id
        val compat = checkCompatibility(context, safe)
        val depStatus = installedDependencies(context, safe)
        val requestedUrl = downloadUrl?.trim().orEmpty().ifEmpty { desc.updateChannelUrl.trim() }
        val repo = desc.resolvedGithubRepo(requestedUrl)

        if (repo == null || desc.releaseAssetTemplate.isBlank()) {
            require(requestedUrl.isEmpty() || requestedUrl.startsWith("https://")) { "内核下载地址必须使用 HTTPS" }
            return mapOf(
                "currentVersion" to current,
                "latestVersion" to if (requestedUrl.isEmpty()) "未配置地址" else "自定义地址",
                "coreKind" to kind,
                "installed" to installed,
                "installedDependencies" to depStatus,
                "compatibility" to compat.toMap(),
                "abi" to abi,
                "updateAvailable" to requestedUrl.isNotEmpty(),
            )
        }

        var previewChanged = false
        val (latest, latestIsPrerelease) = if (desc.includePrereleases) {
            val apiListUrl = "https://api.github.com/repos/$repo/releases?per_page=10"
            val release = apiReleaseFromList(
                apiUrl = apiListUrl,
                includePrereleases = true,
                expectedAssetName = { version -> desc.resolvedAssetName(version, abi) },
                useMirror = false,
                mirrorUrl = null,
            )
            val tag = release.getString("tag_name")
            val prerelease = release.optBoolean("prerelease", false)
            if (installed && prerelease && versionsEqual(current, tag)) {
                val asset = matchingReleaseAsset(release, desc, abi)
                val url = validateHttpsUrl(asset.getString("browser_download_url"), "Release 下载地址")
                require(url.startsWith("https://github.com/$repo/releases/download/$tag/")) { "Release 下载地址无效" }
                val digest = CoreArchive.normalizeSha256(asset.getString("digest"))
                val meta = verifiedReleaseMetadata(root, safe, File(context.applicationInfo.nativeLibraryDir))
                previewChanged = previewAssetChanged(current, tag, prerelease, url, digest,
                    meta["releaseAssetUrl"], meta["releaseAssetSha256"])
            }
            tag to prerelease
        } else {
            val releaseUrl = "https://github.com/$repo/releases/latest"
            val apiUrl = "https://api.github.com/repos/$repo/releases/latest"
            val tag = if (useMirror) {
                try {
                    pageVersion(repo, releaseUrl, true, mirrorUrl)
                } catch (_: Exception) {
                    apiRelease(apiUrl, false, null).getString("tag_name")
                }
            } else {
                try {
                    apiRelease(apiUrl, false, null).getString("tag_name")
                } catch (_: Exception) {
                    pageVersion(repo, releaseUrl, false, null)
                }
            }
            tag to false
        }
        val currentIsPrerelease: Boolean? = if (installed && versionsEqual(current, latest)) {
            recordDetectedPrerelease(
                root = root,
                coreId = safe,
                bundledDir = File(context.applicationInfo.nativeLibraryDir),
                isPrerelease = latestIsPrerelease,
            )
            latestIsPrerelease
        } else {
            null
        }
        return linkedMapOf<String, Any>(
            "currentVersion" to current,
            "latestVersion" to latest,
            "coreKind" to kind,
            "installed" to installed,
            "installedDependencies" to depStatus,
            "compatibility" to compat.toMap(),
            "abi" to abi,
            "updateAvailable" to (!installed || current == "版本未知" || current == "不支持 -v 检测" || isNewerVersion(current, latest) || previewChanged),
        ).apply {
            if (currentIsPrerelease != null) {
                put("currentIsPrerelease", currentIsPrerelease)
            }
        }
    }

    private fun recordDetectedPrerelease(
        root: File,
        coreId: String,
        bundledDir: File,
        isPrerelease: Boolean,
    ) {
        val safe = safeCoreId(coreId)
        val bin = runCatching { binaryForInRoot(root, safe, bundledDir) }.getOrNull() ?: return
        val sha = runCatching { CoreArchive.sha256(bin) }.getOrNull() ?: return
        val existing = loadVerifiedCapabilitiesInRoot(root, safe)
        val updated = if (existing.binarySha256.equals(sha, ignoreCase = true)) {
            existing.copy(detectedPrerelease = isPrerelease)
        } else {
            CoreVerifiedCapabilities(
                detectedPrerelease = isPrerelease,
                binarySha256 = sha,
            )
        }
        runCatching { saveVerifiedCapabilitiesInRoot(root, safe, updated) }
    }

    private fun latestRelease(
        repo: String,
        descriptor: CoreDescriptor,
        abi: String,
        useMirror: Boolean,
        mirrorUrl: String?,
    ): JSONObject {
        if (descriptor.includePrereleases) {
            val apiListUrl = "https://api.github.com/repos/$repo/releases?per_page=10"
            return apiReleaseFromList(
                apiUrl = apiListUrl,
                includePrereleases = true,
                expectedAssetName = { version -> descriptor.resolvedAssetName(version, abi) },
                useMirror = false,
                mirrorUrl = null,
            )
        }
        val releaseUrl = "https://github.com/$repo/releases/latest"
        val apiUrl = "https://api.github.com/repos/$repo/releases/latest"
        val pageFallback: () -> JSONObject = {
            val version = pageVersion(repo, releaseUrl, useMirror, mirrorUrl)
            val html = request("https://github.com/$repo/releases/expanded_assets/$version", useMirror, mirrorUrl, ::readText)
            val assetName = descriptor.resolvedAssetName(version, abi)
                ?: error("无法生成 Release 资产文件名")
            JSONObject().put("tag_name", version).put(
                "assets",
                JSONArray().put(
                    JSONObject().put("name", assetName)
                        .put("browser_download_url", "https://github.com/$repo/releases/download/$version/$assetName")
                        .put("digest", CoreReleasePage.digest(version, html, assetName)),
                ),
            )
        }
        return if (useMirror) {
            try { pageFallback() } catch (_: Exception) { apiRelease(apiUrl, false, null) }
        } else {
            try { apiRelease(apiUrl, false, null) } catch (_: Exception) { pageFallback() }
        }
    }

    private fun pageVersion(repo: String, releaseUrl: String, useMirror: Boolean, mirrorUrl: String?): String =
        request(releaseUrl, useMirror, mirrorUrl) { connection ->
            val rawUrl = connection.url.toString()
            val stripped = if (useMirror) {
                val mirror = normalizeMirror(mirrorUrl)
                if (rawUrl.startsWith(mirror)) rawUrl.removePrefix(mirror) else rawUrl
            } else rawUrl
            CoreReleasePage.version(stripped, repo)
        }

    private fun readText(connection: HttpURLConnection): String {
        val output = ByteArrayOutputStream()
        connection.inputStream.use { CoreArchive.copyLimited(it, output) }
        return output.toString("UTF-8")
    }

    private val SEMVER_TAG_REGEX = Regex("v?[0-9]+\\.[0-9]+\\.[0-9]+(?:-[0-9A-Za-z.-]+)?")

    internal data class ReleaseCandidate(
        val tagName: String,
        val draft: Boolean,
        val prerelease: Boolean,
        val assetNames: List<String>,
    )

    internal fun selectReleaseCandidate(
        candidates: List<ReleaseCandidate>,
        includePrereleases: Boolean,
        expectedAssetName: ((String) -> String?)? = null,
    ): Int {
        for ((index, candidate) in candidates.withIndex()) {
            if (candidate.draft) continue
            if (!includePrereleases && candidate.prerelease) continue
            val version = candidate.tagName.trim()
            if (!SEMVER_TAG_REGEX.matches(version)) continue
            val assetName = expectedAssetName?.invoke(version)
            if (assetName != null && candidate.assetNames.count { it == assetName } != 1) {
                continue
            }
            return index
        }
        error("未找到包含匹配资产的 Release 版本")
    }

    internal fun selectReleaseFromList(
        releases: JSONArray,
        includePrereleases: Boolean,
        expectedAssetName: ((String) -> String?)? = null,
    ): JSONObject {
        val candidates = (0 until releases.length()).map { i ->
            val release = releases.optJSONObject(i)
            val assets = release?.optJSONArray("assets")
            val assetNames = if (assets != null) {
                (0 until assets.length()).mapNotNull { idx ->
                    assets.optJSONObject(idx)?.optString("name")?.takeIf(String::isNotEmpty)
                }
            } else {
                emptyList()
            }
            ReleaseCandidate(
                tagName = release?.optString("tag_name").orEmpty(),
                draft = release == null || release.optBoolean("draft"),
                prerelease = release?.optBoolean("prerelease") == true,
                assetNames = assetNames,
            )
        }
        val selectedIndex = selectReleaseCandidate(candidates, includePrereleases, expectedAssetName)
        return releases.getJSONObject(selectedIndex)
    }

    private fun apiReleaseFromList(
        apiUrl: String,
        includePrereleases: Boolean,
        expectedAssetName: ((String) -> String?)? = null,
        useMirror: Boolean = false,
        mirrorUrl: String? = null,
    ): JSONObject {
        val list = JSONArray(request(apiUrl, useMirror, mirrorUrl, ::readText))
        return selectReleaseFromList(list, includePrereleases, expectedAssetName)
    }

    private fun apiRelease(apiUrl: String, useMirror: Boolean, mirrorUrl: String?): JSONObject {
        val release = JSONObject(request(apiUrl, useMirror, mirrorUrl, ::readText))
        val version = release.getString("tag_name")
        require(
            SEMVER_TAG_REGEX.matches(version) &&
                !release.optBoolean("prerelease") && !release.optBoolean("draft"),
        ) { "Release 稳定版信息无效" }
        return release
    }

    private fun requireProxyStable() {
        check(!ProxyTProxyService.starting && !ProxyTProxyService.tileStopPending) {
            "代理正在启动或停止，请稍后再检测或更新内核"
        }
    }

    internal fun controllerVersion(settings: CoreConnectionSettings): String =
        controllerVersionInfo(settings).first

    internal fun controllerVersionInfo(settings: CoreConnectionSettings): Pair<String, Boolean?> {
        val url = URI("http", null, settings.host, settings.port, "/version", null, null).toURL()
        val connection = url.openConnection(Proxy.NO_PROXY) as HttpURLConnection
        try {
            connection.instanceFollowRedirects = false
            connection.connectTimeout = 2_000
            connection.readTimeout = 3_000
            if (settings.secret.isNotEmpty()) {
                connection.setRequestProperty("Authorization", "Bearer ${settings.secret}")
            }
            check(connection.responseCode == 200) { "HTTP ${connection.responseCode}" }
            val json = JSONObject(readText(connection))
            val version = json.opt("version") as? String
            val resolved = version?.trim()?.takeIf(String::isNotEmpty) ?: error("控制接口未返回内核版本")
            val meta = if (json.has("meta") && !json.isNull("meta")) json.optBoolean("meta") else null
            return resolved to meta
        } catch (error: Exception) {
            throw IOException("无法通过控制接口读取运行内核版本（${error.message}）", error)
        } finally {
            connection.disconnect()
        }
    }

    private fun <T> request(url: String, useMirror: Boolean, mirrorUrl: String?, block: (HttpURLConnection) -> T): T {
        val proxyRunning = RootCoreProcess.probeRunning()
        if (!useMirror) {
            return requestOnce(url, useMirror = false, mirrorUrl = null, requireProxy = proxyRunning, block = block)
        }
        return try {
            requestOnce(url, useMirror = true, mirrorUrl = mirrorUrl, requireProxy = proxyRunning, block = block)
        } catch (mirrorError: IOException) {
            // When the proxy is running, never fall back to direct; retry GitHub through the local proxy instead.
            if (!proxyRunning) {
                throw mirrorError
            }
            try {
                requestOnce(url, useMirror = false, mirrorUrl = null, requireProxy = true, block = block)
            } catch (proxyError: IOException) {
                throw IOException("${mirrorError.message}；通过本机代理回退仍失败：${proxyError.message}", proxyError).apply {
                    addSuppressed(mirrorError)
                }
            }
        }
    }

    private fun <T> requestOnce(
        url: String,
        useMirror: Boolean,
        mirrorUrl: String?,
        requireProxy: Boolean,
        block: (HttpURLConnection) -> T,
    ): T {
        requireProxyStable()
        var currentUrl = applyMirror(url, useMirror, mirrorUrl)
        val proxyRunning = RootCoreProcess.probeRunning()
        if (requireProxy && !proxyRunning) {
            throw IOException("代理未运行，拒绝直连下载")
        }
        var redirects = 0
        while (true) {
            validateHttpsUrl(currentUrl, "下载地址")
            val connection = if (proxyRunning) {
                CoreProxyConnection.open(currentUrl, RootCoreProcess.runningMixedPort())
            } else {
                URL(currentUrl).openConnection(Proxy.NO_PROXY) as HttpURLConnection
            }
            var follow = false
            try {
                connection.instanceFollowRedirects = false
                connection.connectTimeout = 10_000
                connection.readTimeout = 30_000
                connection.setRequestProperty("User-Agent", "Mclash-Root")
                if (url.contains("api.github.com/")) connection.setRequestProperty("Accept", "application/vnd.github+json")
                val code = connection.responseCode
                if (code in setOf(301, 302, 303, 307, 308)) {
                    redirects++
                    check(redirects <= MAX_REDIRECTS) { "重定向次数过多" }
                    val location = connection.getHeaderField("Location")?.trim()
                        ?: error("重定向缺少 Location")
                    val resolved = URI(currentUrl).resolve(location).toString()
                    validateHttpsUrl(resolved, "重定向地址")
                    currentUrl = resolved
                    follow = true
                } else {
                    check(code == 200) { "HTTP $code" }
                    require(connection.url.protocol.equals("https", ignoreCase = true)) { "内核下载必须使用 HTTPS" }
                    return block(connection)
                }
            } catch (error: Exception) {
                if (follow) continue
                val via = when {
                    proxyRunning && useMirror -> "通过本机 SOCKS5 代理经加速地址"
                    proxyRunning -> "通过本机 SOCKS5 代理"
                    useMirror -> "通过加速地址"
                    else -> "直接"
                }
                throw IOException("${via}连接下载源失败，请检查网络或下载地址（${error.message}）", error)
            } finally {
                connection.disconnect()
            }
        }
    }
}
