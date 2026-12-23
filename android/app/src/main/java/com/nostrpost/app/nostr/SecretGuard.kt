package com.nostrpost.app.nostr

/** Stops a private key from ending up in a public note or in the saved draft. */
internal object SecretGuard {
    private const val DIGITS = "[023456789acdefghjklmnpqrstuvwxyz]"
    private val bech32Key = Regex("nsec1$DIGITS{58,}|ncryptsec1$DIGITS{100,}", RegexOption.IGNORE_CASE)
    private val hexRun = Regex("(?<![0-9a-fA-F])[0-9a-fA-F]{64}(?![0-9a-fA-F])")

    /**
     * Finds `nsec1…` and `ncryptsec1…` keys, and the raw hex form of this account's own key.
     * Other 64-digit hex strings are ordinary event ids and stay untouched.
     */
    fun keyRange(text: String, owner: String?): IntRange? {
        bech32Key.find(text)?.let { return it.range }
        if (owner == null) return null
        return hexRun.findAll(text).firstOrNull { opens(it.value, owner) }?.range
    }

    fun containsKey(text: String, owner: String?): Boolean = keyRange(text, owner) != null

    /** The text with every key taken out, so the rest of a draft can still be saved. */
    fun redacted(text: String, owner: String?): String {
        var clean = text
        while (true) clean = clean.removeRange(keyRange(clean, owner) ?: return clean)
    }

    private fun opens(hex: String, owner: String): Boolean {
        val key = Hex.decode(hex)
        return try {
            NostrCrypto.pubkeyFromPrivBytes(key).equals(owner, ignoreCase = true)
        } catch (_: Exception) {
            false
        } finally {
            key.fill(0)
        }
    }
}
