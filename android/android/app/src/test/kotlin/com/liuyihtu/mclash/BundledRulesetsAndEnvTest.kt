package com.liuyihtu.mclash

import org.junit.Assert.*
import org.junit.Test
import java.io.ByteArrayInputStream
import java.io.File
import java.io.FileNotFoundException
import java.nio.file.Files

class BundledRulesetsAndEnvTest {
    @Test fun installsAllEightRulesetsWithoutOverwritingExistingCache() {
        val home = Files.createTempDirectory("bundled-mrs-").toFile()
        try {
            val rulesetDir = File(home, "ruleset").apply { mkdirs() }
            val cached = File(rulesetDir, "geosite-cn.mrs").apply {
                writeBytes("cached-content".toByteArray())
            }
            val empty = File(rulesetDir, "geoip-cn.mrs").apply {
                writeBytes(ByteArray(0))
            }
            BundledRulesets.installFrom(home) { fileName ->
                if (fileName == "geosite-google.mrs") throw FileNotFoundException(fileName)
                ByteArrayInputStream("asset-$fileName".toByteArray())
            }
            assertEquals(8, BundledRulesets.DEFAULT_FILES.size)
            assertEquals("cached-content", cached.readText())
            assertEquals("asset-geoip-cn.mrs", empty.readText())
            assertEquals("asset-geosite-ai.mrs", File(rulesetDir, "geosite-ai.mrs").readText())
            assertFalse(File(rulesetDir, "geosite-google.mrs").exists())
        } finally {
            home.deleteRecursively()
        }
    }

    @Test fun injectsLowMemoryGoEnvVarsForVpnAndRoot() {
        val env = mutableMapOf("PATH" to "/system/bin", "GOGC" to "100")
        MihomoProcess.applyLowMemoryEnv(env)
        assertEquals("30", env["GOGC"])
        assertEquals("64MiB", env["GOMEMLIMIT"])
        assertEquals("/system/bin", env["PATH"])

        val dir = Files.createTempDirectory("root-env-").toFile()
        try {
            val script = RootSupervisor.script(dir, File(dir, "libmihomo.so"), 10001, false, false)
            assertTrue(script.contains("GOGC=30 GOMEMLIMIT=64MiB "))
            assertTrue(script.contains("umask 022"))
            assertTrue(script.contains("chown -R 10001:10001 ./ruleset"))

            val fixScript = RootCoreProcess.rulesetOwnershipFixScript(dir, 10001)
            assertTrue(fixScript.contains("chown -R 10001:10001 "))
            assertTrue(fixScript.contains("chmod 0755 "))
            assertTrue(fixScript.contains("chcon -R "))
        } finally {
            dir.deleteRecursively()
        }
    }

    @Test fun validationTimeoutIsSixtySecondsAndGeoxUrlFallbackRespectsCustom() {
        assertEquals(60L, CONFIG_VALIDATION_TIMEOUT_SECONDS)

        val missing = linkedMapOf<String, Any?>()
        DefaultGeoxUrl.applyIfMissing(missing)
        assertEquals(DefaultGeoxUrl.ENTRIES, missing["geox-url"])

        val custom = linkedMapOf<String, Any?>(
            "geox-url" to mapOf("geoip" to "https://custom.example/geoip.dat"),
        )
        DefaultGeoxUrl.applyIfMissing(custom)
        assertEquals(mapOf("geoip" to "https://custom.example/geoip.dat"), custom["geox-url"])
    }
}
