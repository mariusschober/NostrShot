package com.nostrpost.app.media

import org.junit.Assert.*
import org.junit.Test

class BlossomServerTest {
    private val hash = "ab".repeat(32)

    @Test fun normalizesPasteAndScopesAuthorizationToHostname() {
        val s = requireNotNull(BlossomServer.parse("  HTTPS://Media.Example:8443/Files/upload/ "))
        assertEquals("https://media.example:8443/Files", s.address)
        assertEquals("https://media.example:8443/Files/upload", s.uploadUrl.toString())
        assertEquals(s, BlossomServer.parse(s.address))
        assertEquals("https://media.example/upload", BlossomServer.parse("media.example/")!!.uploadUrl.toString())
        assertEquals(listOf("server", "media.example"), Blossom.authorization(s, hash, 42).last())
        val link = "https://media.example:8443/Files/$hash.mp4"
        assertEquals(link, Blossom.publicUrl(link, hash, s))
    }

    @Test fun rejectsCredentialsTrackingAndWrongProtocols() {
        for (invalid in listOf("", "http://media.example", "wss://relay.example", "https:///file", "my server",
            "host.example:0","https://host.example:65536","https://user:pass@media.example",
            "https://@media.example", "https://media.example?key=secret", "https://media.example#me",
            "https://media.example/a/../b", "https://media.example/%2e%2e/a", "https://media.example/upload/upload")) {
            assertNull(invalid, BlossomServer.parse(invalid))
        }
        assertNull(BlossomServer.parse("media.example", "cdn.example/test"))
    }

    @Test fun onlyAcceptsConfiguredOriginsAndExpectedHash() {
        val server = requireNotNull(BlossomServer.parse("media.example", "cdn.example"))
        val link = "https://cdn.example/files/$hash.jpg"
        assertEquals(link, Blossom.publicUrl(link, hash, server))
        for (bad in listOf("https://image.nostr.build/$hash.jpg","https://media.example:8443/$hash",
            "https://cdn.example.evil.org/$hash", "https://media.example@cdn.example/$hash",
            "https://elsewhere.test/$hash", "$link?track", link.replace(hash, "0".repeat(64)))) {
            assertThrows(IllegalArgumentException::class.java) { Blossom.publicUrl(bad, hash, server) }
        }
        assertThrows(IllegalArgumentException::class.java) {
            Blossom.publicUrl(link, hash, requireNotNull(BlossomServer.parse("media.example")))
        }
    }
}
