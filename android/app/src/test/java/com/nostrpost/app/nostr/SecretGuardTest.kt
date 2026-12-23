package com.nostrpost.app.nostr

import org.junit.Assert.*
import org.junit.Test

/** A private key must never leave in a note, however it was written. */
class SecretGuardTest {
    private val secret = ByteArray(32) { (it + 1).toByte() }
    private val owner = NostrCrypto.pubkeyFromPrivBytes(secret)
    private val nsec = Bech32.encode("nsec", secret)
    private val hex = Hex.encode(secret)

    @Test fun findsEveryKindOfPrivateKey() {
        val encrypted = "ncryptsec1" + "q".repeat(150)
        for (key in listOf(nsec, nsec.uppercase(), encrypted, hex, hex.uppercase())) {
            assertTrue(key, SecretGuard.containsKey("Look: $key, nice", owner))
            assertEquals("Look: , nice", SecretGuard.redacted("Look: $key, nice", owner))
        }
        // Glued to other words, like after a careless paste.
        assertTrue(SecretGuard.containsKey("key=$nsec.", null))
        assertTrue(SecretGuard.containsKey("nostr:$nsec", null))
    }

    @Test fun takesOutSeveralKeysAtOnce() {
        assertEquals("a  b  c", SecretGuard.redacted("a $nsec b $hex c", owner))
    }

    @Test fun leavesPublicThingsAlone() {
        val npub = Bech32.toNpub(owner)
        for (text in listOf("Follow $npub", "Note ${"ab".repeat(32)}", "Me: $owner", "nsec1 is a prefix",
            "https://image.nostr.build/${"0f".repeat(32)}.jpg", "f$hex")) {
            assertFalse(text, SecretGuard.containsKey(text, owner))
            assertEquals(text, SecretGuard.redacted(text, owner))
        }
        assertFalse("Nobody's key is known yet", SecretGuard.containsKey(hex, null))
    }
}
