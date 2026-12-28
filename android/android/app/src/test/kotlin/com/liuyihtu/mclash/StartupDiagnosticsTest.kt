package com.liuyihtu.mclash

import org.junit.Assert.*
import org.junit.Test
import java.io.File
import java.nio.file.Files

class StartupDiagnosticsTest {
    @Test fun unavailableRuntimeIsLocalToDiagnostics() {
        val dir = Files.createTempDirectory("diagnostics").toFile()
        try {
            val runtime = File(dir, "runtime.yaml")
            assertTrue(StartupDiagnostics.listener(runtime).contains("尚未生成"))
            assertThrows(IllegalArgumentException::class.java) { CoreConnectionSettings.fromRuntime(runtime) }
            runtime.writeText("secret: [private-value")
            assertFalse(StartupDiagnostics.listener(runtime).contains("private-value"))
            runtime.writeText("external-controller: 127.0.0.1:9191\nmixed-port: 17890\nsecret: private-value\nexternal-ui-url: https://example.invalid/private-value")
            val text = StartupDiagnostics.listener(runtime)
            assertTrue(text.contains("127.0.0.1:9191"))
            assertTrue(text.contains("17890"))
            assertFalse(text.contains("private-value"))
        } finally { dir.deleteRecursively() }
    }

    @Test fun redactsUrlsSecretsAndExceptionDetails() {
        val value = "private-value"
        for (line in listOf("password: $value", "token=$value", "Authorization: Bearer $value",
            "https://example.invalid/$value", "vmess://$value", "access_token=$value")) {
            assertFalse(StartupDiagnostics.item { line }.contains(value))
        }
        assertFalse(StartupDiagnostics.item { error(value) }.contains(value))
    }
}
