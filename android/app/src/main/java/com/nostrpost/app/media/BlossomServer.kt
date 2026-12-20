package com.nostrpost.app.media

import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import java.net.URI

/** Uploads only go to base. A CDN, when configured, may serve the public link but
 * never receives the file or the signed token from this app. */
@ConsistentCopyVisibility
data class BlossomServer private constructor(val base: HttpUrl, val cdn: HttpUrl?) {
    val address: String get() = base.toString().removeSuffix("/")
    val destination: String get() = address.removePrefix("https://")
    val uploadUrl: HttpUrl get() = base.newBuilder().addPathSegment("upload").build()

    internal fun accepts(url: HttpUrl): Boolean {
        fun matches(origin: HttpUrl) = url.host == origin.host && url.port == origin.port
        if (matches(base) || cdn?.let(::matches) == true) return true
        // The built-in service returns URLs on its media subdomains.
        return this == DEFAULT && url.port == 443 &&
            (url.host == "nostr.build" || url.host.endsWith(".nostr.build"))
    }

    companion object {
        const val DEFAULT_ADDRESS = "https://blossom.nostr.build"
        val DEFAULT = requireNotNull(parse(DEFAULT_ADDRESS))
        private fun url(input: String, originOnly: Boolean): HttpUrl? {
            val text = input.trim()
            if (text.isEmpty() || text.length > 512 || text.any { it.isWhitespace() || it.isISOControl() }) return null
            val full = if ("://" in text) text else "https://$text"
            val uri = runCatching { URI(full) }.getOrNull() ?: return null
            if (!uri.scheme.equals("https", true) || uri.host.isNullOrEmpty() ||
                uri.rawUserInfo != null || uri.rawQuery != null || uri.rawFragment != null ||
                uri.rawAuthority.endsWith(':') || uri.host.endsWith('.')) return null
            val path = uri.rawPath.orEmpty().trimEnd('/')
            if (originOnly && path.isNotEmpty()) return null
            if (path.isNotEmpty() && path.drop(1).split('/').any {
                it.isEmpty() || it == "." || it == ".." || !it.matches(Regex("[a-zA-Z0-9._~-]+"))
            }) return null
            val parsed = full.toHttpUrlOrNull() ?: return null
            val basePath = path.removeSuffix("/upload")
            if (basePath.endsWith("/upload")) return null
            return parsed.newBuilder().encodedPath("$basePath/").build()
        }

        fun parse(address: String, publicOrigin: String = ""): BlossomServer? {
            val base = url(address, false) ?: return null
            val cdn = if (publicOrigin.isBlank()) null else url(publicOrigin, true) ?: return null
            return BlossomServer(base, cdn)
        }
    }
}
