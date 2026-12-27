package com.liuyihtu.mclash

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Test
import org.yaml.snakeyaml.Yaml

class GroupProxyChainsTest {
    private val source = """
        proxies:
        - {name: Exit, type: socks5, server: 127.0.0.1, port: 4001}
        - {name: Front, type: socks5, server: 127.0.0.1, port: 4002}
        proxy-groups:
        - {name: Work, type: select, proxies: [Exit], mclash-chain-upstream: Relay}
        - {name: Shared, type: select, proxies: [Exit]}
        - {name: Relay, type: select, proxies: [Front]}
        rules: ['MATCH,Work']
    """.trimIndent()

    @Test
    fun materializesTheSameScopedChainForVpnTunAndTproxy() {
        for (runtimeYaml in listOf(
            VpnDnsRuntime.build(source, false),
            RootRuntimeConfig.build(source, debug = false, tun = true),
            RootRuntimeConfig.build(source, debug = false, tun = false),
        )) {
            val runtime = Yaml().load<Map<String, Any?>>(runtimeYaml)
            val nodes = (runtime["proxies"] as List<*>).filterIsInstance<Map<*, *>>().associateBy { it["name"] }
            val groups = (runtime["proxy-groups"] as List<*>).filterIsInstance<Map<*, *>>().associateBy { it["name"] }
            val alias = (groups.getValue("Work")["proxies"] as List<*>).single()
            assertEquals("Relay", nodes.getValue(alias)["dialer-proxy"])
            assertNull(nodes.getValue("Exit")["dialer-proxy"])
            assertEquals(listOf("Exit"), groups.getValue("Shared")["proxies"])
            assertFalse(groups.getValue("Work").containsKey(GROUP_CHAIN_UPSTREAM_KEY))
        }
    }

    @Test(expected = IllegalArgumentException::class)
    fun rejectsAnIndirectLoop() {
        VpnDnsRuntime.build(source.replace("proxies: [Front]", "proxies: [Work]"), false)
    }

    @Test
    fun refreshPreservesTheChainAndUsesUpdatedNodeSettings() {
        val saved = source.replace("mclash-chain-upstream: Relay", "mclash-chain-upstream: Front")
        val subscription = """
            proxies:
            - {name: Exit, type: socks5, server: 127.0.0.1, port: 4011}
            - {name: Front, type: socks5, server: 127.0.0.1, port: 4012}
        """.trimIndent()
        val rebuilt = SubscriptionConfig.build(source, subscription, previousConfig = saved)
        val runtime = Yaml().load<Map<String, Any?>>(VpnDnsRuntime.build(rebuilt, false))
        val alias = (runtime["proxies"] as List<*>).filterIsInstance<Map<*, *>>()
            .single { it["dialer-proxy"] == "Front" }
        assertEquals(4011, alias["port"])
    }
}
