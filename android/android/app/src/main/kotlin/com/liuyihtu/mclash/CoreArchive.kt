package com.liuyihtu.mclash

import java.io.File
import java.io.InputStream
import java.io.OutputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.nio.file.Files
import java.security.MessageDigest
import java.util.zip.GZIPInputStream

/** Limits both download and decompression; validates SHA-256, ABI, ELF type, bounds, symlinks, and 16 KiB LOAD alignment. */
internal object CoreArchive {
    const val MAX_BYTES = 128L * 1024 * 1024
    const val ELF_MACHINE_ARM64: Byte = 0xb7.toByte()
    const val ELF_MACHINE_X86_64: Byte = 0x3e
    private const val ELF_TYPE_EXEC = 2
    private const val ELF_TYPE_DYN = 3
    private const val PT_LOAD = 1
    private const val ANDROID_16K_ALIGN = 16384L
    private val SHA256_HEX_REGEX = Regex("[0-9a-fA-F]{64}")

    fun expectedElfMachine(abis: Iterable<String>): Byte = when {
        abis.any { it == "arm64-v8a" } -> ELF_MACHINE_ARM64
        abis.any { it == "x86_64" } -> ELF_MACHINE_X86_64
        else -> error("不支持的设备 ABI：${abis.joinToString()}")
    }

    fun copyLimited(input: InputStream, output: OutputStream) {
        val buffer = ByteArray(8192)
        var total = 0L
        while (true) {
            val count = input.read(buffer)
            if (count < 0) break
            total += count
            check(total <= MAX_BYTES) { "内核文件过大" }
            output.write(buffer, 0, count)
        }
    }

    fun normalizeSha256(raw: String): String {
        val normalized = raw.trim().removePrefix("sha256:").removePrefix("SHA256:")
        require(SHA256_HEX_REGEX.matches(normalized)) { "缺少有效的 SHA-256 校验值" }
        return normalized.lowercase()
    }

    fun sha256(file: File): String {
        require(!Files.isSymbolicLink(file.toPath())) { "拒绝校验符号链接文件：${file.name}" }
        require(file.isFile) { "待校验文件不存在：${file.name}" }
        val hash = MessageDigest.getInstance("SHA-256")
        file.inputStream().use { input ->
            val buffer = ByteArray(8192)
            while (true) {
                val count = input.read(buffer)
                if (count < 0) break
                hash.update(buffer, 0, count)
            }
        }
        return hash.digest().joinToString("") { "%02x".format(it.toInt() and 255) }
    }

    fun verifySha256(file: File, expectedDigest: String) {
        val normalized = normalizeSha256(expectedDigest)
        val actual = sha256(file)
        check(actual.equals(normalized, ignoreCase = true)) { "SHA-256 校验失败" }
    }

    fun resolveContainedFile(baseDir: File, fileName: String, allowNonExistent: Boolean = true): File {
        require(CoreDependency.isSafeFileName(fileName, allowReserved = false)) { "文件名不合法：$fileName" }
        val candidate = File(baseDir, fileName)
        require(!Files.isSymbolicLink(candidate.toPath())) { "拒绝使用符号链接文件：$fileName" }
        val baseCanonical = baseDir.canonicalFile
        val candidateCanonical = candidate.canonicalFile
        require(candidateCanonical.parentFile == baseCanonical) { "文件路径越界：$fileName" }
        if (!allowNonExistent) {
            require(candidate.isFile) { "文件不存在：$fileName" }
        }
        return candidate
    }

    fun isGzip(file: File): Boolean {
        if (Files.isSymbolicLink(file.toPath()) || file.length() < 2) return false
        val magic = ByteArray(2)
        file.inputStream().use { if (it.read(magic) != 2) return false }
        return magic[0] == 0x1f.toByte() && magic[1] == 0x8b.toByte()
    }

    fun verifyElf(
        file: File,
        expectedMachine: Byte = ELF_MACHINE_ARM64,
        requireSharedObject: Boolean = false,
        require16kAlignment: Boolean = false,
        label: String = "组件",
    ) {
        require(!Files.isSymbolicLink(file.toPath())) { "$label 不能是符号链接" }
        require(file.isFile) { "$label 文件不存在" }
        val fileLen = file.length()
        val header = ByteArray(64)
        require(fileLen >= header.size) { "$label ELF 文件不完整" }
        file.inputStream().use { require(it.read(header) == header.size) { "$label ELF 文件不完整" } }
        require(
            header[0] == 0x7f.toByte() && header[1] == 'E'.code.toByte() &&
                header[2] == 'L'.code.toByte() && header[3] == 'F'.code.toByte() &&
                header[4] == 2.toByte() && header[5] == 1.toByte() &&
                header[18] == expectedMachine && header[19] == 0.toByte(),
        ) {
            val expectedName = when (expectedMachine) {
                ELF_MACHINE_ARM64 -> "ARM64"
                ELF_MACHINE_X86_64 -> "x86_64"
                else -> "目标架构"
            }
            "$label 不是 Android $expectedName ELF 文件"
        }
        val buf = ByteBuffer.wrap(header).order(ByteOrder.LITTLE_ENDIAN)
        val eType = buf.getShort(16).toInt() and 0xffff
        if (requireSharedObject) {
            require(eType == ELF_TYPE_DYN) { "$label 不是共享库 (ET_DYN)" }
        } else {
            require(eType == ELF_TYPE_EXEC || eType == ELF_TYPE_DYN) {
                "$label 不是可执行 ELF 文件 (e_type=$eType)"
            }
        }
        val phOff = buf.getLong(32)
        val phEntSize = buf.getShort(54).toInt() and 0xffff
        val phNum = buf.getShort(56).toInt() and 0xffff
        if (require16kAlignment || phNum > 0) {
            require(phOff >= 64 && phEntSize >= 56 && phNum > 0) { "$label ELF 程序头无效" }
            val phTableSize = phEntSize.toLong() * phNum.toLong()
            require(phOff <= fileLen && phTableSize <= fileLen - phOff) {
                "$label ELF 程序头越界或文件被截断"
            }
        }
        if (require16kAlignment) {
            file.inputStream().use { input ->
                var skipped = 0L
                while (skipped < phOff) {
                    val s = input.skip(phOff - skipped)
                    require(s > 0) { "无法读取 $label 程序头" }
                    skipped += s
                }
                val entry = ByteArray(phEntSize)
                var loadCount = 0
                for (i in 0 until phNum) {
                    require(input.read(entry) == entry.size) { "$label 程序头不完整" }
                    val eb = ByteBuffer.wrap(entry).order(ByteOrder.LITTLE_ENDIAN)
                    val pType = eb.getInt(0)
                    if (pType == PT_LOAD) {
                        loadCount++
                        val pAlign = eb.getLong(48)
                        require(pAlign >= ANDROID_16K_ALIGN && pAlign % ANDROID_16K_ALIGN == 0L) {
                            "$label 共享库未按 16 KiB 对齐 (p_align=$pAlign)"
                        }
                    }
                }
                require(loadCount > 0) { "$label 共享库缺少 PT_LOAD 段" }
            }
        }
    }

    fun unpack(archive: File, target: File, digest: String, expectedMachine: Byte = ELF_MACHINE_ARM64) {
        require(digest.matches(Regex("sha256:[0-9a-fA-F]{64}"))) { "官方内核缺少 SHA-256 校验值" }
        verifySha256(archive, digest)
        val tmp = File(target.parentFile, "${target.name}.${java.util.UUID.randomUUID()}.tmp")
        try {
            GZIPInputStream(archive.inputStream()).use { input ->
                tmp.outputStream().use { copyLimited(input, it) }
            }
            verifyElf(tmp, expectedMachine)
            if (!tmp.renameTo(target)) {
                tmp.copyTo(target, overwrite = true)
                tmp.delete()
            }
        } finally {
            tmp.delete()
        }
    }

    private val GENERIC_SEMVER_REGEX = Regex("\\b(v?[0-9]+\\.[0-9]+\\.[0-9]+(?:-[0-9A-Za-z.-]+)?)\\b")
    private val GENERIC_IDENT_REGEX = Regex("^\\s*([A-Za-z][A-Za-z0-9._-]*)\\s+(?:[A-Za-z]+\\s+)?v?[0-9]+\\.[0-9]+\\.[0-9]+")

    fun detectKind(versionOutput: String, fallback: String = "generic"): String {
        val match = GENERIC_IDENT_REGEX.find(versionOutput)
        val ident = match?.groupValues?.get(1)?.trim()?.lowercase()
        if (!ident.isNullOrEmpty() && ident != "version") return ident
        val firstToken = versionOutput.trim().split(Regex("\\s+")).firstOrNull()?.lowercase()
        return firstToken?.takeIf { it.matches(Regex("[a-z][a-z0-9._-]*")) && it != "version" } ?: fallback
    }

    fun coreKind(versionOutput: String): String {
        version(versionOutput)
        return detectKind(versionOutput)
    }

    fun version(text: String, customRegex: String? = null): String {
        val pattern = customRegex?.trim().orEmpty()
        if (pattern.isNotEmpty()) {
            val match = Regex(pattern).find(text)
                ?: error("无法按自定义规则识别内核版本")
            val raw = (if (match.groupValues.size > 1) match.groupValues[1] else match.value).trim()
            require(raw.isNotEmpty()) { "自定义版本识别结果为空" }
            return if (raw.matches(Regex("[0-9]+\\.[0-9]+\\.[0-9]+(?:-[0-9A-Za-z.-]+)?"))) "v$raw" else raw
        }
        val mihomo = Regex("\\bMihomo\\s+(?:Meta\\s+)?(v[0-9]+\\.[0-9]+\\.[0-9]+(?:-[0-9A-Za-z.-]+)?)\\b", RegexOption.IGNORE_CASE)
            .find(text)?.groupValues?.get(1)
        if (mihomo != null) return mihomo
        val generic = GENERIC_SEMVER_REGEX.find(text)?.groupValues?.get(1)
        if (generic != null) return if (generic.startsWith("v")) generic else "v$generic"
        error("无法识别内核版本")
    }
}
