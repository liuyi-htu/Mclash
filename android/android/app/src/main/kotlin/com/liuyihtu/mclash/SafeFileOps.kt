package com.liuyihtu.mclash

import java.io.File
import java.io.RandomAccessFile

internal val MRS_ZSTD_MAGIC = byteArrayOf(0x28, 0xb5.toByte(), 0x2f, 0xfd.toByte())

internal fun isValidMrsFile(file: File): Boolean {
    if (!file.isFile || file.length() < MRS_ZSTD_MAGIC.size) return false
    return runCatching {
        val header = ByteArray(MRS_ZSTD_MAGIC.size)
        file.inputStream().use { input ->
            var offset = 0
            while (offset < header.size) {
                val read = input.read(header, offset, header.size - offset)
                if (read <= 0) return@use false
                offset += read
            }
            header.contentEquals(MRS_ZSTD_MAGIC)
        }
    }.getOrDefault(false)
}

internal fun writeFileAtomically(target: File, bytes: ByteArray, mode600: Boolean = false) {
    val parent = target.parentFile ?: error("目标文件缺少父目录：${target.path}")
    parent.mkdirs()
    val temporary = File.createTempFile(".${target.name}.", ".tmp", parent)
    try {
        temporary.outputStream().use { output ->
            output.write(bytes)
            output.flush()
            output.fd.sync()
        }
        if (mode600) {
            temporary.setReadable(false, false)
            temporary.setReadable(true, true)
            temporary.setWritable(false, false)
            temporary.setWritable(true, true)
        }
        if (!temporary.renameTo(target)) {
            error("无法原子替换文件：${target.name}")
        }
    } finally {
        if (temporary.exists()) temporary.delete()
    }
}

internal fun readTailLines(file: File, maxLines: Int, maxBytes: Int = 128 * 1024): String {
    if (!file.isFile) return ""
    val length = file.length()
    if (length <= 0L) return ""
    val toRead = minOf(length, maxBytes.toLong()).toInt()
    val bytes = ByteArray(toRead)
    RandomAccessFile(file, "r").use { raf ->
        raf.seek(length - toRead)
        raf.readFully(bytes)
    }
    var start = 0
    if (length > toRead) {
        while (start < bytes.size && (bytes[start].toInt() and 0xc0) == 0x80) start++
    }
    val text = String(bytes, start, bytes.size - start, Charsets.UTF_8)
    val lines = text.lines()
    return lines.takeLast(maxLines).joinToString("\n")
}

private val REDACT_AUTH_HEADER = Regex("""(?i)(authorization\s*[:=]\s*(?:bearer|basic)\s+)[^\s"',;]+""")
private val REDACT_URL_CREDS = Regex("""(https?://|socks5h?://)([^/\s:@]+):([^/\s@]+)@""")
private val REDACT_QUERY_SECRETS = Regex("""(?i)([?&](?:token|password|passwd|pwd|secret|key|auth|access_token|api_key)=)[^&\s"'#]+""")
private val REDACT_YAML_SECRETS = Regex("""(?im)^(\s*(?:secret|password|passwd|uuid|token|private-key)\s*:\s*)(.+?)\s*$""")
private val REDACT_INLINE_SECRETS = Regex("""(?i)(\b(?:secret|password|passwd|uuid|token|private-key)\s*[:=]\s*)(?:'([^']+)'|"([^"]+)"|([^\s"',;]+))""")
private val REDACT_JSON_SECRETS = Regex("""(?i)("(?:secret|password|passwd|uuid|token|authorization)"\s*:\s*")([^"]*)(")""")

internal fun redactSensitiveText(text: String): String {
    if (text.isEmpty()) return text
    var redacted = REDACT_AUTH_HEADER.replace(text, "$1<redacted>")
    redacted = REDACT_URL_CREDS.replace(redacted, "$1$2:<redacted>@")
    redacted = REDACT_QUERY_SECRETS.replace(redacted, "$1<redacted>")
    redacted = REDACT_JSON_SECRETS.replace(redacted, "$1<redacted>$3")
    redacted = REDACT_YAML_SECRETS.replace(redacted) { match ->
        val value = match.groupValues[2].trim().trim('"', '\'')
        if (value.isEmpty()) match.value else "${match.groupValues[1]}<redacted>"
    }
    redacted = REDACT_INLINE_SECRETS.replace(redacted) { match ->
        "${match.groupValues[1]}<redacted>"
    }
    return redacted
}

private val SEMVER_REGEX = Regex("""(?i)\bv?(\d+)\.(\d+)\.(\d+)\b""")

internal fun compareSemver(left: String, right: String): Int? {
    val l = SEMVER_REGEX.find(left) ?: return null
    val r = SEMVER_REGEX.find(right) ?: return null
    for (i in 1..3) {
        val lv = l.groupValues[i].toIntOrNull() ?: return null
        val rv = r.groupValues[i].toIntOrNull() ?: return null
        if (lv != rv) return lv.compareTo(rv)
    }
    return 0
}
