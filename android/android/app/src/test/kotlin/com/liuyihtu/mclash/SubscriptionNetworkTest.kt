package com.liuyihtu.mclash

import java.net.HttpURLConnection
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.Proxy
import java.net.URL
import java.net.URLConnection
import java.net.URLStreamHandler
import org.junit.Assert.*
import org.junit.Test

class SubscriptionNetworkTest {
    @Test fun usesTheRunningMixedPortForSocksWithTheOriginalUrl() {
        val route = SubscriptionNetwork.fromRuntime("""
            mode: direct
            mixed-port: 18081
            dns: {fake-ip-range: 198.19.0.1/16, fake-ip-range6: 'fd00:2026::/48'}
        """.trimIndent())
        val url = URL(null, "https://subscription.example/profile", object : URLStreamHandler() {
            override fun openConnection(url: URL): URLConnection = error("Expected an explicit SOCKS proxy")

            override fun openConnection(url: URL, proxy: Proxy): URLConnection {
                assertEquals("subscription.example", url.host)
                assertEquals(Proxy.Type.SOCKS, proxy.type())
                assertEquals(InetSocketAddress("127.0.0.1", 18081), proxy.address())
                return object : HttpURLConnection(url) {
                    override fun connect() = Unit
                    override fun disconnect() = Unit
                    override fun usingProxy() = true
                }
            }
        })
        assertTrue(route.open(url).usingProxy())
        assertEquals(listOf("198.19.0.1/16", "fd00:2026::/48"), route.fakeRanges)
    }

    @Test fun stoppedCoreUsesSystemNetworkingForDoh() {
        val url = URL(null, "https://cloudflare-dns.com/dns-query", object : URLStreamHandler() {
            override fun openConnection(url: URL): URLConnection =
                object : HttpURLConnection(url) {
                    override fun connect() = Unit
                    override fun disconnect() = Unit
                    override fun usingProxy() = false
                }

            override fun openConnection(url: URL, proxy: Proxy): URLConnection =
                error("The system connection must choose its own route")
        })
        var stopped = true
        val route = SubscriptionNetwork.systemRoute { stopped }
        assertEquals(url, route.open(url).url)
        stopped = false
        assertThrows(IllegalStateException::class.java) { route.open(url) }
        assertTrue(SubscriptionNetwork.isFakeAddress(InetAddress.getByName("198.18.0.2"), route.fakeRanges))
    }

    @Test fun missingOrInvalidMixedPortDoesNotFallBackToAnotherPort() {
        assertThrows(IllegalStateException::class.java) { SubscriptionNetwork.fromRuntime("mode: direct") }
        assertThrows(IllegalStateException::class.java) { SubscriptionNetwork.fromRuntime("mixed-port: 0") }
    }

    @Test fun readsDnsAliasesAndExcludesFakeAddressesByConfiguredCidr() {
        val response = """
            {"Status":0,"Answer":[
              {"name":"entry.example.","type":5,"data":"alias.example."},
              {"name":"alias.example.","type":1,"data":"198.19.2.3"},
              {"name":"alias.example.","type":1,"data":"192.0.2.1"},
              {"name":"unrelated.example.","type":1,"data":"192.0.2.99"}
            ]}
        """.trimIndent()
        val ranges = listOf("198.19.0.1/16", "fd00:2026::/48")
        val addresses = SubscriptionNetwork.readAnswers(response, "entry.example", 1)
        assertEquals(listOf("198.19.2.3", "192.0.2.1"), addresses.map { it.hostAddress })
        assertEquals(listOf("192.0.2.1"), addresses.filterNot { SubscriptionNetwork.isFakeAddress(it, ranges) }.map { it.hostAddress })
        assertTrue(SubscriptionNetwork.isFakeAddress(InetAddress.getByName("fd00:2026::1"), ranges))
        assertFalse(SubscriptionNetwork.isFakeAddress(InetAddress.getByName("fd00:2027::1"), ranges))
        assertTrue(SubscriptionNetwork.readAnswers("""{"Status":3}""", "entry.example", 1).isEmpty())
    }
}
