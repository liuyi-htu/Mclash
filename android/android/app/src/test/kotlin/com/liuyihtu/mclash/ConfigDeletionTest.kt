package com.liuyihtu.mclash

import java.io.File
import java.nio.file.Files
import org.junit.Assert.*
import org.junit.Test

class ConfigDeletionTest {
    @Test fun deletingProfileClearsItsFilesAndOldRuntimeBeforeNextStart() {
        verifyDeletion(removeRuntime = true)
    }

    @Test fun deletingInactiveProfilePreservesCurrentRuntime() {
        verifyDeletion(removeRuntime = false)
    }

    private fun verifyDeletion(removeRuntime: Boolean) {
        val directory = Files.createTempDirectory("mclash-profile-delete-").toFile()
        try {
            val deleted = File(directory, "a.yaml")
            val cache = File(directory, "a.subscriptions.json")
            val runtime = File(directory, "runtime.yaml")
            val runtimeProfile = File(directory, "runtime-profile.json")
            val survivor = File(directory, "b.yaml")
            val unrelatedBackup = File(directory, "b.yaml.bak")
            val icon = "data:image/svg+xml;base64,PHN2Zy8+"
            val deletedContent = "proxy-groups: [{name: Same, type: select, proxies: [DIRECT], icon: '$icon'}]"
            val survivorContent = "proxy-groups: [{name: Same, type: select, proxies: [DIRECT]}]"
            survivor.writeText(survivorContent)
            unrelatedBackup.writeText(survivorContent)
            deleted.writeText(deletedContent)
            cache.writeText(deletedContent)
            runtime.writeText(if (removeRuntime) deletedContent else survivorContent)
            runtimeProfile.writeText(if (removeRuntime) """{"id":"a"}""" else """{"id":"b"}""")
            val leftoverFiles = listOf(deleted, cache, runtime, runtimeProfile).flatMap { file ->
                listOf(".bak", ".tmp").map { suffix ->
                    File(file.path + suffix).apply { writeText(deletedContent) }
                }
            }

            removeProfileFiles(deleted, cache, runtime, runtimeProfile, removeRuntime)

            assertFalse(deleted.exists())
            assertFalse(cache.exists())
            assertTrue(leftoverFiles.none(File::exists))
            assertEquals(!removeRuntime, runtime.exists())
            assertEquals(!removeRuntime, runtimeProfile.exists())
            assertEquals(survivorContent, unrelatedBackup.readText())

            MihomoProcess.prepareRuntimeConfig(survivor, directory, ipv6Enabled = false, debugLoggingEnabled = false)
            assertFalse(runtime.readText().contains(icon))
            assertTrue(runtime.readText().contains("Same"))
            assertEquals(survivorContent, survivor.readText())
        } finally {
            directory.deleteRecursively()
        }
    }
}
