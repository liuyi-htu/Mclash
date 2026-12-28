package com.liuyihtu.mclash

import java.io.ByteArrayOutputStream
import java.io.File
import java.io.IOException
import java.net.HttpURLConnection
import java.net.IDN
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.Proxy
import java.net.URL
import org.yaml.snakeyaml.LoaderOptions
import org.yaml.snakeyaml.Yaml
import org.yaml.snakeyaml.constructor.SafeConstructor

internal object SubscriptionNetwork {
    private const val LOOPBACK = "127.0.0.1"
    private const val DNS_URL = "https://cloudflare-dns.com/dns-query"
    private const val DEFAULT_FAKE_RANGE = "198.18.0.0/16"

    fun systemRoute(stopped: () -> Boolean) = Route(null, listOf(DEFAULT_FAKE_RANGE), stopped)

    fun fromRuntime(file: File): Route = fromRuntime(file.readText())

    fun fromRuntime(source: String): Route {
        val config = loader().load<Map<String, Any?>>(source)
        val port = config["mixed-port"]?.toString()?.toIntOrNull()?.takeIf { it in 1..65535 }
            ?: error("运行配置缺少有效的混合代理端口")
        val dns = config["dns"] as? Map<*, *>
        val fakeRanges = listOfNotNull(dns?.get("fake-ip-range") as? String, dns?.get("fake-ip-range6") as? String) +
            if (dns?.get("enhanced-mode") == "fake-ip" && dns["fake-ip-range"] == null) listOf(DEFAULT_FAKE_RANGE) else emptyList()
        return Route(port, fakeRanges)
    }

    internal class Route(
        private val port: Int?,
        val fakeRanges: List<String>,
        private val stopped: (() -> Boolean)? = null,
    ) {
        fun open(url: URL): HttpURLConnection {
            check(port != null || stopped?.invoke() == true) { "代理状态已改变，已禁止直连" }
            val connection = if (port == null) url.openConnection() else
                url.openConnection(Proxy(Proxy.Type.SOCKS, InetSocketAddress(LOOPBACK, port)))
            return connection as HttpURLConnection
        }

        fun lookup(host: String): List<InetAddress> {
            val domain = IDN.toASCII(host.removeSuffix("."), IDN.USE_STD3_ASCII_RULES)
            return query(domain, 1).filterNot { isFakeAddress(it, fakeRanges) }.ifEmpty {
                query(domain, 28).filterNot { isFakeAddress(it, fakeRanges) }
            }
        }

        private fun query(domain: String, type: Int): List<InetAddress> = runCatching {
            val connection = open(URL("$DNS_URL?name=$domain&type=$type"))
            try {
                connection.connectTimeout = 3_000
                connection.readTimeout = 3_000
                connection.instanceFollowRedirects = false
                connection.setRequestProperty("Accept", "application/dns-json")
                if (connection.responseCode != 200) return emptyList()
                val body = connection.inputStream.use { input ->
                    val output = ByteArrayOutputStream()
                    val buffer = ByteArray(4096)
                    while (true) {
                        val count = input.read(buffer)
                        if (count < 0) break
                        if (output.size() + count > 65_536) throw IOException("DNS 响应过大")
                        output.write(buffer, 0, count)
                    }
                    output.toString("UTF-8")
                }
                readAnswers(body, domain, type)
            } finally {
                connection.disconnect()
            }
        }.getOrDefault(emptyList())
    }

    fun readAnswers(body: String, domain: String, type: Int): List<InetAddress> {
        val response = loader().load<Map<String, Any?>>(body)
        if (response["Status"] != 0 || response["TC"] == true) return emptyList()
        val answers = (response["Answer"] as? List<*>).orEmpty().filterIsInstance<Map<*, *>>()
        fun canonical(name: Any?) = (name as? String)?.trimEnd('.')?.lowercase()
        val names = mutableSetOf(canonical(domain))
        do {
            val size = names.size
            answers.filter { it["type"] == 5 && canonical(it["name"]) in names }
                .mapNotNull { canonical(it["data"]) }.forEach { names.add(it) }
        } while (names.size > size)
        return answers.filter { it["type"] == type && canonical(it["name"]) in names }
            .mapNotNull { parseLiteral(it["data"] as? String) }
            .filter { it.address.size == if (type == 1) 4 else 16 }
            .distinct()
    }

    fun isFakeAddress(address: InetAddress, ranges: List<String>): Boolean = ranges.any { cidr ->
        val value = address.address
        val network = parseLiteral(cidr.substringBefore('/'))?.address ?: return@any false
        val bits = cidr.substringAfter('/', "").toIntOrNull() ?: return@any false
        if (network.size != value.size || bits !in 0..value.size * 8) return@any false
        val bytes = bits / 8
        if ((0 until bytes).any { network[it] != value[it] }) return@any false
        val shift = 8 - bits % 8
        shift == 8 || network[bytes].toInt() shr shift == value[bytes].toInt() shr shift
    }

    private fun parseLiteral(value: String?): InetAddress? {
        if (value == null) return null
        if (':' in value) {
            if (!value.matches(Regex("[0-9a-fA-F:.]+"))) return null
        } else {
            val octets = value.split('.')
            if (octets.size != 4 || octets.any { it.toIntOrNull() !in 0..255 || it.any { ch -> ch !in '0'..'9' } }) return null
        }
        return runCatching { InetAddress.getByName(value) }.getOrNull()
    }

    private fun loader() = Yaml(SafeConstructor(LoaderOptions().apply {
        codePointLimit = 8 * 1024 * 1024
    }))
}
