package com.liuyihtu.mclash

import android.content.Context
import android.os.Build
import org.json.JSONObject
import java.io.File
import java.net.HttpURLConnection
import java.net.Proxy
import java.net.URI
import java.util.UUID

internal object CoreUpdater {
    private const val RELEASE_URL = "https://api.github.com/repos/MetaCubeX/mihomo/releases/latest"
    private fun home(context: Context) = File(context.filesDir, "mihomo-root/core").apply { mkdirs() }
    private fun selection(context: Context) = File(home(context), "active")
    private fun previousSelection(context: Context) = File(home(context), "previous")

    fun selectionName(context: Context): String? = selection(context).takeIf { it.isFile }?.readText()?.trim()?.takeIf(String::isNotEmpty)

    internal fun isNewerVersion(current: String, latest: String): Boolean {
        val cmp = compareSemver(current, latest)
        return if (cmp != null) cmp < 0 else current != latest
    }

    internal fun pruneOldCores(coreRoot: File) {
        val activeName = File(coreRoot, "active").takeIf { it.isFile }?.readText()?.trim().orEmpty()
        val prevName = File(coreRoot, "previous").takeIf { it.isFile }?.readText()?.trim().orEmpty()
        val keep = setOf(activeName, prevName).filter { it.isNotEmpty() }.toSet()
        coreRoot.listFiles()?.forEach { entry ->
            if (entry.isDirectory && entry.name.startsWith("core-") && entry.name !in keep) {
                entry.deleteRecursively()
            }
        }
    }

    fun restoreSelection(context: Context, name: String?) {
        if (name == null) {
            val active = selection(context)
            check(!active.exists() || active.delete()) { "无法恢复内置内核" }
        } else {
            writeFileAtomically(selection(context), name.toByteArray(Charsets.UTF_8))
        }
    }

    fun binary(context: Context): File {
        val selected = selection(context)
        val binary = if (selected.isFile) {
            val name = selected.readText().trim()
            require(name.matches(Regex("core-[a-f0-9-]{36}"))) { "已安装内核记录无效" }
            File(home(context), "$name/libmihomo.so")
        } else File(context.applicationInfo.nativeLibraryDir, "libmihomo.so")
        require(binary.isFile && binary.canExecute()) { "缺少可执行的 Mihomo 内核" }
        return binary
    }

    @Synchronized
    fun update(context: Context, config: File?, beforeSwitch: () -> Unit): Map<String, Any> {
        requireProxyRunning()
        require(Build.SUPPORTED_ABIS.contains("arm64-v8a")) { "当前内核更新仅支持 ARM64" }
        val release = latestRelease()
        val version = release.getString("tag_name")
        val current = controllerVersion(RootCoreProcess.runningConnection(context))
        if (!isNewerVersion(current, version)) {
            return mapOf("version" to current, "installed" to selection(context).isFile, "updated" to false)
        }
        val assets = release.getJSONArray("assets")
        val matches = (0 until assets.length()).map { assets.getJSONObject(it) }
            .filter { it.getString("name") == "mihomo-android-arm64-v8-$version.gz" }
        require(matches.size == 1) { "官方 Release 缺少匹配的 Android ARM64 内核" }
        val asset = matches.single()
        val url = asset.getString("browser_download_url")
        require(url.startsWith("https://github.com/MetaCubeX/mihomo/releases/download/$version/")) { "官方内核下载地址无效" }
        val expectedSize = asset.optLong("size", -1)
        require(expectedSize == -1L || expectedSize in 1..CoreArchive.MAX_BYTES) { "官方内核大小无效" }
        val directory = File(home(context), "core-${UUID.randomUUID()}").apply { check(mkdir()) }
        val archive = File(directory, "download.gz")
        val candidate = File(directory, "libmihomo.so")
        val pointer = File(home(context), "active.tmp")
        var activated = false
        try {
            request(url) { connection ->
                connection.inputStream.use { input -> archive.outputStream().use { CoreArchive.copyLimited(input, it) } }
            }
            check(expectedSize == -1L || archive.length() == expectedSize) { "内核下载不完整" }
            CoreArchive.unpack(archive, candidate, asset.optString("digest"))
            check(candidate.setExecutable(true, true)) { "无法设置内核执行权限" }
            check(CoreArchive.version(RootShell.run("${RootShell.quote(candidate.absolutePath)} -v")) == version) { "内核版本与官方 Release 不一致" }
            beforeSwitch()
            if (config != null) RootCoreProcess.validateWithBinary(context, config, candidate)
            archive.delete()
            val previousActive = selectionName(context)
            if (previousActive != null) {
                writeFileAtomically(previousSelection(context), previousActive.toByteArray(Charsets.UTF_8))
            } else {
                previousSelection(context).delete()
            }
            writeFileAtomically(selection(context), directory.name.toByteArray(Charsets.UTF_8))
            activated = true
            runCatching { pruneOldCores(home(context)) }
            return mapOf("version" to version, "installed" to true, "updated" to true)
        } finally {
            pointer.delete()
            if (!activated) directory.deleteRecursively()
        }
    }

    fun checkUpdate(context: Context): Map<String, Any> {
        requireProxyRunning()
        val current = controllerVersion(RootCoreProcess.runningConnection(context))
        val latest = try { apiRelease().getString("tag_name") }
            catch (_: Exception) { pageVersion() }
        return mapOf("currentVersion" to current, "latestVersion" to latest,
            "updateAvailable" to isNewerVersion(current, latest))
    }

    private fun latestRelease(): JSONObject = try { apiRelease() } catch (_: Exception) {
        val version = pageVersion()
        val html = request("https://github.com/MetaCubeX/mihomo/releases/expanded_assets/$version", ::readText)
        val name = "mihomo-android-arm64-v8-$version.gz"
        JSONObject().put("tag_name", version).put("assets", org.json.JSONArray().put(
            JSONObject().put("name", name)
                .put("browser_download_url", "https://github.com/MetaCubeX/mihomo/releases/download/$version/$name")
                .put("digest", CoreReleasePage.digest(version, html))))
    }

    private fun pageVersion(): String = request("https://github.com/MetaCubeX/mihomo/releases/latest") {
        CoreReleasePage.version(it.url.toString())
    }

    private fun readText(connection: HttpURLConnection): String {
        val output = java.io.ByteArrayOutputStream()
        connection.inputStream.use { CoreArchive.copyLimited(it, output) }
        return output.toString("UTF-8")
    }

    private fun apiRelease(): JSONObject {
        val release = JSONObject(request(RELEASE_URL, ::readText))
        val version = release.getString("tag_name")
        require(version.matches(Regex("v[0-9]+\\.[0-9]+\\.[0-9]+")) &&
            !release.optBoolean("prerelease") && !release.optBoolean("draft")) { "官方稳定版信息无效" }
        return release
    }

    private fun requireProxyRunning() {
        check(!ProxyTProxyService.starting && RootCoreProcess.probeRunning()) { "请先开启代理再检测或更新内核" }
    }

    internal fun controllerVersion(settings: CoreConnectionSettings): String {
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
            val version = JSONObject(readText(connection)).opt("version") as? String
            return version?.trim()?.takeIf(String::isNotEmpty) ?: error("控制接口未返回内核版本")
        } catch (error: Exception) {
            throw java.io.IOException("无法通过 Mihomo 控制接口读取运行内核版本（${error.message}）", error)
        } finally {
            connection.disconnect()
        }
    }

    private fun <T> request(url: String, block: (HttpURLConnection) -> T): T {
        requireProxyRunning()
        val connection = CoreProxyConnection.open(url, RootCoreProcess.runningMixedPort())
        try {
            connection.connectTimeout = 10_000
            connection.readTimeout = 30_000
            connection.setRequestProperty("User-Agent", "Mclash-Root")
            if (url == RELEASE_URL) connection.setRequestProperty("Accept", "application/vnd.github+json")
            check(connection.responseCode == 200) { "HTTP ${connection.responseCode}" }
            require(connection.url.protocol == "https") { "内核下载必须使用 HTTPS" }
            return block(connection)
        } catch (error: Exception) {
            throw java.io.IOException("通过本机 SOCKS5 代理连接 GitHub 失败，请检查节点连接（${error.message}）", error)
        } finally { connection.disconnect() }
    }
}
