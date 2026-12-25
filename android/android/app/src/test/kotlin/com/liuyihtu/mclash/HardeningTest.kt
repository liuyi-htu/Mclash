package com.liuyihtu.mclash

import org.junit.Assert.*
import org.junit.Test
import org.yaml.snakeyaml.Yaml
import java.io.File
import java.nio.file.Files

class HardeningTest {
    @Test fun adaptiveCorsRestrictsLoopbackAndAllowsLanController() {
        val loopback = CoreConnectionSettings(controller = "127.0.0.1:9090").corsConfig()
        assertEquals(false, loopback["allow-private-network"])
        val origins = loopback["allow-origins"] as List<*>
        assertTrue(origins.contains("http://127.0.0.1:9090"))
        assertFalse(origins.contains("*"))

        val lan = CoreConnectionSettings(controller = "0.0.0.0:9090").corsConfig()
        assertEquals(true, lan["allow-private-network"])
        assertEquals(listOf("*"), lan["allow-origins"])
    }

    @Test fun semverComparisonPreventsDowngrade() {
        assertTrue(CoreUpdater.isNewerVersion("v1.19.9", "v1.19.10"))
        assertTrue(CoreUpdater.isNewerVersion("v1.19.35", "v1.19.36"))
        assertFalse(CoreUpdater.isNewerVersion("v1.19.36", "v1.19.36"))
        assertFalse(CoreUpdater.isNewerVersion("v1.19.36", "v1.19.35"))
        assertFalse(CoreUpdater.isNewerVersion("v2.0.0", "v1.99.99"))
    }

    @Test fun prunesOldCoresKeepingActiveAndPreviousOnly() {
        val root = Files.createTempDirectory("core-prune-").toFile()
        try {
            val active = File(root, "core-11111111-1111-1111-1111-111111111111").apply { mkdirs() }
            val previous = File(root, "core-22222222-2222-2222-2222-222222222222").apply { mkdirs() }
            val stale = File(root, "core-33333333-3333-3333-3333-333333333333").apply { mkdirs() }
            File(root, "active").writeText(active.name)
            File(root, "previous").writeText(previous.name)

            CoreUpdater.pruneOldCores(root)

            assertTrue(active.isDirectory)
            assertTrue(previous.isDirectory)
            assertFalse(stale.exists())
        } finally {
            root.deleteRecursively()
        }
    }

    @Test fun runtimePrunesUnreferencedRuleProvidersAndDefaultsHttpProxyToOverseasGroup() {
        val source = """
            proxy-groups:
              - {name: 🌍 国外, type: select, proxies: [DIRECT]}
              - {name: 🚀 国内, type: select, proxies: [DIRECT]}
            proxy-providers:
              airport:
                type: http
                url: https://example.com/sub.yaml
              explicit-airport:
                type: http
                url: https://example.com/sub2.yaml
                proxy: 🚀 国内
            rule-providers:
              used-default:
                type: http
                behavior: domain
                format: mrs
                url: https://example.com/a.mrs
              used-custom:
                type: http
                behavior: domain
                format: mrs
                url: https://example.com/b.mrs
                proxy: 🚀 国内
              orphan-without-flag:
                type: http
                behavior: domain
                format: mrs
                url: https://example.com/orphan.mrs
            rules:
              - RULE-SET,used-default,🌍 国外
              - RULE-SET,used-custom,🚀 国内
              - MATCH,🌍 国外
        """.trimIndent()
        val runtime = Yaml().load<Map<String, Any>>(VpnDnsRuntime.build(source, false))
        val ruleProviders = runtime["rule-providers"] as Map<*, *>
        assertEquals(setOf("used-default", "used-custom"), ruleProviders.keys)
        assertEquals("🌍 国外", (ruleProviders["used-default"] as Map<*, *>)["proxy"])
        assertEquals("🚀 国内", (ruleProviders["used-custom"] as Map<*, *>)["proxy"])

        val proxyProviders = runtime["proxy-providers"] as Map<*, *>
        assertEquals("🌍 国外", (proxyProviders["airport"] as Map<*, *>)["proxy"])
        assertEquals("🚀 国内", (proxyProviders["explicit-airport"] as Map<*, *>)["proxy"])
    }

    @Test fun tailReaderAndRedactionWorkSafely() {
        val dir = Files.createTempDirectory("safe-file-ops-").toFile()
        try {
            val log = File(dir, "test.log")
            val content = (1..20).joinToString("\n") { "line-$it https://sub.example/?token=topsecret$it secret: pw$it" }
            writeFileAtomically(log, content.toByteArray(Charsets.UTF_8), mode600 = true)
            val tail = redactSensitiveText(readTailLines(log, 3))
            assertTrue(tail.contains("line-20"))
            assertFalse(tail.contains("line-1\n"))
            assertFalse(tail.contains("topsecret20"))
            assertFalse(tail.contains("pw20"))
            assertTrue(tail.contains("<redacted>"))
        } finally {
            dir.deleteRecursively()
        }
    }

    @Test fun memoryProfileMappingAndRootSupervisorScriptRespectSelectedTier() {
        assertEquals("30" to "64MiB", MihomoProcess.memoryProfileEnv("low"))
        assertEquals("50" to "128MiB", MihomoProcess.memoryProfileEnv("balanced"))
        assertEquals("100" to "256MiB", MihomoProcess.memoryProfileEnv("performance"))
        assertEquals("30" to "64MiB", MihomoProcess.memoryProfileEnv("unknown"))

        val dir = Files.createTempDirectory("root-mem-profile-").toFile()
        try {
            val core = File(dir, "libmihomo.so")
            val balanced = RootSupervisor.script(dir, core, 10001, false, false, CoreConnectionSettings(), "balanced")
            assertTrue(balanced.contains("GOGC=50 GOMEMLIMIT=128MiB"))
            val perf = RootSupervisor.script(dir, core, 10001, false, false, CoreConnectionSettings(), "performance")
            assertTrue(perf.contains("GOGC=100 GOMEMLIMIT=256MiB"))
        } finally {
            dir.deleteRecursively()
        }
    }

    @Test fun coreResourceStatsParsesProcMetricsAndComputesCpuPercent() {
        val statLine = "12345 (mihomo (core)) S 1 12345 12345 0 -1 4194304 100 0 0 0 250 150 0 0 20 0 8 0 1000 0 0"
        assertEquals(400L, CoreResourceStats.parseProcStatTicks(statLine))
        assertNull(CoreResourceStats.parseProcStatTicks("malformed"))

        val statusText = "Name:\tmihomo\nVmPeak:\t   90000 kB\nVmRSS:\t   27034 kB\nThreads:\t8\n"
        assertEquals(27034L * 1024L, CoreResourceStats.parseVmRssBytes(statusText))
        assertNull(CoreResourceStats.parseVmRssBytes("Name:\tmihomo\n"))

        // 20 ticks at 100 Hz = 0.2s CPU over 1.0s wall clock on 4 cores => 5.0%
        val cpu = CoreResourceStats.computeCpuPercent(
            prevTicks = 400L,
            nextTicks = 420L,
            elapsedNanos = 1_000_000_000L,
            clkTck = 100L,
            cpuCount = 4,
        )
        assertEquals(5.0, cpu, 0.001)
        assertEquals(0.0, CoreResourceStats.computeCpuPercent(400L, 390L, 1_000_000_000L, 100L, 4), 0.001)
    }
}
