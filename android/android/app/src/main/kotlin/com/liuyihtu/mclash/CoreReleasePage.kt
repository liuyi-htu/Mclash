package com.liuyihtu.mclash

/** Parse GitHub release redirect URL and exact asset digest for any configured repository. */
internal object CoreReleasePage {
    fun version(
        url: String,
        repo: String = CoreDescriptor.DEFAULT_MIHOMO_REPO,
    ): String {
        val escapedRepo = Regex.escape(repo.trim())
        return Regex("^https://github\\.com/$escapedRepo/releases/tag/(v?[0-9]+\\.[0-9]+\\.[0-9]+(?:-[0-9A-Za-z.-]+)?)$")
            .matchEntire(url)?.groupValues?.get(1)
            ?.let { if (it.startsWith("v")) it else "v$it" }
            ?: error("Release 页面地址无效")
    }

    fun digest(
        version: String,
        html: String,
        assetName: String = "mihomo-android-arm64-v8-$version.gz",
    ): String {
        require(version.matches(Regex("v?[0-9]+\\.[0-9]+\\.[0-9]+(?:-[0-9A-Za-z.-]+)?")))
        val attributes = Regex("<clipboard-copy\\b[^>]*>").findAll(html)
            .map { it.value }.filter { it.contains("aria-label=\"Copy to clipboard digest for $assetName\"") }.toList()
        require(attributes.size == 1) { "Release 页面缺少 $assetName 的 SHA-256 校验值" }
        return Regex("\\bvalue=\"(sha256:[a-fA-F0-9]{64})\"").find(attributes.single())
            ?.groupValues?.get(1) ?: error("Release 页面内核 SHA-256 校验值无效")
    }
}
