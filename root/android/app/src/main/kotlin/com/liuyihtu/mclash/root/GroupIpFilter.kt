package com.liuyihtu.mclash.root

internal object GroupIpFilter {
    private val ipv4Syntax = Regex("""^(?:(?:0|[1-9][0-9]{0,2})\.){3}(?:0|[1-9][0-9]{0,2})$""")
    private val ipv6Word = Regex("^[a-fA-F0-9]{1,4}$")

    private fun isIpv4(value: String): Boolean =
        ipv4Syntax.matches(value) && value.split('.').all { it.toInt() <= 255 }

    private fun isIpv6(value: String): Boolean {
        if (':' !in value) return false
        val wordsOnly = if ('.' in value) {
            if (!isIpv4(value.substringAfterLast(':'))) return false
            // A dotted IPv4 suffix occupies two IPv6 words.
            value.substringBeforeLast(':') + ":0:0"
        } else value

        val halves = wordsOnly.split("::", limit = 3)
        if (halves.size > 2) return false
        val words = halves.filter(String::isNotEmpty).flatMap { it.split(':') }
        return words.all(ipv6Word::matches) &&
            if (halves.size == 1) words.size == 8 else words.size < 8
    }

    private val portDigits = Regex("^[0-9]+$")

    private fun parsePort(input: Any?): Int? {
        val value = input?.toString()?.trim() ?: return null
        if (!portDigits.matches(value)) return null
        return value.toIntOrNull()?.takeIf { it in 1..65535 }
    }

    private fun filterPorts(filter: String?): Set<Int>? {
        if (filter == "port80") return setOf(80)
        if (filter == null || !filter.startsWith("port:")) return null
        return filter.removePrefix("port:").split(',', '，')
            .map { parsePort(it) ?: return null }.toSet()
    }

    private fun isIpAddressFilter(filter: String?) =
        filter == "ipv4" || filter == "ipv6" || filter == "xxx.*"

    fun isActive(filter: String?) = isIpAddressFilter(filter) || filterPorts(filter) != null

    fun matches(server: Any?, filter: String?, port: Any? = null): Boolean {
        val ports = filterPorts(filter)
        if (ports != null) return parsePort(port) in ports
        if (!isIpAddressFilter(filter)) return true
        if (server !is String) return false
        val host = server.trim()
        val bracketed = host.startsWith('[') && host.endsWith(']')
        val literal = if (bracketed) host.substring(1, host.length - 1) else host
        if (filter == "ipv6") {
            val address = literal.substringBefore('%')
            return isIpv6(address)
        }
        if (bracketed || !isIpv4(literal)) return false
        return filter != "xxx.*" || literal.indexOf('.') == 3
    }
}
