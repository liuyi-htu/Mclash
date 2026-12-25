package com.liuyihtu.mclash

import java.io.File
import java.net.URI
import java.net.InetAddress
import org.json.JSONObject
import org.yaml.snakeyaml.Yaml
import org.yaml.snakeyaml.LoaderOptions
import org.yaml.snakeyaml.constructor.SafeConstructor

internal data class CoreConnectionSettings(
    val controller: String = DEFAULT_CONTROLLER,
    val secret: String = "",
    val mixedPort: Int = DEFAULT_MIXED_PORT,
) {
    val uri: URI get() = URI("http://$controller")
    val port: Int get() = uri.port
    val host: String get() = when (val value = uri.host.removeSurrounding("[", "]")) {
        "0.0.0.0", "*" -> "127.0.0.1"
        "::" -> "::1"
        else -> value
    }
    val bindHost: String get() = uri.host.removeSurrounding("[", "]")
    val isLoopbackBind: Boolean get() = bindHost == "127.0.0.1" || bindHost == "::1" || bindHost.equals("localhost", ignoreCase = true) || bindHost.startsWith("127.")
    fun corsConfig(): Map<String, Any> = if (isLoopbackBind) {
        val origins = linkedListOf("http://127.0.0.1:$port", "http://localhost:$port")
        if (bindHost == "::1") origins.add("http://[::1]:$port")
        else if (bindHost != "127.0.0.1" && bindHost.startsWith("127.")) origins.add("http://$bindHost:$port")
        mapOf("allow-origins" to origins, "allow-private-network" to false)
    } else {
        // Explicit non-loopback bind (e.g. 0.0.0.0) allows LAN devices to open the dashboard.
        mapOf("allow-origins" to listOf("*"), "allow-private-network" to true)
    }
    private fun linkedListOf(vararg items: String): MutableList<String> = items.toMutableList()
    fun validate(root: Boolean = false) {
        val address = uri
        val ip = address.host?.removeSurrounding("[", "]") ?: error("控制接口必须为 IP:端口")
        require(address.port in 1..65535 && address.rawPath.isNullOrEmpty() && address.rawQuery == null && address.rawFragment == null && address.rawUserInfo == null) { "控制接口必须为 IP:端口" }
        require(if (ip.contains(':')) runCatching { InetAddress.getByName(ip).address.size == 16 }.getOrDefault(false)
            else ip.split('.').let { parts -> parts.size == 4 && parts.all { it.isNotEmpty() && it.all(Char::isDigit) && (it.toIntOrNull() ?: -1) in 0..255 } }) { "监听地址必须为有效 IP" }
        require(mixedPort in 1..65535 && mixedPort != port) { "代理端口范围为 1–65535，且不能与控制接口端口相同" }
        val reserved = if (root) {
            setOf(RootRuntimeConfig.TPROXY_PORT, RootRuntimeConfig.DNS_PORT, RootRuntimeConfig.IPV6_DNS_TPROXY_PORT)
        } else setOf(VpnDnsRuntime.SOCKS_PORT)
        require(port !in reserved && mixedPort !in reserved) {
            if (root) "端口与 Root 内部转发或 DNS 端口冲突" else "端口与 VPN 内部 DNS 端口冲突"
        }
        require(!secret.contains('\r') && !secret.contains('\n')) { "密钥不能包含换行" }
    }
    fun toMap(): Map<String, Any> = mapOf("controller" to controller, "secret" to secret, "mixedPort" to mixedPort)
    fun toJson(): String = JSONObject(toMap()).toString()
    companion object {
        private const val DEFAULT_CONTROLLER = "127.0.0.1:9090"
        private const val DEFAULT_MIXED_PORT = 7890
        fun fromJson(text: String): CoreConnectionSettings = JSONObject(text).let {
            CoreConnectionSettings(it.optString("controller", DEFAULT_CONTROLLER), it.optString("secret", ""), it.optInt("mixedPort", DEFAULT_MIXED_PORT))
        }
        fun fromRuntime(file: File): CoreConnectionSettings {
            if (!file.isFile) return CoreConnectionSettings()
            val yaml = Yaml(SafeConstructor(LoaderOptions().apply { codePointLimit = 8 * 1024 * 1024 }))
            val config = yaml.load<Any>(file.readText()) as Map<*, *>
            return CoreConnectionSettings(config["external-controller"]?.toString() ?: DEFAULT_CONTROLLER, config["secret"]?.toString() ?: "", (config["mixed-port"] as? Number)?.toInt() ?: DEFAULT_MIXED_PORT)
        }
    }
}
