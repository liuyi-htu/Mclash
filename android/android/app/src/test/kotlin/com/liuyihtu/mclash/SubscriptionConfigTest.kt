package com.liuyihtu.mclash

import org.junit.Assert.*
import org.junit.Test
import org.yaml.snakeyaml.Yaml
import java.io.File

class SubscriptionConfigTest {
    @Test fun refreshMatchesOnlyExplicitRegionalGroupsAndRejectsCycles() {
        val source = "proxies: [{name: 国内节点, type: http}, {name: JP, type: http}]"
        val initialized = SubscriptionConfig.build(template, source)
        fun filters(content: String, metadata: String) = metadata + "\n" +
            content.lineSequence().filterNot { it.startsWith("# Mclash 代理组正则: ") }.joinToString("\n")
        val configured = filters(initialized, """# Mclash 代理组正则: {"🚀 国内":"国外","🌍 国外":"","🧠 AI 服务":"国内|国外"}""")
        val updated = SubscriptionConfig.build(template, source.replace("JP", "JP2"), configured)
        val output = Yaml().load<Map<String, Any?>>(updated)
        val groups = (output["proxy-groups"] as List<*>).filterIsInstance<Map<*, *>>()
            .associate { it["name"] to it["proxies"] }
        assertEquals(listOf("DIRECT", "🌍 国外"), groups["🚀 国内"])
        assertEquals(listOf("国内节点", "JP2"), groups["🌍 国外"])
        assertEquals(listOf("🚀 国内", "🌍 国外", "国内节点"), groups["🧠 AI 服务"])
        val cyclic = filters(configured, """# Mclash 代理组正则: {"🚀 国内":"国外","🌍 国外":"国内"}""")
        assertTrue(runCatching { SubscriptionConfig.build(template, source, cyclic) }.isFailure)
    }

    @Test fun refreshKeepsOptionalGroupChoicesAndPreservesLegacyMigration() {
        val yaml = Yaml()
        val subscription = "proxies: [{name: JP, type: http, server: example.org, port: 80}]"
        fun read(content: String) = yaml.load<MutableMap<String, Any?>>(content)
        fun groups(config: Map<String, Any?>) = (config["proxy-groups"] as List<*>)
            .filterIsInstance<Map<*, *>>().associateBy { it["name"] }
        val initial = read(SubscriptionConfig.build(template, subscription))
        assertEquals(true, groups(initial).getValue("🎬 YouTube")["mclash-disabled"])
        val collision = read(SubscriptionConfig.build(template, subscription.replace("JP", "🎬 YouTube")))
        assertFalse(groups(collision).containsKey("🎬 YouTube"))
        assertEquals("🎬 YouTube", ((collision["proxies"] as List<*>).single() as Map<*, *>)["name"])
        initial["proxy-groups"] = groups(initial).values
            .filter { it["name"] != "✈️ Telegram" }.map {
                if (it["name"] == "🎬 YouTube") it - "mclash-disabled" else it
            }
        val refreshed = read(SubscriptionConfig.build(template, subscription, yaml.dump(initial)))
        assertFalse(groups(refreshed).getValue("🎬 YouTube").containsKey("mclash-disabled"))
        assertFalse(groups(refreshed).containsKey("✈️ Telegram"))
        assertTrue(refreshed.containsKey(DEFAULT_GROUPS_VERSION_KEY))
        val legacy = initial.toMutableMap().apply { remove(DEFAULT_GROUPS_VERSION_KEY) }
        val refreshedLegacy = read(SubscriptionConfig.build(template, subscription, yaml.dump(legacy)))
        assertFalse(refreshedLegacy.containsKey(DEFAULT_GROUPS_VERSION_KEY))
    }

    @Test fun attachingAirportRetainsLocalNodesProvidersAndRulesOnRefresh() {
        val local = """
            proxies: [{name: Local, type: http, server: local.example, port: 80}]
            proxy-providers: {Own: {type: file, path: ./own.yaml}}
            proxy-groups: [{name: Select, type: select, use: [Own], proxies: [Local]}]
            rules: ['MATCH,Select']
        """.trimIndent()
        val source = "proxies: [{name: Remote, type: http, server: remote.example, port: 80}]"
        val yaml = Yaml()
        val marked = SubscriptionConfig.markLocalNodes(local)
        assertEquals(marked, SubscriptionConfig.markLocalNodes(marked))
        assertEquals(
            SubscriptionConfig.SourceResolution.Resolved(emptyList()),
            SubscriptionConfig.resolveSources(marked, SubscriptionConfig.CacheRead(SubscriptionConfig.CacheStatus.EMPTY), listOf("a")),
        )
        val initial = SubscriptionConfig.build(template, source, local, retainExistingNodes = true)
        val refreshed = SubscriptionConfig.build(template, source.replace("Remote", "New"), initial)

        for ((content, airportNode) in listOf(initial to "Remote", refreshed to "New")) {
            val config = yaml.load<Map<String, Any>>(content)
            val original = yaml.load<Map<String, Any>>(local)
            assertEquals(original["proxy-providers"], config["proxy-providers"])
            assertEquals(original["proxy-groups"], config["proxy-groups"])
            assertEquals(original["rules"], config["rules"])
            assertEquals(listOf("Local", airportNode), (config["proxies"] as List<*>).map { (it as Map<*, *>)["name"] })
        }
    }

    @Test fun refreshRetainsOptionalRuleOrderAndEnabledState() {
        val subscription = "proxies: [{name: JP, type: http, server: example.org, port: 80}]"
        val yaml = Yaml()
        val initial = yaml.load<Map<String, Any>>(SubscriptionConfig.build(template, subscription)).toMutableMap()
        val rules = (initial["rules"] as List<*>).toMutableList()
        val ads = "RULE-SET,geosite-ads,REJECT"
        val github = mapOf("mclash-disabled" to "RULE-SET,geosite-github,🌍 国外")
        assertEquals(mapOf("mclash-disabled" to ads), rules.first())
        assertTrue(rules.remove(github))
        rules[0] = ads
        rules.add(1, github)
        rules.add(2, "DOMAIN,custom.example,DIRECT")
        initial["rules"] = rules
        val refreshed = SubscriptionConfig.build(template, subscription, yaml.dump(initial))
        assertEquals(rules, yaml.load<Map<String, Any>>(refreshed)["rules"])
        val runtime = yaml.load<Map<String, Any>>(VpnDnsRuntime.build(refreshed, false))
        assertEquals(rules.filterIsInstance<String>(), runtime["rules"])
    }

    @Test fun refreshKeepsDisabledRulesWhenTheirNodeDisappears() {
        val old = "proxies: [{name: Old, type: http, server: example.org, port: 80}]"
        val next = "proxies: [{name: New, type: http, server: example.org, port: 80}]"
        val initial = SubscriptionConfig.build(template, old)
        val source = initial.substringBefore("\nrules:") +
            "\nrules:\n- DOMAIN,custom.example,DIRECT\n" +
            "- mclash-disabled: DOMAIN,disabled.example,Old\n- MATCH,DIRECT\n"
        val refreshed = SubscriptionConfig.build(template, next, source)
        val yaml = Yaml().load<Map<String, Any>>(refreshed)
        assertEquals(listOf("DOMAIN,custom.example,DIRECT",
            mapOf("mclash-disabled" to "DOMAIN,disabled.example,Old"), "MATCH,DIRECT"), yaml["rules"])
    }

    @Test fun builtinPoliciesSurviveRepeatedSubscriptionRefresh() {
        val subscription = "proxies: [{name: JP, type: http, server: example.org, port: 80}]"
        for (builtins in listOf(emptyList(), listOf("DIRECT"), listOf("REJECT"), listOf("DIRECT", "REJECT"))) {
            val direct = "DIRECT" in builtins
            val reject = "REJECT" in builtins
            var previous = "# Mclash 代理组 DIRECT: {\"🌍 国外\":$direct}\n" +
                "# Mclash 代理组 REJECT: {\"🌍 国外\":$reject}\n" + template
            repeat(2) {
                previous = SubscriptionConfig.build(template, subscription, previous)
                val config = Yaml().load<Map<String, Any>>(previous)
                val group = (config["proxy-groups"] as List<Map<String, Any>>).first { it["name"] == "🌍 国外" }
                assertEquals(builtins + "JP", group["proxies"])
                assertTrue(previous.contains("# Mclash 代理组 REJECT:"))
            }
        }
    }

    @Test fun ipFilterClassifiesLiteralAddresses() {
        assertTrue(GroupIpFilter.matches("example.org", null))
        assertTrue(GroupIpFilter.matches("8.8.8.8", "ipv4"))
        assertTrue(GroupIpFilter.matches("::ffff:192.168.1.2", "ipv6"))
        assertTrue(GroupIpFilter.matches("[fe80::1%eth0]", "ipv6"))
        assertTrue(GroupIpFilter.matches("100.64.1.2", "xxx.*"))
        assertFalse(GroupIpFilter.matches("example.org", "ipv4"))
        assertFalse(GroupIpFilter.matches("99.168.1.2", "xxx.*"))
        assertFalse(GroupIpFilter.matches("2001:::2", "ipv6"))
        assertFalse(GroupIpFilter.matches("256.0.0.1", "xxx.*"))
        assertFalse(GroupIpFilter.matches("010.0.0.1", "xxx.*"))
    }

    @Test fun ipFilterUsesServerAddressesOnRepeatedRefresh() {
        val ipComment = """# Mclash 代理组 IP 筛选: {"🌍 国外":"xxx.*"}"""
        val regexComment = """# Mclash 代理组正则: {"🌍 国外":"^Keep"}"""
        val subscription = """
            proxies:
              - {name: Keep IPv6, type: http, server: "2001:db8::1", port: 80}
              - {name: Keep IPv4, type: http, server: 192.168.1.2, port: 80}
              - {name: Keep short IPv4, type: http, server: 99.168.1.2, port: 80}
              - {name: Keep domain, type: http, server: example.org, port: 80}
              - {name: Skip IPv4, type: http, server: 192.168.1.3, port: 80}
        """.trimIndent()
        val base = template.lineSequence().filterNot { it.startsWith("# Mclash 国外正则: ") }.joinToString("\n")
        val directOff = """# Mclash 代理组 DIRECT: {"🌍 国外":false}"""
        var previous = "$ipComment\n$regexComment\n$directOff\n$base"
        repeat(2) {
            previous = SubscriptionConfig.build(template, subscription, previous)
            val config = Yaml().load<Map<String, Any>>(previous)
            val group = (config["proxy-groups"] as List<*>).filterIsInstance<Map<*, *>>()
                .first { it["name"] == "🌍 国外" }
            assertEquals(listOf("Keep IPv4"), group["proxies"])
            assertTrue(previous.contains(ipComment))
        }
    }

    @Test fun multiplePortsSurviveSubscriptionRefresh() {
        val ipComment = """# Mclash 代理组 IP 筛选: {"🌍 国外":"port:80,443"}"""
        assertTrue(GroupIpFilter.matches("example.org", "port80", 80))
        assertFalse(GroupIpFilter.matches("example.org", "port80", 443))
        assertFalse(GroupIpFilter.isActive("port:80,0"))
        assertFalse(GroupIpFilter.isActive("port:80,65536"))
        assertFalse(GroupIpFilter.isActive("port:80,"))
        val regexComment = """# Mclash 代理组正则: {"🌍 国外":"^Keep"}"""
        val directOff = """# Mclash 代理组 DIRECT: {"🌍 国外":false}"""
        val base = template.lineSequence().filterNot { it.startsWith("# Mclash 国外正则: ") }.joinToString("\n")
        val subscription = """
            proxies:
              - {name: Keep domain, type: http, server: example.org, port: 80}
              - {name: Keep IPv6, type: http, server: "::1", port: "443"}
              - {name: Keep IPv4, type: http, server: 192.0.2.1, port: 8080}
              - {name: Skip, type: http, server: example.org, port: 80}
        """.trimIndent()
        var previous = "$ipComment\n$regexComment\n$directOff\n$base"
        repeat(2) {
            previous = SubscriptionConfig.build(template, subscription, previous)
            val config = Yaml().load<Map<String, Any>>(previous)
            val group = (config["proxy-groups"] as List<*>).filterIsInstance<Map<*, *>>()
                .first { it["name"] == "🌍 国外" }
            assertEquals(listOf("Keep domain", "Keep IPv6"), group["proxies"])
            assertTrue(previous.contains(ipComment))
        }
    }

    private val template = File("../../../assets/default-config.yaml").readText()

    @Test fun generatedAirportPathsHaveNoOptionalSlashEscapes() {
        val source = """
            proxies:
              - {name: Node, type: vmess, server: example.org, port: 80, uuid: test, network: http, http-opts: {path: ["/"]}}
              - {name: WS, type: vmess, server: example.org, port: 80, uuid: test, network: ws, ws-opts: {path: "/ws"}}
        """.trimIndent()
        var previous: String? = null
        repeat(3) {
            val generated = SubscriptionConfig.build(template, source, previous)
            assertFalse(generated.contains("\\/"))
            val nodes = Yaml().load<Map<String, Any>>(generated)["proxies"] as List<*>
            assertEquals(listOf("/"), ((nodes[0] as Map<*, *>)["http-opts"] as Map<*, *>)["path"])
            assertEquals("/ws", ((nodes[1] as Map<*, *>)["ws-opts"] as Map<*, *>)["path"])
            previous = generated
        }
    }

    @Test fun extractsOriginalNodesBeforeLocalOverrides() {
        val source = """
            proxies:
              - {name: Entry, type: http, server: entry.example, port: 80, dialer-proxy: Airport, udp: true, custom: {value: [1, false]}}
              - {name: Exit, type: vmess, server: exit.example, network: ws, dialer-proxy: Entry, ws-opts: {headers: {Host: original.example}}}
            proxy-groups: [{name: Airport, type: select, proxies: [Entry]}, {name: Entry, type: select, proxies: [DIRECT]}]
            dns: {enable: false}
            rules: ['MATCH,Airport']
            rule-providers: {remote: {type: http}}
        """.trimIndent()
        val original = Yaml().load<Map<String, Any>>(source)["proxies"] as List<Map<String, Any>>
        val expected = original.mapIndexed { index, node -> node.toMutableMap().apply { if (index == 0) remove("dialer-proxy") } }
        val raw = SubscriptionConfig.mergeSources(listOf(source))
        assertEquals(mapOf("proxies" to expected), Yaml().load<Map<String, Any>>(raw))
        assertEquals(raw, SubscriptionConfig.mergeSources(listOf(raw)))
        val merged = Yaml().load<Map<String, Any>>(SubscriptionConfig.mergeSources(listOf(source, source)))["proxies"] as List<Map<String, Any>>
        assertNull(merged[0]["dialer-proxy"])
        assertEquals("¹^Entry", merged[1]["dialer-proxy"])
        assertEquals("²^Entry", merged[3]["dialer-proxy"])
        val local = "# Mclash HTTP/WS Host: \"override.example\"\n" + template
        val result = Yaml().load<Map<String, Any>>(SubscriptionConfig.build(local, source))
        val nodes = result["proxies"] as List<Map<String, Any>>
        assertEquals(expected[0], nodes[0])
        assertEquals("Entry", nodes[1]["dialer-proxy"])
        assertEquals(mapOf("headers" to mapOf("Host" to "override.example")), nodes[1]["ws-opts"])
        assertEquals(Yaml().load<Map<String, Any>>(template)["dns"], result["dns"])
        assertEquals(Yaml().load<Map<String, Any>>(template)["rules"], result["rules"])
    }

    @Test fun refreshPreservesDirectPreferences() {
        val previous = """
            # Mclash 代理组正则: {"Enabled":"JP","Disabled":"JP"}
            # Mclash 代理组 DIRECT: {"Enabled":true,"Disabled":false}
            proxies: [{name: JP, type: http}]
            proxy-groups:
              - {name: Enabled, type: select, proxies: [DIRECT, JP]}
              - {name: Disabled, type: select, proxies: [JP]}
            rules: ['MATCH,Enabled']
        """.trimIndent()
        val result = SubscriptionConfig.build(template, "proxies: [{name: JP2, type: http}]", previous)
        val groups = (Yaml().load<Map<String, Any>>(result)["proxy-groups"] as List<*>).filterIsInstance<Map<*, *>>()
        assertEquals(listOf("DIRECT", "JP2"), groups[0]["proxies"])
        assertEquals(listOf("JP2"), groups[1]["proxies"])
        assertTrue(result.contains("# Mclash 代理组 DIRECT: {\"Enabled\":true,\"Disabled\":false}"))
        assertThrows(IllegalArgumentException::class.java) {
            SubscriptionConfig.build(template, "proxies: [{name: US, type: http}]", previous)
        }
    }

    @Test fun linksNormalizeAndValidateEveryUrl() {
        assertEquals(listOf("https://example.org/a", "https://example.org/b"),
            SubscriptionConfig.links(" https://example.org/a\r\n\r\nhttps://example.org/b\nhttps://example.org/a "))
        assertThrows(IllegalArgumentException::class.java) { SubscriptionConfig.links("https://example.org/a\nfile:///tmp/a") }
    }

    @Test fun migratesLegacyAirportReferencesAndKeepsTheirAirportAfterReorder() {
        val linkA = "https://example.org/a"
        val linkB = "https://example.org/b"
        val previous = """
            # Mclash 代理组正则: {"First":"^¹\\^"}
            # Mclash 手动节点: ["1-Manual"]
            # Mclash 节点链路: {"1-Same":"2-Same"}
            proxies:
              - {name: 1-Manual, type: http, dialer-proxy: 1-Same}
              - {name: 1-Same, type: http, server: a.example}
              - {name: 2-Same, type: http, server: b.example}
            proxy-groups: [{name: Select, type: select, proxies: [1-Same, 2-Same, 1-Manual]}, {name: First, type: select, proxies: []}]
            rules: ['DOMAIN,test.example,1-Same']
            sub-rules: {custom: ['MATCH,2-Same']}
        """.trimIndent()
        val a = "proxies: [{name: Same, type: http, server: a.example}]"
        val b = "proxies: [{name: Same, type: http, server: b.example}]"
        val reordered = SubscriptionConfig.build(template, SubscriptionConfig.mergeSources(listOf(b, a)),
            previous, listOf(linkA, linkB), listOf(linkB, linkA))
        val restoredOrder = SubscriptionConfig.build(template, SubscriptionConfig.mergeSources(listOf(a, b)),
            reordered, listOf(linkB, linkA), listOf(linkA, linkB))
        for ((yaml, left, right) in listOf(Triple(reordered, "²^Same", "¹^Same"), Triple(restoredOrder, "¹^Same", "²^Same"))) {
            val config = Yaml().load<Map<String, Any>>(yaml)
            val proxies = (config["proxies"] as List<*>).filterIsInstance<Map<*, *>>().associateBy { it["name"] }
            val groups = (config["proxy-groups"] as List<*>).filterIsInstance<Map<*, *>>().associateBy { it["name"] }
            val group = groups.getValue("Select")
            assertEquals(listOf("¹^Same"), groups.getValue("First")["proxies"])
            assertEquals(listOf(left, right, "1-Manual"), group["proxies"])
            assertEquals(listOf("DOMAIN,test.example,$left"), config["rules"])
            assertEquals(listOf("MATCH,$right"), (config["sub-rules"] as Map<*, *>)["custom"])
            assertEquals(left, proxies.getValue("1-Manual")["dialer-proxy"])
            assertEquals(right, proxies.getValue(left)["dialer-proxy"])
            assertEquals("a.example", proxies.getValue(left)["server"])
        }
        val ten = SubscriptionConfig.mergeSources(List(10) { a })
        val nodes = Yaml().load<Map<String, Any>>(ten)["proxies"] as List<*>
        assertEquals("¹⁰^Same", (nodes.last() as Map<*, *>)["name"])
    }

    @Test fun mergeSourcesPrefixesNamesAndRetainsNestedOptionsAndDialers() {
        val content = SubscriptionConfig.mergeSources(listOf(
            "proxies: [{name: Same, type: http}, {name: 'Same (订阅 2)', type: http}]",
            "proxies: [{name: Same, type: vmess, ws-opts: {headers: {Host: example.org}}}, {name: Child, type: http, dialer-proxy: Same}]",
        ))
        val nodes = Yaml().load<Map<String, Any>>(content)["proxies"] as List<Map<String, Any>>
        assertEquals(listOf("¹^Same", "¹^Same (订阅 2)", "²^Same", "²^Child"), nodes.map { it["name"] })
        assertEquals("²^Same", nodes.last()["dialer-proxy"])
        assertEquals(mapOf("headers" to mapOf("Host" to "example.org")), nodes[2]["ws-opts"])
        val result = Yaml().load<Map<String, Any>>(SubscriptionConfig.build(template, content))
        assertEquals(nodes, result["proxies"])
    }

    @Test fun mergeRejectsInvalidOrEmptySubscriptionInsteadOfDroppingIt() {
        for (invalid in listOf("proxies: []", "proxies: [{name: A}]", "proxies: [{name: A, type: http}, {name: A, type: http}]")) {
            assertThrows(IllegalArgumentException::class.java) {
                SubscriptionConfig.mergeSources(listOf("proxies: [{name: Good, type: http}]", invalid))
            }
        }
    }

    @Test fun multipleChainSetsRefreshIndependentlyIncludingManualBackNodes() {
        val previous = """
            # Mclash 链路设置: {"1":{"front":["wap"],"frontTargets":["上海"]},"2":{"front":["front2"],"frontTargets":["KR"]},"3":{"back":["back1"],"backTargets":["US"]}}
            # Mclash 手动节点: ["back1"]
            proxies: [{name: back1, type: http}]
        """.trimIndent()
        val source = "proxies: [{name: 上海, type: http}, {name: KR, type: http}, {name: US, type: http}, {name: wap, type: http}, {name: front2, type: http}]"
        val result = SubscriptionConfig.build(template, source, previous)
        val nodes = (Yaml().load<Map<String, Any>>(result)["proxies"] as List<*>).associateBy { (it as Map<*, *>)["name"] }
        assertEquals("wap", (nodes["上海"] as Map<*, *>)["dialer-proxy"])
        assertEquals("front2", (nodes["KR"] as Map<*, *>)["dialer-proxy"])
        assertEquals("US", (nodes["back1"] as Map<*, *>)["dialer-proxy"])
        assertTrue(result.contains("# Mclash 链式节点 1: {\"上海\":\"wap\"}"))
        assertTrue(result.contains("# Mclash 链式节点 2: {\"KR\":\"front2\"}"))
        assertTrue(result.contains("# Mclash 后置链路 3: {\"back1\":\"US\"}"))
        val removed = SubscriptionConfig.build(template, source.replace("{name: KR, type: http}, ", ""), result)
        assertTrue(removed.contains("# Mclash 链式节点 2: {}"))
        val bad = previous.replace("\"frontTargets\":[\"KR\"]", "\"frontTargets\":[\"上海\"]")
        assertTrue(runCatching { SubscriptionConfig.build(template, source, bad) }.isFailure)
    }

    @Test fun refreshRetainsCustomRulesGroupsAndArbitraryFilters() {
        val previous = """
            # Mclash 代理组正则: {"测速":"^JP"}
            proxies: [{name: Old, type: http}, {name: Keep, type: http}]
            proxy-groups:
              - {name: 手选, type: select, proxies: [Old, Keep]}
              - {name: 空组, type: select, proxies: [Old]}
              - {name: 测速, type: url-test, proxies: [Old], url: 'https://example.org', interval: 60, tolerance: 30}
              - {name: 总组, type: select, proxies: [手选, 测速]}
            rules: ['DOMAIN-SUFFIX,example.org,总组', 'MATCH,DIRECT']
        """.trimIndent()
        val text = SubscriptionConfig.build(template,
            "proxies: [{name: Keep, type: http}, {name: JP New, type: http}, {name: US New, type: http}]", previous)
        val yaml = Yaml()
        val result = yaml.load<Map<String, Any>>(text)
        assertEquals(yaml.load<Map<String, Any>>(previous)["rules"], result["rules"])
        val groups = (result["proxy-groups"] as List<*>).filterIsInstance<Map<*, *>>()
        assertEquals(listOf("手选", "空组", "测速", "总组"), groups.map { it["name"] })
        assertEquals(listOf("Keep"), groups[0]["proxies"])
        assertEquals(listOf("DIRECT"), groups[1]["proxies"])
        assertEquals(listOf("JP New"), groups[2]["proxies"])
        assertEquals(60, groups[2]["interval"])
        assertEquals(30, groups[2]["tolerance"])
        assertEquals(listOf("手选", "测速"), groups[3]["proxies"])
        assertTrue(text.contains("# Mclash 代理组正则: {\"测速\":\"^JP\"}"))
        assertFalse(text.contains("# Mclash 代理组「测速」正则:"))
        assertTrue(text.indexOf("# Mclash 代理组正则:") < text.indexOf("proxies:"))
    }

    @Test fun emptyFilterMapKeepsRegionalManualSelection() {
        val previous = """
            # Mclash 代理组正则: {}
            proxies: [{name: Keep, type: http}]
            proxy-groups: [{name: 🚀 国内, type: select, proxies: [Keep]}]
            rules: ['MATCH,🚀 国内']
        """.trimIndent()
        val result = Yaml().load<Map<String, Any>>(SubscriptionConfig.build(template,
            "proxies: [{name: Keep, type: http}, {name: New, type: http}]", previous))
        assertEquals(listOf("Keep"), ((result["proxy-groups"] as List<*>)[0] as Map<*, *>)["proxies"])
    }

    @Test fun missingNodeReferencedByRuleRejectsRefresh() {
        val previous = "# Mclash 代理组正则: {}\nproxies: [{name: Old, type: http}]\nproxy-groups: [{name: Custom, type: select, proxies: [Old]}]\nrules: ['IP-CIDR,1.1.1.0/24,Old,no-resolve,src']"
        val error = assertThrows(IllegalArgumentException::class.java) {
            SubscriptionConfig.build(template, "proxies: [{name: New, type: http}]", previous)
        }
        assertTrue(error.message!!.contains("仍被规则引用"))
    }

    @Test fun refreshAppliesUnifiedHostAndRetainsManualDialer() {
        val previous = """
            # Mclash 手动节点: ["Manual"]
            # Mclash HTTP/WS Host: "preset.example"
            # Mclash 节点链路: {"Manual":"KR New"}
            proxies: [{name: Manual, type: vmess, server: manual.example, port: 443, uuid: test, network: ws, dialer-proxy: KR, ws-opts: {headers: {Host: custom.example}}, udp: true}, {name: KR, type: http, server: old.example, port: 80}]
        """.trimIndent()
        val incoming = "proxies: [{name: Manual, type: http, server: overwritten.example, port: 80}, {name: KR, type: http, server: updated.example, port: 80}, {name: KR New, type: http, server: new.example, port: 80}]"
        val yaml = Yaml()
        val result = yaml.load<Map<String, Any>>(SubscriptionConfig.build(template, incoming, previous))
        val nodes = (result["proxies"] as List<*>).filterIsInstance<Map<*, *>>()
        val expected = (yaml.load<Map<String, Any>>(previous.replace("custom.example", "preset.example"))["proxies"] as List<*>)[0]
        assertEquals(expected, nodes.first { it["name"] == "Manual" })
        assertEquals("updated.example", nodes.first { it["name"] == "KR" }["server"])
    }

    @Test fun globalFrontNodesConnectSeriallyInSavedOrder() {
        val subscription = "proxies: [{name: 上海, type: http}, {name: KR, type: http}, {name: wap, type: http}]"
        for (front in listOf(listOf("wap", "KR"), listOf("KR", "wap"))) {
            val previous = "# Mclash 全局链路: {\"front\":[${front.joinToString(",") { "\"$it\"" }}]}\nproxies: []"
            val result = Yaml().load<Map<String, Any>>(SubscriptionConfig.build(template, subscription, previous))
            val nodes = (result["proxies"] as List<*>).filterIsInstance<Map<*, *>>().associateBy { it["name"] }
            assertEquals(front.last(), nodes["上海"]!!["dialer-proxy"])
            assertEquals(front.first(), nodes[front.last()]!!["dialer-proxy"])
            assertNull(nodes[front.first()]!!["dialer-proxy"])
        }
    }

    @Test fun globalChainsCoverNewNodesAndAvoidFrontBackCycles() {
        val previous = "# Mclash 全局链路: {\"front\":[\"wap\"],\"back\":[\"exit\"]}\nproxies: []"
        val subscription = "proxies: [{name: 上海, type: http}, {name: KR, type: http}, {name: wap, type: http}, {name: exit, type: http}]"
        val result = Yaml().load<Map<String, Any>>(SubscriptionConfig.build(template, subscription, previous))
        val nodes = (result["proxies"] as List<*>).filterIsInstance<Map<*, *>>()
        assertEquals("wap", nodes[0]["dialer-proxy"])
        assertEquals("wap", nodes[1]["dialer-proxy"])
        assertNull(nodes[2]["dialer-proxy"])
        val groups = (result["proxy-groups"] as List<*>).filterIsInstance<Map<*, *>>()
        val group = groups.first { it["name"] == nodes[3]["dialer-proxy"] }
        assertEquals(listOf("上海", "KR"), group["proxies"])
    }

    @Test fun explicitChainTargetsDoNotExpandWhenSubscriptionRefreshes() {
        val previous = "# Mclash 全局链路: {\"front\":[\"wap\"],\"back\":[\"exit\"],\"frontTargets\":[\"A\"],\"backTargets\":[\"A\"]}\nproxies: []"
        val source = "proxies: [{name: A, type: http}, {name: B, type: http}, {name: New, type: http}, {name: wap, type: http}, {name: exit, type: http}]"
        val nodes = (Yaml().load<Map<String, Any>>(SubscriptionConfig.build(template, source, previous))["proxies"] as List<*>)
            .filterIsInstance<Map<*, *>>().associateBy { it["name"] }
        assertEquals("wap", nodes["A"]!!["dialer-proxy"])
        assertEquals("A", nodes["exit"]!!["dialer-proxy"])
        assertNull(nodes["B"]!!["dialer-proxy"])
        assertNull(nodes["New"]!!["dialer-proxy"])
        val missing = SubscriptionConfig.build(template,
            "proxies: [{name: B, type: http}, {name: wap, type: http}, {name: exit, type: http}]", previous)
        val remaining = (Yaml().load<Map<String, Any>>(missing)["proxies"] as List<*>)
            .filterIsInstance<Map<*, *>>()
        assertTrue(remaining.all { it["dialer-proxy"] == null })
    }

    @Test fun embedsNodesWithDefaultPolicy() {
        val subscription = """
            proxies:
              - {name: 上海专线, type: ss, password: 'secret:#'}
              - {name: hk Premium, type: vmess, ws-opts: {headers: {Host: example.org}}}
            rules: [MATCH,REJECT]
            dns: {enable: false}
        """.trimIndent()
        val yaml = Yaml()
        val result = yaml.load<Map<String, Any>>(SubscriptionConfig.build(template, subscription))
        val original = yaml.load<Map<String, Any>>(template)
        assertFalse(result.containsKey("proxy-providers"))
        assertEquals(yaml.load<Map<String, Any>>(subscription)["proxies"], result["proxies"])
        assertEquals(original["dns"], result["dns"])
        assertEquals(original["rules"], result["rules"])
        val groups = result["proxy-groups"] as List<*>
        assertEquals(listOf("DIRECT", "上海专线", "hk Premium"), (groups[0] as Map<*, *>)["proxies"])
        assertEquals(listOf("上海专线", "hk Premium"), (groups[1] as Map<*, *>)["proxies"])
    }

    @Test fun missingFilterMetadataDefaultsToEmptyAndIncludesAllNodes() {
        val bareTemplate = template.lineSequence()
            .filterNot { it.startsWith("# Mclash 国内正则:") || it.startsWith("# Mclash 国外正则:") }
            .joinToString("\n")
        val source = "proxies: [{name: 广州, type: http}, {name: 美国, type: http}]"
        val text = SubscriptionConfig.build(bareTemplate, source)
        val header = text.lineSequence().first { it.startsWith("# Mclash 代理组正则: ") }
        val filters = Yaml().load<Map<String, String>>(header.removePrefix("# Mclash 代理组正则: "))
        assertEquals(mapOf("🚀 国内" to "", "🌍 国外" to "", "🧠 AI 服务" to "", "🎬 YouTube" to "", "✈️ Telegram" to ""), filters)
        assertFalse(text.contains("# Mclash 国内正则:"))
        assertFalse(text.contains("# Mclash 国外正则:"))
        val groups = Yaml().load<Map<String, Any>>(text)["proxy-groups"] as List<*>
        assertEquals(listOf("DIRECT", "广州", "美国"), (groups[0] as Map<*, *>)["proxies"])
        assertEquals(listOf("广州", "美国"), (groups[1] as Map<*, *>)["proxies"])
    }

    @Test fun preservesFiltersWhenRefreshingNodes() {
        val source = "proxies: [{name: KR, type: ss}, {name: 广州, type: ss}]"
        val previous = SubscriptionConfig.build(
            template.replace("# Mclash 国外正则: \"\"", "# Mclash 国外正则: \"KR\""), source)
            .replace("\"🚀 国内\":\"\"", "\"🚀 国内\":\"广州\"")
            .replace("\"🌍 国外\":\"KR\"", "\"🌍 国外\":\"\"")
        val text = SubscriptionConfig.build(template, source, previous)
        val result = Yaml().load<Map<String, Any>>(text)
        val groups = result["proxy-groups"] as List<*>
        assertEquals(listOf("DIRECT", "广州"), (groups[0] as Map<*, *>)["proxies"])
        assertEquals(listOf("KR", "广州"), (groups[1] as Map<*, *>)["proxies"])
        assertFalse((groups[1] as Map<*, *>).containsKey("filter"))
        assertTrue(text.contains("\"🚀 国内\":\"广州\""))
    }


    @Test fun preservesHostForVmessHttpAndWsOnlyOnRefresh() {
        val source = """
            proxies:
              - {name: KR-http, type: vmess, network: http, server: origin.example, servername: tls.example, http-opts: {path: [/abc], headers: {host: [old.example], X-Test: [keep]}}}
              - {name: KR-ws, type: vmess, network: ws, ws-opts: {path: /ws, headers: {Host: old.example, X-Test: keep}}}
              - {name: KR-new, type: vmess, network: ws}
              - {name: KR-vless, type: vless, network: ws, ws-opts: {headers: {Host: original.example}}}
              - {name: KR-h2, type: vmess, network: h2, h2-opts: {host: [original.example]}}
              - {name: KR-tcp, type: vmess, network: tcp}
        """.trimIndent()
        val previous = "# Mclash HTTP/WS Host: \"new.example\"\n" + SubscriptionConfig.build(template, source)
        val text = SubscriptionConfig.build(template, source, previous)
        val nodes = Yaml().load<Map<String, Any>>(text)["proxies"] as List<*>
        val original = Yaml().load<Map<String, Any>>(source)["proxies"] as List<*>
        val httpNode = nodes[0] as Map<*, *>
        val httpOptions = httpNode["http-opts"] as Map<*, *>
        val httpHeaders = httpOptions["headers"] as Map<*, *>
        assertEquals(listOf("new.example"), httpHeaders["Host"])
        assertFalse(httpHeaders.containsKey("host"))
        assertEquals(listOf("keep"), httpHeaders["X-Test"])
        assertEquals(listOf("/abc"), httpOptions["path"])
        assertEquals("origin.example", httpNode["server"])
        assertEquals("tls.example", httpNode["servername"])
        for (i in 1..2) {
            assertEquals("new.example", (((nodes[i] as Map<*, *>)["ws-opts"] as Map<*, *>)["headers"] as Map<*, *>)["Host"])
        }
        assertEquals("/ws", ((nodes[1] as Map<*, *>)["ws-opts"] as Map<*, *>)["path"])
        for (i in 3..5) assertEquals(original[i], nodes[i])
        assertEquals("# Mclash VMess HTTP/WS Host: \"new.example\"", text.lineSequence().first())
    }

    @Test fun rejectsInvalidNodesAndFallsBackForMissingRegions() {
        for (source in listOf("proxies: []", "proxy-providers: {}", "proxies: [bad]",
            "proxies: [{name: DIRECT, type: ss}]",
            "proxies: [{name: duplicate, type: ss}, {name: duplicate, type: ss}]")) {
            assertTrue(runCatching { SubscriptionConfig.build(template, source) }.isFailure)
        }
        val filteredTemplate = "# Mclash 国外正则: \"KR\"\n$template"
        val result = Yaml().load<Map<String, Any>>(SubscriptionConfig.build(filteredTemplate,
            "proxies: [{name: 美国, type: ss}]"))
        val groups = result["proxy-groups"] as List<*>
        assertEquals(listOf("DIRECT"), (groups[1] as Map<*, *>)["proxies"])
    }
    @Test fun refreshPreservesManualNodesAndTheirHost() {
        val source = "proxies: [{name: KR, type: ss}]"
        val previous = """
            # Mclash 手动节点: ["上海手动"]
            proxies: [{name: 上海手动, type: vmess, network: ws, ws-opts: {headers: {Host: preset.example}}}]
        """.trimIndent()
        val text = SubscriptionConfig.build(template, source, previous)
        val nodes = Yaml().load<Map<String, Any>>(text)["proxies"] as List<*>
        assertEquals(2, nodes.size)
        assertEquals("上海手动", (nodes[0] as Map<*, *>)["name"])
        assertEquals("preset.example", ((((nodes[0] as Map<*, *>)["ws-opts"] as Map<*, *>)["headers"] as Map<*, *>)["Host"]))
        assertTrue(text.contains("# Mclash 手动节点: [\"上海手动\"]"))
        val repeated = SubscriptionConfig.build(template, "proxies: [{name: 上海手动, type: ss}]", text)
        val refreshedNodes = Yaml().load<Map<String, Any>>(repeated)["proxies"] as List<*>
        assertEquals(2, refreshedNodes.size)
        assertEquals("上海手动", (refreshedNodes[0] as Map<*, *>)["name"])
        assertEquals("vmess", (refreshedNodes[0] as Map<*, *>)["type"])
        assertEquals("上海手动 (2)", (refreshedNodes[1] as Map<*, *>)["name"])
        assertEquals("ss", (refreshedNodes[1] as Map<*, *>)["type"])
        assertEquals(mapOf("上海手动 (2)" to "上海手动"), SubscriptionConfig.readRawNodeNames(repeated))
    }

    @Test fun refreshPreservesProxyChainsAndRejectsCycles() {
        val source = "proxies: [{name: KR, type: ss}, {name: wap, type: http}]"
        val previous = "# Mclash 节点链路: {\"KR\":\"wap\"}\n" + SubscriptionConfig.build(template, source)
        val text = SubscriptionConfig.build(template, source, previous)
        val nodes = Yaml().load<Map<String, Any>>(text)["proxies"] as List<*>
        assertEquals("wap", (nodes[0] as Map<*, *>)["dialer-proxy"])
        assertFalse((nodes[1] as Map<*, *>).containsKey("dialer-proxy"))
        assertTrue(text.contains("# Mclash 节点链路:"))
        val cycle = "# Mclash 节点链路: {\"KR\":\"wap\",\"wap\":\"KR\"}\n"
        assertTrue(runCatching { SubscriptionConfig.build(template, source, cycle) }.isFailure)
        val missing = SubscriptionConfig.build(template, "proxies: [{name: KR, type: ss}]", previous)
        val remaining = Yaml().load<Map<String, Any>>(missing)["proxies"] as List<*>
        assertFalse((remaining[0] as Map<*, *>).containsKey("dialer-proxy"))
    }

    @Test fun refreshPreservesBatchChainGroupsAndDetectsGroupCycles() {
        val source = "proxies: [{name: KR, type: ss}, {name: 广州, type: ss}, {name: wap, type: http}, {name: other, type: http}]"
        val metadata = """
            # Mclash 节点链路: {"KR":"Front","广州":"Front"}
            # Mclash 链路代理组: {"Front":["wap","other"]}
        """.trimIndent()
        val text = SubscriptionConfig.build(template, source, metadata)
        val config = Yaml().load<Map<String, Any>>(text)
        val nodes = config["proxies"] as List<*>
        assertEquals("Front", (nodes[0] as Map<*, *>)["dialer-proxy"])
        assertEquals("Front", (nodes[1] as Map<*, *>)["dialer-proxy"])
        val groups = config["proxy-groups"] as List<*>
        assertEquals(listOf("wap", "other"), (groups.last() as Map<*, *>)["proxies"])
        assertTrue(text.contains("# Mclash 链路代理组:"))
        for (iconKey in listOf("icon", "mclash-inactive-icon")) {
            val previous = text.replace(
                "name: Front",
                "name: Front\n  $iconKey: https://example.test/chain.svg\n  mclash-icon-position: right",
            )
            val refreshed = Yaml().load<Map<String, Any>>(SubscriptionConfig.build(template, source, previous))
            val refreshedGroup = (refreshed["proxy-groups"] as List<*>)
                .filterIsInstance<Map<*, *>>().first { it["name"] == "Front" }
            assertEquals("https://example.test/chain.svg", refreshedGroup[iconKey])
            assertEquals("right", refreshedGroup["mclash-icon-position"])
        }
        val cycle = metadata.replace("[\"wap\",\"other\"]", "[\"KR\",\"other\"]")
        assertTrue(runCatching { SubscriptionConfig.build(template, source, cycle) }.isFailure)
    }

    @Test fun reorderAirportsUsesActualSourceOrderHandlesDeletedAirportDuplicatesAndChains() {
        val urlA = "https://a.example/sub"
        val urlB = "https://b.example/sub"
        val urlC = "https://c.example/sub"
        val merged = SubscriptionConfig.mergeSources(
            listOf(
                "proxies: [{name: 香港, type: http, server: a.example, port: 80}]",
                "proxies: [{name: 香港, type: http, server: b.example, port: 80}]",
                "proxies: [{name: 香港, type: http, server: c.example, port: 80}]",
            ),
        )
        val built = SubscriptionConfig.build(
            template,
            merged,
            links = listOf(urlA, urlB, urlC),
        )
        assertEquals(listOf(urlA, urlB, urlC), SubscriptionConfig.readSourceLinks(built))
        val withManualAndChain = "# Mclash 手动节点: [\"手动香港\"]\n" +
            "# Mclash 节点链路: {\"³^香港\":\"²^香港\"}\n" +
            "# Mclash 链路代理组: {\"Chain\":[\"²^香港\"]}\n" +
            built.replaceFirst(
                "\nproxies:\n",
                "\nproxies:\n- name: 手动香港\n  type: http\n  server: manual.example\n  port: 80\n  dialer-proxy: ³^香港\n",
            ).replaceFirst(
                "\nrules:\n",
                "\nsub-rules:\n  extra:\n  - DOMAIN,sub.example,³^香港\nrules:\n- DOMAIN,custom.example,³^香港\n",
            )
        // A was deleted without refresh, then remaining [B, C] reordered to [C, B].
        // Actual sources remain [A, B, C] -> reordered sources become [C, B, A].
        val reordered = SubscriptionConfig.reorderAirports(
            withManualAndChain,
            previousLinks = listOf(urlA, urlB, urlC),
            nextLinks = listOf(urlC, urlB, urlA),
        )
        assertEquals(listOf(urlC, urlB, urlA), SubscriptionConfig.readSourceLinks(reordered))
        val parsed = Yaml().load<Map<String, Any>>(reordered)
        val proxies = (parsed["proxies"] as List<*>).filterIsInstance<Map<*, *>>()
        val byName = proxies.associateBy { it["name"] as String }
        assertEquals(listOf("手动香港", "¹^香港", "²^香港", "³^香港"), proxies.map { it["name"] })
        assertEquals("manual.example", byName["手动香港"]?.get("server"))
        assertEquals("¹^香港", byName["手动香港"]?.get("dialer-proxy"))
        assertEquals("c.example", byName["¹^香港"]?.get("server"))
        assertEquals("b.example", byName["²^香港"]?.get("server"))
        assertEquals("a.example", byName["³^香港"]?.get("server"))
        val groups = (parsed["proxy-groups"] as List<*>).filterIsInstance<Map<*, *>>()
        val foreign = groups.first { it["name"] == "🌍 国外" }
        assertEquals(listOf("¹^香港", "²^香港", "³^香港"), foreign["proxies"])
        val rules = (parsed["rules"] as List<*>).filterIsInstance<String>()
        assertTrue(rules.contains("DOMAIN,custom.example,¹^香港"))
        val subRules = (parsed["sub-rules"] as Map<*, *>)["extra"] as List<*>
        assertTrue(subRules.contains("DOMAIN,sub.example,¹^香港"))
        assertTrue(reordered.contains("# Mclash 节点链路: {\"¹^香港\":\"²^香港\"}"))
        assertTrue(reordered.contains("# Mclash 链路代理组: {\"Chain\":[\"²^香港\"]}"))
    }

    @Test fun sourcesJsonRoundTripPreservesExactInsertionOrder() {
        val ordered = linkedMapOf(
            "https://c.example/sub" to "proxies: [{name: C, type: http}]",
            "https://b.example/sub" to "proxies: [{name: B, type: http}]",
            "https://a.example/sub" to "proxies: [{name: A, type: http}]",
        )
        val encoded = SubscriptionConfig.encodeSourcesJson(ordered)
        val decoded = SubscriptionConfig.decodeSourcesJson(encoded)
        assertEquals(ordered.keys.toList(), decoded.keys.toList())
        assertEquals(ordered, decoded)
    }

    @Test fun reorderAndRefreshHandleManualNodeNameCollisionDeterministically() {
        val urlA = "https://a.example/sub"
        val urlB = "https://b.example/sub"
        val srcA = "proxies: [{name: Alpha, type: http, server: a.example, port: 80}]"
        val srcB = "proxies: [{name: Beta, type: http, server: b.example, port: 80}]"
        val mergedAB = SubscriptionConfig.mergeSources(listOf(srcA, srcB))
        val builtAB = SubscriptionConfig.build(template, mergedAB, links = listOf(urlA, urlB))
        val withManual = "# Mclash 手动节点: [\"²^Alpha\"]\n" +
            "# Mclash 节点链路: {\"²^Alpha\":\"¹^Alpha\"}\n" +
            "# Mclash 全局链路: {\"front\":[\"¹^Alpha\"],\"frontTargets\":[\"²^Beta\"]}\n" +
            "# Mclash 链路设置: {\"1\":{\"front\":[\"¹^Alpha\"],\"frontTargets\":[\"²^Beta\"]}}\n" +
            "# Mclash 链式节点 1: {\"²^Beta\":\"¹^Alpha\"}\n" +
            "# Mclash 前置链路 2: {\"²^Beta\":\"¹^Alpha\"}\n" +
            "# Mclash 后置链路 3: {\"¹^Alpha\":\"²^Beta\"}\n" +
            "# Mclash 节点链路 4: {\"²^Beta\":\"¹^Alpha\"}\n" +
            builtAB.replaceFirst(
                "\nproxies:\n",
                "\nproxies:\n- name: ²^Alpha\n  type: vmess\n  server: manual.example\n  port: 443\n  dialer-proxy: ¹^Alpha\n",
            ).replaceFirst(
                "\nproxy-groups:\n",
                "\nproxy-groups:\n- name: ChainGroup\n  type: select\n  mclash-chain-upstream: ¹^Alpha\n  proxies:\n  - ²^Alpha\n  - ¹^Alpha\n  - ²^Beta\n",
            ).replaceFirst(
                "\nrules:\n",
                "\nsub-rules:\n  extra:\n  - DOMAIN,sub.example,¹^Alpha\nrules:\n- DOMAIN,main.example,¹^Alpha\n- mclash-disabled: DOMAIN,off.example,¹^Alpha\n",
            )

        // 1) Reorder A,B -> B,A: manual ²^Alpha stays untouched; A's Alpha becomes ²^Alpha (2)
        val reorderedBA = SubscriptionConfig.reorderAirports(withManual, listOf(urlA, urlB), listOf(urlB, urlA))
        assertEquals(listOf(urlB, urlA), SubscriptionConfig.readSourceLinks(reorderedBA))
        assertEquals(mapOf("²^Alpha (2)" to "Alpha"), SubscriptionConfig.readRawNodeNames(reorderedBA))
        val parsedBA = Yaml().load<Map<String, Any>>(reorderedBA)
        val proxiesBA = (parsedBA["proxies"] as List<*>).filterIsInstance<Map<*, *>>()
        assertEquals(listOf("²^Alpha", "¹^Beta", "²^Alpha (2)"), proxiesBA.map { it["name"] })
        assertEquals("manual.example", proxiesBA[0]["server"])
        assertEquals("²^Alpha (2)", proxiesBA[0]["dialer-proxy"])
        assertEquals("b.example", proxiesBA[1]["server"])
        assertEquals("a.example", proxiesBA[2]["server"])
        val chainGroupBA = (parsedBA["proxy-groups"] as List<*>).filterIsInstance<Map<*, *>>()
            .first { it["name"] == "ChainGroup" }
        assertEquals("²^Alpha (2)", chainGroupBA["mclash-chain-upstream"])
        assertEquals(listOf("²^Alpha", "¹^Beta", "²^Alpha (2)"), chainGroupBA["proxies"])
        val rulesBA = parsedBA["rules"] as List<*>
        assertTrue(rulesBA.contains("DOMAIN,main.example,²^Alpha (2)"))
        assertTrue(rulesBA.any { (it as? Map<*, *>)?.get("mclash-disabled") == "DOMAIN,off.example,²^Alpha (2)" })
        val subRulesBA = (parsedBA["sub-rules"] as Map<*, *>)["extra"] as List<*>
        assertTrue(subRulesBA.contains("DOMAIN,sub.example,²^Alpha (2)"))
        assertTrue(reorderedBA.contains("# Mclash 节点链路: {\"²^Alpha\":\"²^Alpha (2)\"}"))
        assertTrue(reorderedBA.contains("# Mclash 全局链路: {\"front\":[\"²^Alpha (2)\"],\"frontTargets\":[\"¹^Beta\"]}"))
        assertTrue(reorderedBA.contains("# Mclash 链路设置: {\"1\":{\"front\":[\"²^Alpha (2)\"],\"frontTargets\":[\"¹^Beta\"]}}"))
        assertTrue(reorderedBA.contains("# Mclash 链式节点 1: {\"¹^Beta\":\"²^Alpha (2)\"}"))
        assertTrue(reorderedBA.contains("# Mclash 前置链路 2: {\"¹^Beta\":\"²^Alpha (2)\"}"))
        assertTrue(reorderedBA.contains("# Mclash 后置链路 3: {\"²^Alpha (2)\":\"¹^Beta\"}"))
        assertTrue(reorderedBA.contains("# Mclash 节点链路 4: {\"¹^Beta\":\"²^Alpha (2)\"}"))

        // 2) Reverse reorder B,A -> A,B restores original ¹^Alpha and clears raw-name metadata
        val revertedAB = SubscriptionConfig.reorderAirports(reorderedBA, listOf(urlB, urlA), listOf(urlA, urlB))
        assertEquals(listOf(urlA, urlB), SubscriptionConfig.readSourceLinks(revertedAB))
        assertTrue(SubscriptionConfig.readRawNodeNames(revertedAB).isEmpty())
        val parsedAB = Yaml().load<Map<String, Any>>(revertedAB)
        val proxiesAB = (parsedAB["proxies"] as List<*>).filterIsInstance<Map<*, *>>()
        assertEquals(listOf("²^Alpha", "¹^Alpha", "²^Beta"), proxiesAB.map { it["name"] })
        assertEquals("¹^Alpha", proxiesAB[0]["dialer-proxy"])

        // 3) Refresh in B,A order preserves manual ²^Alpha and recognizes ²^Alpha (2) without breaking rules
        val updatedSrcA = "proxies: [{name: Alpha, type: http, server: a-new.example, port: 80}]"
        val refreshedBA = SubscriptionConfig.build(
            template,
            SubscriptionConfig.mergeSources(listOf(srcB, updatedSrcA)),
            previousConfig = reorderedBA,
            previousLinks = listOf(urlB, urlA),
            links = listOf(urlB, urlA),
        )
        val parsedRefreshed = Yaml().load<Map<String, Any>>(refreshedBA)
        val proxiesRefreshed = (parsedRefreshed["proxies"] as List<*>).filterIsInstance<Map<*, *>>()
        assertEquals(listOf("²^Alpha", "¹^Beta", "²^Alpha (2)"), proxiesRefreshed.map { it["name"] })
        assertEquals("manual.example", proxiesRefreshed[0]["server"])
        assertEquals("a-new.example", proxiesRefreshed[2]["server"])
        assertTrue((parsedRefreshed["rules"] as List<*>).contains("DOMAIN,main.example,²^Alpha (2)"))
    }

    @Test fun multipleManualCollisionsAndDuplicateAirportRawNamesSwapCleanly() {
        val urlA = "https://a.example/sub"
        val urlB = "https://b.example/sub"
        val srcA = "proxies: [{name: 香港, type: http, server: a.example, port: 80}]"
        val srcB = "proxies: [{name: 香港, type: http, server: b.example, port: 80}]"
        val previous = """
            # Mclash 手动节点: ["¹^香港","²^香港","²^香港 (2)"]
            proxies:
            - {name: ¹^香港, type: http, server: m1.example, port: 80}
            - {name: ²^香港, type: http, server: m2.example, port: 80}
            - {name: ²^香港 (2), type: http, server: m3.example, port: 80}
            proxy-groups:
            - {name: 🚀 国内, type: select, proxies: [DIRECT]}
            - {name: 🌍 国外, type: select, proxies: [DIRECT]}
            rules: ['MATCH,🌍 国外']
        """.trimIndent()
        val built = SubscriptionConfig.build(
            template,
            SubscriptionConfig.mergeSources(listOf(srcA, srcB)),
            previousConfig = previous,
            links = listOf(urlA, urlB),
        )
        val parsed = Yaml().load<Map<String, Any>>(built)
        val proxies = (parsed["proxies"] as List<*>).filterIsInstance<Map<*, *>>()
        assertEquals(listOf("¹^香港", "²^香港", "²^香港 (2)", "¹^香港 (2)", "²^香港 (3)"), proxies.map { it["name"] })
        assertEquals("a.example", proxies[3]["server"])
        assertEquals("b.example", proxies[4]["server"])

        val swapped = SubscriptionConfig.reorderAirports(built, listOf(urlA, urlB), listOf(urlB, urlA))
        val swappedProxies = (Yaml().load<Map<String, Any>>(swapped)["proxies"] as List<*>).filterIsInstance<Map<*, *>>()
        assertEquals(listOf("¹^香港", "²^香港", "²^香港 (2)", "¹^香港 (2)", "²^香港 (3)"), swappedProxies.map { it["name"] })
        assertEquals("b.example", swappedProxies[3]["server"])
        assertEquals("a.example", swappedProxies[4]["server"])

        val restored = SubscriptionConfig.reorderAirports(swapped, listOf(urlB, urlA), listOf(urlA, urlB))
        val restoredProxies = (Yaml().load<Map<String, Any>>(restored)["proxies"] as List<*>).filterIsInstance<Map<*, *>>()
        assertEquals("a.example", restoredProxies[3]["server"])
        assertEquals("b.example", restoredProxies[4]["server"])
    }

    @Test fun refreshDisambiguatesCollidingNodeAndUpdatesIntraBatchDialerProxy() {
        val previous = """
            # Mclash 手动节点: ["Alpha"]
            proxies:
            - {name: Alpha, type: vmess, server: manual.example, port: 443}
            proxy-groups:
            - {name: 🚀 国内, type: select, proxies: [DIRECT, Alpha]}
            - {name: 🌍 国外, type: select, proxies: [Alpha]}
            rules: ['MATCH,🌍 国外']
        """.trimIndent()
        val incoming = """
            proxies:
            - {name: Alpha, type: http, server: sub-a.example, port: 80}
            - {name: Beta, type: http, server: sub-b.example, port: 80, dialer-proxy: Alpha}
        """.trimIndent()
        val built = SubscriptionConfig.build(template, incoming, previousConfig = previous, links = listOf("https://a.example/sub"))
        val proxies = (Yaml().load<Map<String, Any>>(built)["proxies"] as List<*>).filterIsInstance<Map<*, *>>()
            .associateBy { it["name"] as String }
        assertEquals("manual.example", proxies["Alpha"]?.get("server"))
        assertEquals("sub-a.example", proxies["Alpha (2)"]?.get("server"))
        assertEquals("Alpha (2)", proxies["Beta"]?.get("dialer-proxy"))
    }

    @Test fun cacheStateDistinguishesMissingEmptyValidAndCorruptedAndSourceResolutionRefusesAmbiguity() {
        val dir = java.nio.file.Files.createTempDirectory("mclash-cache-test-").toFile()
        try {
            val urlA = "https://a.example/sub"
            val urlB = "https://b.example/sub"
            val missing = java.io.File(dir, "missing.json")
            assertEquals(SubscriptionConfig.CacheStatus.MISSING, SubscriptionConfig.readCacheState(missing).status)

            val emptyObj = java.io.File(dir, "empty-obj.json").apply { writeText("{}") }
            assertEquals(SubscriptionConfig.CacheStatus.EMPTY, SubscriptionConfig.readCacheState(emptyObj).status)

            val validFile = java.io.File(dir, "valid.json").apply {
                writeText(SubscriptionConfig.encodeSourcesJson(linkedMapOf(urlA to "proxies: []")))
            }
            val validRead = SubscriptionConfig.readCacheState(validFile)
            assertEquals(SubscriptionConfig.CacheStatus.VALID, validRead.status)
            assertEquals(listOf(urlA), validRead.sources.keys.toList())

            for ((idx, bad) in listOf("", "   ", "{bad", "[]", "123", "null", """{"$urlA":123}""", """{"":"x"}""").withIndex()) {
                val f = java.io.File(dir, "bad-$idx.json").apply { writeText(bad) }
                assertEquals("Expected CORRUPTED for <$bad>", SubscriptionConfig.CacheStatus.CORRUPTED, SubscriptionConfig.readCacheState(f).status)
            }

            // Legacy single airport without cache resolves cleanly
            val legacySingle = "proxies:\n- {name: Tokyo, type: http, server: a.example, port: 80}\n"
            val singleRes = SubscriptionConfig.resolveSources(legacySingle, SubscriptionConfig.CacheRead(SubscriptionConfig.CacheStatus.MISSING), listOf(urlA))
            assertEquals(SubscriptionConfig.SourceResolution.Resolved(listOf(urlA)), singleRes)

            // Ambiguous multi-airport unprefixed without cache/metadata/info MUST be rejected
            val ambRes = SubscriptionConfig.resolveSources(legacySingle, SubscriptionConfig.CacheRead(SubscriptionConfig.CacheStatus.MISSING), listOf(urlA, urlB))
            assertTrue(ambRes is SubscriptionConfig.SourceResolution.Ambiguous)

            // Legacy unprefixed with unique historical info resolves to A
            val infoRes = SubscriptionConfig.resolveSources(
                legacySingle,
                SubscriptionConfig.CacheRead(SubscriptionConfig.CacheStatus.MISSING),
                listOf(urlA, urlB),
                infos = mapOf(urlA to "total=100"),
            )
            assertEquals(SubscriptionConfig.SourceResolution.Resolved(listOf(urlA)), infoRes)

            // Legacy numeric prefix 1-/2- resolves reliably
            val legacyNumbered = "proxies:\n- {name: 1-Tokyo, type: http}\n- {name: 2-HK, type: http}\n"
            val numRes = SubscriptionConfig.resolveSources(legacyNumbered, SubscriptionConfig.CacheRead(SubscriptionConfig.CacheStatus.MISSING), listOf(urlA, urlB))
            assertEquals(SubscriptionConfig.SourceResolution.Resolved(listOf(urlA, urlB)), numRes)

            // Corrupted cache with embedded metadata prefers metadata; without metadata refuses
            val withHeader = "# Mclash 订阅来源: [\"$urlB\",\"$urlA\"]\nproxies:\n- {name: ¹^HK, type: http}\n- {name: ²^Tokyo, type: http}\n"
            val corrupted = SubscriptionConfig.CacheRead(SubscriptionConfig.CacheStatus.CORRUPTED)
            assertEquals(
                SubscriptionConfig.SourceResolution.Resolved(listOf(urlB, urlA)),
                SubscriptionConfig.resolveSources(withHeader, corrupted, listOf(urlB, urlA)),
            )
            assertTrue(
                SubscriptionConfig.resolveSources(legacyNumbered, corrupted, listOf(urlA, urlB)) is SubscriptionConfig.SourceResolution.Ambiguous,
            )
        } finally {
            dir.deleteRecursively()
        }
    }

    @Test fun removedSourceCannotRedirectRulesToReusedName() {
        val old = """
            proxies:
              - {name: ¹^HK, type: http, server: a.example, port: 80}
              - {name: ²^HK, type: http, server: b.example, port: 80}
              - {name: ³^Tokyo, type: http, server: c.example, port: 80}
            proxy-groups: []
        """.trimIndent()
        val fresh = """
            proxies:
              - {name: ¹^HK, type: http, server: b.example, port: 80}
              - {name: ²^Tokyo, type: http, server: c.example, port: 80}
        """.trimIndent()
        fun refresh(rules: String) = SubscriptionConfig.build(
            template, fresh, "$old\n$rules", listOf("a", "b", "c"), listOf("b", "c"),
        )
        for (rules in listOf(
            "rules: ['DOMAIN,private.example,¹^HK', 'MATCH,DIRECT']",
            "sub-rules: {test: ['DOMAIN,private.example,¹^HK']}",
            "rules: [{mclash-disabled: 'DOMAIN,private.example,¹^HK'}]",
        )) {
            assertThrows(IllegalArgumentException::class.java) { refresh(rules) }
        }
        val updated = refresh("rules: ['DOMAIN,private.example,²^HK']")
        assertTrue(updated.contains("DOMAIN,private.example,¹^HK"))
    }

    @Test fun emptyCacheDoesNotConvertExistingSubscriptionToManualNodes() {
        val source = "proxies: [{name: HK, type: http, server: hk.example, port: 80}]"
        val links = listOf("https://a.example")
        val previous = SubscriptionConfig.build(template, source, links = links)
        val updated = SubscriptionConfig.build(template, source, previous, links, links, retainExistingNodes = true)
        assertFalse(updated.contains("# Mclash 手动节点:"))
        assertEquals(1, (Yaml().load<Map<String, Any?>>(updated)["proxies"] as List<*>).size)
    }

    @Test fun invalidUtf8InsideJsonStringInvalidatesCache() {
        val file = File.createTempFile("cache-encoding", ".json")
        try {
            val bytes = """{"https://a.example":"proxies: [{name: HK, type: http}]"}""".toByteArray()
            bytes[bytes.indexOf('K'.code.toByte())] = 0xff.toByte()
            file.writeBytes(bytes)
            assertEquals(SubscriptionConfig.CacheStatus.CORRUPTED, SubscriptionConfig.readCacheState(file).status)
        } finally {
            file.delete()
        }
    }
}
