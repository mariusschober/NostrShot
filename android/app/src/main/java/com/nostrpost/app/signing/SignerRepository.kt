package com.nostrpost.app.signing

import android.content.Context
import android.util.Log
import com.nostrpost.app.nostr.Bech32
import com.nostrpost.app.nostr.EventFactory
import com.nostrpost.app.nostr.EventVerifier
import com.nostrpost.app.nostr.Hex
import com.nostrpost.app.nostr.NostrCrypto
import com.nostrpost.app.nostr.SecretGuard
import com.nostrpost.app.nostr.SignedEvent
import com.nostrpost.app.nostr.UnsignedEvent
import com.nostrpost.app.security.AndroidKeystoreSecretStore
import com.nostrpost.app.security.SecretUnavailableException
import com.nostrpost.app.storage.Preferences
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.withContext
import java.io.IOException

/**
 * Unified signer abstraction. Two modes: nip55 and local.
 */
class SignerRepository(
    private val context: Context,
    private val prefs: Preferences,
    private val secretStore: AndroidKeystoreSecretStore
) {

    sealed class SignOutcome {
        data class Signed(val event: SignedEvent) : SignOutcome()
        object Cancelled : SignOutcome()
        object SignerUnavailable : SignOutcome()

        /** [canRetry]: nothing is lost, and signing the same note again can simply work. */
        data class Error(val message: String, val canRetry: Boolean = false) : SignOutcome()
    }

    companion object {
        const val KEY_IN_NOTE = "This note contains a private key. Remove it before you publish."
        private const val NO_IDENTITY = "Choose who you post as in Settings."
        private const val BAD_ANSWER = "Your signer app sent no usable answer, so nothing was sent."
    }

    suspend fun getStoredPubkey(): String? = prefs.pubkeyFlow.first()
    suspend fun getStoredSignerMode(): String? = prefs.signerModeFlow.first()
    suspend fun getStoredSignerPackage(): String? = prefs.signerPackageFlow.first()

    fun isNip55Available(): Boolean = Nip55.isSignerAvailable(context)

    /**
     * Called after get_public_key Intent returns. Store pubkey + package.
     */
    suspend fun storeNip55Identity(pubkeyHex: String, packageName: String) {
        prefs.setIdentity(pubkeyHex, signerPackage = packageName)
    }

    /**
     * Stores an already-validated 32-byte private key. The caller keeps ownership of
     * [privKey32] and must zero it afterwards.
     */
    suspend fun storeLocalIdentity(privKey32: ByteArray, pubkeyHex: String) {
        require(privKey32.size == 32) { "Private key must be 32 bytes" }
        require(privKey32.any { it != 0.toByte() }) {
            "Refusing to store an all-zero private key"
        }
        require(NostrCrypto.pubkeyFromPrivBytes(privKey32).equals(pubkeyHex, ignoreCase = true)) {
            "This private key belongs to another identity"
        }
        var protection = "Unknown"
        // The real protection level is only knowable after the wrapping key exists.
        secretStore.storeSecret(privKey32) { lvl -> protection = lvl }
        try {
            prefs.setIdentity(pubkeyHex, protection = protection)
        } catch (e: IOException) {
            throw SecretUnavailableException(SecretUnavailableException.Reason.IO,
                "Your account could not be saved. Is the storage full?", e)
        }
    }

    /** The stored key in the form people keep as a backup. Only for showing it to its owner. */
    suspend fun backup(): String = withContext(Dispatchers.IO) {
        val key = secretStore.loadSecret()
        try {
            check(NostrCrypto.pubkeyFromPrivBytes(key) == getStoredPubkey()) {
                "The saved key belongs to another identity"
            }
            Bech32.encode("nsec", key)
        } finally {
            key.fill(0)
        }
    }

    /** The last stop before any signer sees a note, whatever screen it came from. */
    private fun holdsKey(content: String, tags: List<List<String>>, pubkey: String): Boolean =
        SecretGuard.containsKey(content, pubkey) ||
            tags.any { tag -> tag.any { SecretGuard.containsKey(it, pubkey) } }

    /**
     * Sign via local store (decrypt, sign, clear).
     */
    suspend fun signLocally(content: String, kind: Int = 1, tags: List<List<String>> = emptyList()): SignOutcome = withContext(Dispatchers.IO) {
        try {
            val pubkey = getStoredPubkey() ?: return@withContext SignOutcome.Error(NO_IDENTITY)
            if (holdsKey(content, tags, pubkey)) return@withContext SignOutcome.Error(KEY_IN_NOTE)
            val unsigned = EventFactory.createUnsigned(pubkey, content, kind, tags)
            val canonical = EventFactory.canonicalJson(unsigned)
            val id = EventFactory.computeId(canonical)
            val idBytes = Hex.decode(id)
            val privBytes = secretStore.loadSecret() // 32 bytes
            try {
                val sig = NostrCrypto.sign(idBytes, privBytes)
                val signed = EventFactory.createSigned(unsigned, sig)
                // verify before return
                if (!EventVerifier.verify(signed, unsigned)) {
                    return@withContext SignOutcome.Error("The signature didn’t check out, so nothing was sent.")
                }
                SignOutcome.Signed(signed)
            } finally {
                privBytes.fill(0)
            }
        } catch (e: SecretUnavailableException) {
            Log.w("SignerRepo", "Local key unavailable: ${e.reason}")
            SignOutcome.Error(e.message ?: AndroidKeystoreSecretStore.REIMPORT_MESSAGE, e.isTemporary)
        } catch (e: Exception) {
            Log.e("SignerRepo", "Local sign error", e)
            SignOutcome.Error("Your note couldn’t be signed, so nothing was sent.")
        }
    }

    /**
     * Attempt background ContentResolver signing. Null means fallback to Intent needed.
     */
    suspend fun tryBackgroundSign(content: String, kind: Int = 1, tags: List<List<String>> = emptyList()): SignOutcome? = withContext(Dispatchers.IO) {
        val mode = getStoredSignerMode()
        if (mode != "nip55") return@withContext null
        val pubkey = getStoredPubkey() ?: return@withContext SignOutcome.Error(NO_IDENTITY)
        val pkg = getStoredSignerPackage() ?: return@withContext SignOutcome.Error(NO_IDENTITY)
        // check package still installed
        if (!isPackageInstalled(pkg)) return@withContext SignOutcome.SignerUnavailable
        if (holdsKey(content, tags, pubkey)) return@withContext SignOutcome.Error(KEY_IN_NOTE)

        val unsigned = EventFactory.createUnsigned(pubkey, content, kind, tags)
        val eventJsonForSigner = EventFactory.unsignedToSignerJson(unsigned)
        val result = Nip55.tryContentResolverSign(context, eventJsonForSigner, pkg, pubkey)
        when (result) {
            is SignResult.Success -> {
                try {
                    val signed = EventFactory.signedEventFromJson(result.signedEventJson)
                    val error = SignerVerification.errorFor(signed, unsigned, result.signature)
                    if (error != null) return@withContext SignOutcome.Error(error)
                    SignOutcome.Signed(signed)
                } catch (e: Exception) {
                    SignOutcome.Error(BAD_ANSWER)
                }
            }
            is SignResult.Rejected -> SignOutcome.Cancelled
            is SignResult.Error -> SignOutcome.Error(result.message)
            null -> null // need Intent
        }
    }

    fun isPackageInstalled(pkg: String): Boolean {
        return try {
            if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.TIRAMISU) {
                context.packageManager.getPackageInfo(pkg, android.content.pm.PackageManager.PackageInfoFlags.of(0))
            } else {
                @Suppress("DEPRECATION")
                context.packageManager.getPackageInfo(pkg, 0)
            }
            true
        } catch (_: Exception) { false }
    }

    /** The exact unsigned event plus the Intent that asks the signer to sign it. */
    data class SignRequest(val intent: android.content.Intent, val unsigned: UnsignedEvent)

    /**
     * Build intent for interactive signing (to be launched via registerForActivityResult).
     * The caller keeps [SignRequest.unsigned] and verifies the response against it.
     */
    suspend fun buildSignIntent(content: String, kind: Int = 1, tags: List<List<String>> = emptyList()): SignRequest? = withContext(Dispatchers.IO) {
        val pubkey = getStoredPubkey() ?: return@withContext null
        val pkg = getStoredSignerPackage() ?: return@withContext null
        if (!isPackageInstalled(pkg) || holdsKey(content, tags, pubkey)) return@withContext null
        val unsigned = EventFactory.createUnsigned(pubkey, content, kind, tags)
        val eventJson = EventFactory.unsignedToSignerJson(unsigned)
        // Use id as extra for correlation (optional)
        val id = EventFactory.computeId(EventFactory.canonicalJson(unsigned))
        val intent = Nip55.createSignEventIntent(eventJson, pubkey, pkg, id)
        SignRequest(intent, unsigned)
    }

    /**
     * Parse result from sign_event Intent and require it to match [expected] exactly.
     */
    fun parseSignResult(data: android.content.Intent?, expected: UnsignedEvent): SignOutcome {
        if (data == null) return SignOutcome.Error(BAD_ANSWER)
        val rejected = data.getStringExtra("rejected")
        // Some implementations use boolean extra?
        val rejectedBool = data.getBooleanExtra("rejected", false)
        if (rejectedBool || rejected == "true") return SignOutcome.Cancelled
        // Also check resultCode handled by caller (RESULT_OK expected)
        val sig = data.getStringExtra("result")
        val eventJson = data.getStringExtra("event")
        if (sig.isNullOrBlank() || eventJson.isNullOrBlank()) {
            return SignOutcome.Error(BAD_ANSWER)
        }
        return try {
            val signed = EventFactory.signedEventFromJson(eventJson)
            val error = SignerVerification.errorFor(signed, expected, sig)
            if (error != null) return SignOutcome.Error(error)
            SignOutcome.Signed(signed)
        } catch (e: Exception) {
            SignOutcome.Error(BAD_ANSWER)
        }
    }

    /**
     * Reads who the person is from the answer of [asked], the signer they chose. An answer in
     * another app's name is refused.
     */
    fun parseGetPublicKeyResult(data: android.content.Intent?, asked: String): Pair<String, String>? {
        val answer = data?.getStringExtra("result")?.trim() ?: return null
        val named = data.getStringExtra("package")
        if (!named.isNullOrBlank() && named != asked) return null
        if (asked !in Nip55.getSignerPackages(context)) return null
        val pubkey = if (NostrCrypto.isValidPubHex(answer)) answer.lowercase() else try {
            Hex.encode(Bech32.decodeNpub(answer))
        } catch (_: Exception) {
            return null
        }
        return Pair(pubkey, asked)
    }

    /**
     * Remove the current identity. The draft and relay list are intentionally preserved:
     * switching signers must not discard an unpublished note or a curated relay set.
     */
    suspend fun clearIdentity() {
        withContext(kotlinx.coroutines.NonCancellable) {
            if (getStoredSignerMode() == "local") secretStore.clearSecret()
            prefs.clearIdentityOnly()
        }
    }
}
