package com.liuyihtu.mclash

import org.junit.Assert.*
import org.junit.Test
import java.io.ByteArrayInputStream
import java.io.File
import java.io.FileNotFoundException
import java.nio.file.Files

class BundledRulesetsAndEnvTest {
    @Test fun installsAllEightRulesetsAndRestoresCorruptedCacheWithoutOverwritingValidCache() {
        val home = Files.createTempDirectory("bundled-mrs-").toFile()
        try {
            val rulesetDir = File(home, "ruleset").apply { mkdirs() }
            val validCachedBytes = MRS_ZSTD_MAGIC + "cached-content".toByteArray()
            val cached = File(rulesetDir, "geosite-cn.mrs").apply {
                writeBytes(validCachedBytes)
            }
            val empty = File(rulesetDir, "geoip-cn.mrs").apply {
                writeBytes(ByteArray(0))
            }
            val corrupted = File(rulesetDir, "geosite-non-cn.mrs").apply {
                writeBytes("<html>502 Bad Gateway</html>".toByteArray())
            }
            BundledRulesets.installFrom(home) { fileName ->
                if (fileName == "geosite-google.mrs") throw FileNotFoundException(fileName)
                ByteArrayInputStream(MRS_ZSTD_MAGIC + "asset-$fileName".toByteArray())
            }
            assertEquals(8, BundledRulesets.DEFAULT_FILES.size)
            assertArrayEquals(validCachedBytes, cached.readBytes())
            assertArrayEquals(MRS_ZSTD_MAGIC + "asset-geoip-cn.mrs".toByteArray(), empty.readBytes())
            assertArrayEquals(MRS_ZSTD_MAGIC + "asset-geosite-non-cn.mrs".toByteArray(), corrupted.readBytes())
            assertArrayEquals(
                MRS_ZSTD_MAGIC + "asset-geosite-ai.mrs".toByteArray(),
                File(rulesetDir, "geosite-ai.mrs").readBytes(),
            )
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
