package com.liuyihtu.mclash

import org.junit.Assert.*
import org.junit.Test
import org.yaml.snakeyaml.Yaml

class VpnDnsRuntimeTest {
    @Test fun runtimeFiltersDisabledGroupsButKeepsProtectedGroups() {
        val source = """
            mclash-default-groups-version: 1
            proxy-groups:
            - {name: 🚀 国内, type: select, proxies: [DIRECT], mclash-disabled: true}
            - {name: 🌍 国外, type: select, proxies: [DIRECT]}
            - {name: AI 服务, type: select, proxies: [🌍 国外], mclash-disabled: true}
            - {name: YouTube, type: select, proxies: [🌍 国外]}
            - {name: Telegram, type: select, proxies: [🌍 国外], mclash-disabled: true}
            rules: ['MATCH,🌍 国外']
        """.trimIndent()
        val runtime = Yaml().load<Map<String, Any>>(VpnDnsRuntime.build(source, false))
        val groups = (runtime["proxy-groups"] as List<*>).filterIsInstance<Map<*, *>>()
        assertEquals(listOf("🚀 国内", "🌍 国外", "YouTube", "GLOBAL"), groups.map { it["name"] })
        assertTrue(groups.none { it.containsKey("mclash-disabled") })
        assertFalse(runtime.containsKey("mclash-default-groups-version"))
        assertEquals(listOf("MATCH,🌍 国外"), runtime["rules"])
        val globalMembers = groups.last()["proxies"] as List<*>
        assertFalse(globalMembers.contains("AI 服务"))
        assertFalse(globalMembers.contains("Telegram"))
    }

    @Test fun runtimeOmitsDisabledRulesButKeepsMatch() {
        val content = """
            rules:
            - DOMAIN,enabled.example,DIRECT
            - mclash-disabled: DOMAIN,disabled.example,missing
            - mclash-disabled: match,DIRECT
        """.trimIndent()
        val runtime = org.yaml.snakeyaml.Yaml().load<Map<String, Any>>(VpnDnsRuntime.build(content, false))
        assertEquals(listOf("DOMAIN,enabled.example,DIRECT", "match,DIRECT"), runtime["rules"])
    }

    @Test fun runtimeFiltersDisabledRuleProvidersAndRemovesEmptyMap() {
        val content = """
            rule-providers:
              only-disabled:
                type: http
                behavior: domain
                format: mrs
                url: https://example.org/b.mrs
                mclash-disabled: true
            rules: ['MATCH,DIRECT']
        """.trimIndent()
        val runtime = Yaml().load<Map<String, Any>>(VpnDnsRuntime.build(content, false))
        assertFalse(runtime.containsKey("rule-providers"))
        assertEquals(DefaultGeoxUrl.ENTRIES, runtime["geox-url"])

        val customSource = """
            geox-url:
              geosite: https://mirror.example/geosite.dat
            rules: ['MATCH,DIRECT']
        """.trimIndent()
        val customRuntime = Yaml().load<Map<String, Any>>(VpnDnsRuntime.build(customSource, false))
        assertEquals(mapOf("geosite" to "https://mirror.example/geosite.dat"), customRuntime["geox-url"])
    }

    @Test fun preservesDnsPoliciesAndRulesWithOneComment() {
        val original = """
            # Mclash VMess HTTP/WS Host: "front.example"
            # Mclash 国内正则: 测试
            mode: global
            dns:
              enable: false
              ipv6: false
              enhanced-mode: fake-ip
              nameserver: [https://dns.alidns.com/dns-query]
              nameserver-policy: {+.qq.com: 223.5.5.5}
            proxies: [{name: Mclash 内部 DNS, type: direct}]
            rules: [MATCH,DIRECT]
        """.trimIndent()
        val output = VpnDnsRuntime.build(original, true)
        assertEquals(listOf("# Mclash VMess HTTP/WS Host: \"front.example\""), output.lines().filter { it.startsWith("#") })
        val map = Yaml().load<Map<String, Any>>(output)
        val dns = map["dns"] as Map<*, *>
        assertEquals(true, dns["enable"])
        assertEquals(true, dns["ipv6"])
        assertEquals("fake-ip", dns["enhanced-mode"])
        assertEquals(listOf("https://dns.alidns.com/dns-query"), dns["nameserver"])
        assertEquals(mapOf("+.qq.com" to "223.5.5.5"), dns["nameserver-policy"])
        assertEquals("global", map["mode"])
        assertEquals(listOf("MATCH", "DIRECT"), map["rules"])
        val listener = (map["listeners"] as List<*>).single() as Map<*, *>
        assertEquals("Mclash 内部 DNS 1", listener["proxy"])
        assertEquals(true, listener["udp"])
        assertEquals("127.0.0.1", listener["listen"])
    }
    @Test fun addsResolverForConfigWithoutDns() {
        val map = Yaml().load<Map<String, Any>>(VpnDnsRuntime.build("mode: direct\n", false))
        val dns = map["dns"] as Map<*, *>
        assertEquals(false, dns["ipv6"])
        assertTrue((dns["nameserver"] as List<*>).isNotEmpty())
        assertEquals("direct", map["mode"])
    }
    @Test fun keepsInternalResolverOutOfAutomaticAndGlobalGroups() {
        val source = """
            proxies: [{name: test-node, type: direct}]
            proxy-groups: [{name: automatic, type: url-test, include-all-proxies: true, exclude-filter: blocked}]
        """.trimIndent()
        val map = Yaml().load<Map<String, Any>>(VpnDnsRuntime.build(source, true))
        val groups = map["proxy-groups"] as List<*>
        val automatic = groups[0] as Map<*, *>
        assertEquals("blocked`^Mclash 内部 DNS$", automatic["exclude-filter"])
        val global = groups[1] as Map<*, *>
        assertEquals(listOf("DIRECT", "REJECT", "test-node", "automatic"), global["proxies"])
        assertFalse((global["proxies"] as List<*>).contains("Mclash 内部 DNS"))
    }
    @Test(expected = IllegalArgumentException::class)
    fun refusesReservedPortCollision() {
        VpnDnsRuntime.build("listeners: [{name: existing, type: socks, port: 7891}]", true)
    }
}
