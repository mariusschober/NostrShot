package com.nostrpost.app.signing

import com.nostrpost.app.nostr.EventVerifier
import com.nostrpost.app.nostr.SignedEvent
import com.nostrpost.app.nostr.UnsignedEvent

/** Validates an external signer's response against the exact unsigned event we sent. */
internal object SignerVerification {

    /**
     * Returns null when the response is safe to publish, or a user-facing error message.
     * The signature returned in the response must also match the signature inside the event.
     */
    fun errorFor(
        signed: SignedEvent,
        expected: UnsignedEvent,
        returnedSignature: String?
    ): String? {
        if (!signed.pubkey.equals(expected.pubkey, ignoreCase = true)) {
            return "Your signer app signed as somebody else. Nothing was sent."
        }
        if (signed.createdAt != expected.createdAt) {
            return "Your signer app changed the timestamp of the note. Nothing was sent."
        }
        if (signed.kind != expected.kind) {
            return "Your signer app changed the type of the note. Nothing was sent."
        }
        if (signed.tags != expected.tags) {
            return "Your signer app changed the tags of the note. Nothing was sent."
        }
        if (signed.content != expected.content) {
            return "Your signer app changed the text of the note. Nothing was sent."
        }
        if (!returnedSignature.isNullOrBlank() &&
            !signed.sig.equals(returnedSignature, ignoreCase = true)
        ) {
            return "Your signer app sent two different signatures. Nothing was sent."
        }
        if (!EventVerifier.verify(signed, expected)) {
            return "The signature from your signer app isn’t valid. Nothing was sent."
        }
        return null
    }
}
