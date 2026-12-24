package com.liuyihtu.mclash

import org.junit.Assert.*
import org.junit.Test
import org.yaml.snakeyaml.Yaml

class RootRuntimeConfigTest {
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
        val runtime = Yaml().load<Map<String, Any>>(RootRuntimeConfig.build(source, false, ipv6 = true))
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
        val runtime = org.yaml.snakeyaml.Yaml().load<Map<String, Any>>(RootRuntimeConfig.build(content, false))
        assertEquals(listOf("DOMAIN,enabled.example,DIRECT", "match,DIRECT"), runtime["rules"])
    }

    @Test fun runtimeFiltersDisabledRuleProvidersAndStripsFlag() {
        val content = """
            rule-providers:
              active:
                type: http
                behavior: domain
                format: mrs
                url: https://example.org/a.mrs
                mclash-disabled: false
              disabled:
                type: http
                behavior: domain
                format: mrs
                url: https://example.org/b.mrs
                mclash-disabled: true
            rules: ['RULE-SET,active,DIRECT', 'MATCH,DIRECT']
        """.trimIndent()
        val runtime = Yaml().load<Map<String, Any>>(RootRuntimeConfig.build(content, false))
        val providers = runtime["rule-providers"] as Map<*, *>
        assertEquals(setOf("active"), providers.keys)
        val active = providers["active"] as Map<*, *>
        assertFalse(active.containsKey("mclash-disabled"))
        assertEquals(DefaultGeoxUrl.ENTRIES, runtime["geox-url"])

        val customSource = """
            geox-url:
              geoip: https://mirror.example/geoip.dat
            rules: ['MATCH,DIRECT']
        """.trimIndent()
        val customRuntime = Yaml().load<Map<String, Any>>(RootRuntimeConfig.build(customSource, false))
        assertEquals(mapOf("geoip" to "https://mirror.example/geoip.dat"), customRuntime["geox-url"])

        val referencedDisabled = """
            dns:
              nameserver-policy:
                'rule-set:dns-ref': ['223.5.5.5']
            rule-providers:
              rule-ref:
                type: http
                behavior: domain
                format: mrs
                url: https://example.org/r.mrs
                mclash-disabled: true
              dns-ref:
                type: http
                behavior: domain
                format: mrs
                url: https://example.org/d.mrs
                mclash-disabled: true
              unused:
                type: http
                behavior: domain
                format: mrs
                url: https://example.org/u.mrs
                mclash-disabled: true
            rules:
              - RULE-SET,rule-ref,DIRECT
              - MATCH,DIRECT
        """.trimIndent()
        val keptRuntime = Yaml().load<Map<String, Any>>(RootRuntimeConfig.build(referencedDisabled, false))
        val keptProviders = keptRuntime["rule-providers"] as Map<*, *>
        assertEquals(setOf("rule-ref", "dns-ref"), keptProviders.keys)
        assertTrue(keptProviders.values.all { !(it as Map<*, *>).containsKey("mclash-disabled") })
    }

    @Test fun defaultTunStackIsMips() {
        val runtime = Yaml().load<Map<String, Any>>(RootRuntimeConfig.build("proxies: []\n", false, tun = true))
        assertEquals("mips", (runtime["tun"] as Map<*, *>)["stack"])
    }

    @Test fun ipv6EnablesDualStackDnsAndLoopbackOnlyTransparentListener() {
        val config = Yaml().load<Map<String, Any>>(RootRuntimeConfig.build("rules: ['MATCH,DIRECT']", false, ipv6 = true))
        assertEquals(true, config["ipv6"])
        val dns = config["dns"] as Map<*, *>
        assertEquals(true, dns["ipv6"])
        assertEquals("[::]:11053", dns["listen"])
        assertEquals("127.0.0.1", config["bind-address"])
        val listener = (config["listeners"] as List<*>).first() as Map<*, *>
        assertEquals("::1", listener["listen"])
        assertEquals("tproxy", listener["type"])
        assertEquals(17894, listener["port"])
        assertEquals(true, listener["udp"])
        val dnsListener = (config["listeners"] as List<*>)[1] as Map<*, *>
        val dnsProxy = (config["proxies"] as List<*>).last() as Map<*, *>
        assertEquals(17895, dnsListener["port"])
        assertEquals(dnsProxy["name"], dnsListener["proxy"])
        assertEquals("dns", dnsProxy["type"])
    }

    @Test fun rememberedDashboardModeSurvivesRuntimeRegeneration() {
        val source = "mode: rule\nproxies: []\nrules: ['MATCH,DIRECT']"
        for (mode in listOf("global", "direct", "rule")) {
            val runtime = Yaml().load<Map<String, Any>>(RootRuntimeConfig.build(source, false, mode))
            assertEquals(mode, runtime["mode"])
            assertEquals(listOf("MATCH,DIRECT"), runtime["rules"])
        }
        val invalid = Yaml().load<Map<String, Any>>(RootRuntimeConfig.build(source, false, "invalid"))
        assertEquals("rule", invalid["mode"])
        val unchanged = Yaml().load<Map<String, Any>>(RootRuntimeConfig.build(source, false))
        assertEquals("rule", unchanged["mode"])
    }

    @Test fun runtimeOverridesConflictingListenersButRetainsRoutingAndUpstreamDns() {
        val source = """
            mixed-port: 9999
            tproxy-port: 8888
            tun: {enable: true, auto-route: true}
            listeners: [{name: public, type: mixed, port: 7777, listen: 0.0.0.0}]
            external-controller-tls: 0.0.0.0:4443
            external-controller-unix: /tmp/core.sock
            external-ui-url: https://example.com/ui.zip
            routing-mark: 123
            secret: imported-secret
            dns:
              enable: false
              listen: 0.0.0.0:53
              ipv6: true
              enhanced-mode: fake-ip
              nameserver: [https://dns.example/dns-query]
              default-nameserver: [8.8.8.8]
              nameserver-policy: {example.com: 1.1.1.1}
            proxies: [{name: a, type: socks5, server: example.com, port: 1080}]
            rules: [MATCH,a]
        """.trimIndent()
        val runtime = Yaml().load<Map<String, Any>>(RootRuntimeConfig.build(source, false))
        assertFalse(runtime.containsKey("tun"))
        assertFalse(runtime.containsKey("listeners"))
        assertFalse(runtime.containsKey("external-controller-tls"))
        assertFalse(runtime.containsKey("external-controller-unix"))
        assertFalse(runtime.containsKey("external-ui-url"))
        assertEquals(RootRuntimeConfig.TPROXY_PORT, runtime["tproxy-port"])
        assertEquals("127.0.0.1", runtime["bind-address"])
        assertEquals("", runtime["secret"])
        assertEquals("dashboard", runtime["external-ui"])
        assertEquals("127.0.0.1:9090", runtime["external-controller"])
        assertEquals(listOf("MATCH", "a"), runtime["rules"])
        val dns = runtime["dns"] as Map<*, *>
        assertEquals(listOf("https://dns.example/dns-query"), dns["nameserver"])
        assertEquals(mapOf("example.com" to "1.1.1.1"), dns["nameserver-policy"])
        assertEquals("0.0.0.0:${RootRuntimeConfig.DNS_PORT}", dns["listen"])
        assertEquals(false, dns["ipv6"])
        assertEquals("redir-host", dns["enhanced-mode"])
        assertEquals(listOf("8.8.8.8"), dns["default-nameserver"])
    }

    @Test fun missingDnsGetsUsableLocalResolver() {
        val text = RootRuntimeConfig.build("rules: ['MATCH,DIRECT']", true)
        assertTrue(text.contains("# Generated by Mclash Root; IPv4 TProxy, local device only.\nmixed-port:"))
        assertFalse(text.startsWith("\n"))
        val runtime = Yaml().load<Map<String, Any>>(text)
        val dns = runtime["dns"] as Map<*, *>
        assertEquals(true, dns["enable"])
        assertEquals(listOf("114.114.114.114"), dns["nameserver"])
        assertEquals("debug", runtime["log-level"])
    }

    @Test fun runtimePreservesMclashMetadataWithBomAndWindowsLineEndings() {
        val metadata = """
            # Mclash 全局链路: {"front":["wap"]}
            # Mclash 节点链路: {"CN北京LTˇ⁴A-x1":"wap","🇰🇷 韩国80":"wap"}
            # Mclash HTTP/WS Host: "gw.alicdn.com"
            # Mclash 国内正则: "北京|广州"
            # Mclash 国外正则: "日本B|韩国"
            # Mclash 代理组正则: {"🚀 国内":"北京|广州","🌍 国外":"日本B|韩国","测速":"^JP"}
            # Mclash 手动节点: ["wap","🇰🇷 韩国80","🇨🇳 广州443"]
            # Mclash 链路代理组: {"Chain":["wap"]}
        """.trimIndent()
        val source = metadata + "\n" + """
            proxies: [{name: wap, type: http, server: example.com, port: 80}]
            rules: ['MATCH,wap']
            description: |
              # Mclash 国内正则: "literal text, not metadata"
        """.trimIndent()
        val text = RootRuntimeConfig.build("\uFEFF" + source.replace("\n", "\r\n"), false)
        val expected = listOf(6, 2, 1, 7, 5).joinToString("\n") { metadata.lines()[it].replace("# Mclash 节点链路: ", "# Mclash 链式节点 1: ") }
        assertTrue(text.startsWith("$expected\n"))
        val banner = "# Generated by Mclash Root; IPv4 TProxy, local device only."
        assertTrue(text.contains("$banner\nmixed-port:"))
        assertTrue(text.indexOf("rules:") < text.indexOf(banner))
        assertTrue(text.indexOf("dns:") < text.indexOf(banner))
        val runtime = Yaml().load<Map<String, Any>>(text)
        assertEquals(listOf("MATCH,wap"), runtime["rules"])
        assertEquals("wap", ((runtime["proxies"] as List<*>).single() as Map<*, *>)["name"])
        assertEquals("# Mclash 国内正则: \"literal text, not metadata\"", runtime["description"])
        // Rebuilding a runtime copy must not duplicate the metadata.
        val rebuilt = RootRuntimeConfig.build(text, true)
        assertEquals(expected.lines(), rebuilt.lines().filter { it.startsWith("# Mclash ") })
        assertEquals(1, rebuilt.lines().count { it == banner })
    }

    @Test(expected = Exception::class) fun ambiguousDuplicateSettingsAreRejected() {
        RootRuntimeConfig.build("dns: {}\ndns: {enable: false}", false)
    }
}
