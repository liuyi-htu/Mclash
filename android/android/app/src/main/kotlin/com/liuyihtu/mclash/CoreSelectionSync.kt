package com.liuyihtu.mclash

import android.content.Context
import org.json.JSONObject
import org.yaml.snakeyaml.DumperOptions
import org.yaml.snakeyaml.LoaderOptions
import org.yaml.snakeyaml.Yaml
import org.yaml.snakeyaml.constructor.SafeConstructor
import java.io.File
import java.net.HttpURLConnection
import java.net.Proxy
import java.net.URI
import java.net.URLEncoder
import java.nio.file.Files

internal data class CoreSelectionState(
    val lastCoreId: String = "",
    val selections: Map<String, String> = emptyMap(),
)

internal data class ProxyGroupSnapshot(
    val name: String,
    val type: String,
    val now: String,
    val all: List<String>,
)

/**
 * Best-effort cross-core persistence for user-selected proxy group nodes.
 * Uses the standard Mihomo control API so selections stay synchronized across
 * cores with different on-disk cache formats (e.g. cache.db vs JSON).
 */
internal object CoreSelectionSync {
    private const val CONNECT_TIMEOUT_MS = 1_500
    private const val READ_TIMEOUT_MS = 2_500

    private fun storeFile(context: Context, root: Boolean): File? {
        val profile = UnifiedProxy.runtimeFile(context, "runtime-profile.json", root)
        val id = JSONObject(profile.readText()).getString("id")
        if (!id.matches(Regex("[A-Za-z0-9_-]{1,128}"))) return null
        return File(context.filesDir, "proxy-group-selections/$id.yaml").also { file ->
            val legacy = UnifiedProxy.runtimeFile(context, "proxy-group-selections.yaml", true)
            if (!file.exists() && legacy.isFile) {
                synchronized(this) {
                    val rootProfile = UnifiedProxy.runtimeFile(context, "runtime-profile.json", true)
                    val rootId = runCatching { JSONObject(rootProfile.readText()).getString("id") }.getOrNull()
                    if (id == rootId && !file.exists()) {
                        file.parentFile?.mkdirs()
                        legacy.renameTo(file)
                    }
                }
            }
        }
    }

    private fun connection(context: Context, root: Boolean) =
        if (root) RootCoreProcess.runningConnection(context) else MihomoProcess.runningConnection(context)

    internal fun load(file: File): CoreSelectionState {
        if (!file.isFile || Files.isSymbolicLink(file.toPath())) return CoreSelectionState()
        return runCatching {
            val loader = Yaml(SafeConstructor(LoaderOptions().apply {
                codePointLimit = 256 * 1024
                isAllowDuplicateKeys = false
            }))
            val map = loader.load<Any>(file.readText(Charsets.UTF_8)) as? Map<*, *>
                ?: return@runCatching CoreSelectionState()
            val lastCoreId = map["lastCoreId"]?.toString()?.trim().orEmpty()
            val rawSelections = map["selections"] as? Map<*, *>
            val selections = linkedMapOf<String, String>()
            rawSelections?.forEach { (k, v) ->
                val group = k?.toString().orEmpty()
                val member = v?.toString().orEmpty()
                if (group.isNotEmpty() && member.isNotEmpty()) {
                    selections[group] = member
                }
            }
            CoreSelectionState(lastCoreId = lastCoreId, selections = selections)
        }.getOrDefault(CoreSelectionState())
    }

    internal fun save(file: File, state: CoreSelectionState) {
        val data = linkedMapOf<String, Any>(
            "lastCoreId" to state.lastCoreId.trim(),
            "selections" to state.selections.toSortedMap(),
        )
        val dumper = Yaml(DumperOptions().apply {
            defaultFlowStyle = DumperOptions.FlowStyle.BLOCK
            isPrettyFlow = true
        })
        writeFileAtomically(file, dumper.dump(data).toByteArray(Charsets.UTF_8))
    }

    internal fun mergeSnapshots(
        existing: Map<String, String>,
        liveGroups: List<ProxyGroupSnapshot>,
    ): Map<String, String> {
        val merged = linkedMapOf<String, String>()
        merged.putAll(existing)
        for (group in liveGroups) {
            if (group.type.equals("Selector", ignoreCase = true) && group.now.isNotBlank()) {
                merged[group.name] = group.now
            }
        }
        return merged
    }

    internal fun planReplay(
        state: CoreSelectionState,
        liveGroups: List<ProxyGroupSnapshot>,
    ): List<Pair<String, String>> {
        if (state.selections.isEmpty()) return emptyList()
        val byName = liveGroups.associateBy { it.name }
        val updates = mutableListOf<Pair<String, String>>()
        for ((groupName, targetNode) in state.selections) {
            val live = byName[groupName] ?: continue
            if (!live.type.equals("Selector", ignoreCase = true)) continue
            if (targetNode !in live.all) continue
            if (live.now == targetNode) continue
            updates.add(groupName to targetNode)
        }
        return updates
    }

    internal fun encodePathSegment(segment: String): String =
        URLEncoder.encode(segment, "UTF-8").replace("+", "%20")

    internal fun jsonStringBody(nodeName: String): String {
        val escaped = buildString(nodeName.length + 8) {
            append('"')
            for (ch in nodeName) {
                when (ch) {
                    '"' -> append("\\\"")
                    '\\' -> append("\\\\")
                    '\b' -> append("\\b")
                    '\u000C' -> append("\\f")
                    '\n' -> append("\\n")
                    '\r' -> append("\\r")
                    '\t' -> append("\\t")
                    else -> if (ch.code < 0x20) {
                        append("\\u%04x".format(ch.code))
                    } else {
                        append(ch)
                    }
                }
            }
            append('"')
        }
        return "{\"name\":$escaped}"
    }

    @Synchronized
    fun remember(context: Context, root: Boolean, group: String, node: String) {
        if (group.isBlank() || node.isBlank()) return
        val file = storeFile(context, root) ?: return
        val state = load(file)
        save(file, state.copy(selections = state.selections + (group to node)))
    }

    /** Also capture selections made from the local dashboard or another client. */
    fun captureBeforeStop(context: Context, root: Boolean) {
        runCatching {
            val descriptor = CoreUpdater.activeDescriptor(context)
            if (!descriptor.capabilities.supportsControlApi) return
            val file = storeFile(context, root) ?: return
            val live = fetchGroups(connection(context, root)) ?: return
            synchronized(this) {
                val current = load(file)
                val merged = mergeSnapshots(current.selections, live)
                save(file, CoreSelectionState(lastCoreId = descriptor.id, selections = merged))
            }
        }
    }

    fun replay(context: Context, root: Boolean) {
        runCatching {
            if (!CoreUpdater.activeDescriptor(context).capabilities.supportsControlApi) return
            val file = storeFile(context, root) ?: return
            val state = load(file)
            if (state.selections.isEmpty()) return
            val settings = connection(context, root)
            val live = fetchGroups(settings) ?: return
            for ((groupName, targetNode) in planReplay(state, live)) {
                runCatching { putSelection(settings, groupName, targetNode) }
            }
        }
    }

    private fun fetchGroups(settings: CoreConnectionSettings): List<ProxyGroupSnapshot>? {
        val url = URI("http", null, settings.host, settings.port, "/proxies", null, null).toURL()
        val conn = url.openConnection(Proxy.NO_PROXY) as HttpURLConnection
        return try {
            conn.instanceFollowRedirects = false
            conn.connectTimeout = CONNECT_TIMEOUT_MS
            conn.readTimeout = READ_TIMEOUT_MS
            if (settings.secret.isNotEmpty()) {
                conn.setRequestProperty("Authorization", "Bearer ${settings.secret}")
            }
            if (conn.responseCode != 200) return null
            val text = conn.inputStream.bufferedReader(Charsets.UTF_8).use { it.readText() }
            val proxies = JSONObject(text).optJSONObject("proxies") ?: return null
            val result = mutableListOf<ProxyGroupSnapshot>()
            val keys = proxies.keys()
            while (keys.hasNext()) {
                val name = keys.next()
                val obj = proxies.optJSONObject(name) ?: continue
                val type = obj.optString("type")
                val now = obj.optString("now")
                val allJson = obj.optJSONArray("all") ?: continue
                val all = (0 until allJson.length()).mapNotNull { i ->
                    allJson.optString(i).takeIf(String::isNotEmpty)
                }
                result.add(ProxyGroupSnapshot(name = name, type = type, now = now, all = all))
            }
            result
        } finally {
            conn.disconnect()
        }
    }

    private fun putSelection(settings: CoreConnectionSettings, groupName: String, targetNode: String) {
        val encoded = encodePathSegment(groupName)
        val url = URI("http", null, settings.host, settings.port, null, null, null)
            .let { URI("${it.scheme}://${it.rawAuthority}/proxies/$encoded").toURL() }
        val conn = url.openConnection(Proxy.NO_PROXY) as HttpURLConnection
        try {
            conn.requestMethod = "PUT"
            conn.doOutput = true
            conn.instanceFollowRedirects = false
            conn.connectTimeout = CONNECT_TIMEOUT_MS
            conn.readTimeout = READ_TIMEOUT_MS
            conn.setRequestProperty("Content-Type", "application/json; charset=utf-8")
            if (settings.secret.isNotEmpty()) {
                conn.setRequestProperty("Authorization", "Bearer ${settings.secret}")
            }
            val payload = jsonStringBody(targetNode).toByteArray(Charsets.UTF_8)
            conn.setFixedLengthStreamingMode(payload.size)
            conn.outputStream.use { it.write(payload) }
            conn.responseCode
        } finally {
            conn.disconnect()
        }
    }
}
