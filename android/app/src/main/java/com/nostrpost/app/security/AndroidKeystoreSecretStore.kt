package com.nostrpost.app.security

import android.content.Context
import android.os.Build
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyPermanentlyInvalidatedException
import android.security.keystore.KeyProperties
import android.security.keystore.StrongBoxUnavailableException
import android.util.Log
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext
import java.io.File
import java.io.FileOutputStream
import java.nio.file.Files
import java.nio.file.StandardCopyOption
import java.security.KeyStore
import java.security.MessageDigest
import javax.crypto.AEADBadTagException
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * Keeps the Nostr private key (32 bytes) encrypted with a key that never leaves Android's Keystore
 * (StrongBox if the phone has it, else its secure hardware).
 * `nostr_secret.enc` = iv(12) || ciphertext+tag(32+16), AES/GCM/NoPadding.
 *
 * Three rules keep a key from being lost:
 * - Reading never creates, replaces or deletes anything. Only [clearSecret] (an explicit "remove
 *   key") deletes the wrapping key and the file.
 * - A new file replaces the old one only after it was read back from storage and opened again.
 * - "Android's key store did not answer" is not "the key is gone". Only the second one may ask
 *   the person to import their key again.
 */
class AndroidKeystoreSecretStore internal constructor(
    private val keyProvider: WrappingKeyProvider,
    private val secretFile: File,
    private val ioDispatcher: CoroutineDispatcher = Dispatchers.IO
) : SecretStore {

    constructor(context: Context) : this(
        AndroidWrappingKeyProvider(context),
        File(context.filesDir, FILE_NAME)
    )

    companion object {
        internal const val FILE_NAME = "nostr_secret.enc"
        private const val TRANSFORMATION = "AES/GCM/NoPadding"
        private const val GCM_TAG_BITS = 128
        private const val IV_BYTES = 12

        /** Pauses before asking Android's key store again. */
        private val PAUSES = longArrayOf(80, 250)

        const val REIMPORT_MESSAGE =
            "This phone can no longer open your saved key. Re-import your nsec to post again."
        const val BUSY_MESSAGE =
            "Your key is safe, but Android's key store did not answer. Try again."
    }

    override suspend fun hasSecret(): Boolean = withContext(ioDispatcher) {
        try {
            secretFile.exists() && secretFile.length() > IV_BYTES
        } catch (_: Exception) {
            false
        }
    }

    override suspend fun storeSecret(
        privKey32: ByteArray,
        protectionLevelOut: ((String) -> Unit)?
    ): Unit = withContext(ioDispatcher) {
        require(privKey32.size == 32) { "Private key must be 32 bytes" }
        val (key, level) = try {
            keyProvider.getOrCreateKey()
        } catch (e: SecretUnavailableException) {
            throw e
        } catch (e: Exception) {
            throw notSaved(e)
        }
        val sealed = try {
            seal(privKey32, key)
        } catch (e: Exception) {
            throw notSaved(e)
        }
        try {
            replaceFile(sealed, privKey32)
        } finally {
            sealed.fill(0)
        }
        protectionLevelOut?.invoke(level)
    }

    private fun seal(secret: ByteArray, key: SecretKey): ByteArray {
        val cipher = Cipher.getInstance(TRANSFORMATION)
        cipher.init(Cipher.ENCRYPT_MODE, key)
        val iv = cipher.iv
        check(iv.size == IV_BYTES) { "Unexpected IV size ${iv.size}" }
        return iv + cipher.doFinal(secret) // includes GCM tag
    }

    /**
     * Writes next to the old file, opens that copy again, and only then lets it take the old
     * file's place. A key that could not be read back must never push out one that can.
     */
    private suspend fun replaceFile(sealed: ByteArray, secret: ByteArray) {
        val dir = secretFile.parentFile
        if (dir == null || !dir.exists() && !dir.mkdirs()) throw notSaved()
        val copy = File(dir, "${secretFile.name}.tmp")
        try {
            FileOutputStream(copy).use {
                it.write(sealed)
                it.flush()
                it.fd.sync()
            }
            val opened = patiently { open(copy.readBytes()) }
            val same = MessageDigest.isEqual(opened, secret)
            opened.fill(0)
            if (!same) throw notSaved()
            try {
                Files.move(
                    copy.toPath(),
                    secretFile.toPath(),
                    StandardCopyOption.REPLACE_EXISTING,
                    StandardCopyOption.ATOMIC_MOVE
                )
            } catch (e: Exception) {
                // Some filesystems do not support atomic moves; renameTo still replaces in place.
                if (!copy.renameTo(secretFile)) throw notSaved(e)
            }
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            throw notSaved(e)
        } finally {
            try { if (copy.exists()) copy.delete() } catch (_: Exception) {}
        }
    }

    private fun notSaved(cause: Exception? = null) = SecretUnavailableException(
        SecretUnavailableException.Reason.IO,
        "Your key could not be saved on this phone. Nothing was changed. Try again.",
        cause
    )

    override suspend fun loadSecret(): ByteArray = withContext(ioDispatcher) {
        if (!secretFile.exists()) throw lost(SecretUnavailableException.Reason.KEY_MISSING)
        val sealed = try {
            secretFile.readBytes()
        } catch (e: Exception) {
            throw SecretUnavailableException(
                SecretUnavailableException.Reason.IO,
                "Your saved key could not be read right now. Try again.",
                e
            )
        }
        patiently { open(sealed) }
    }

    private fun open(sealed: ByteArray): ByteArray {
        if (sealed.size <= IV_BYTES + GCM_TAG_BITS / 8) {
            throw lost(SecretUnavailableException.Reason.CORRUPT)
        }
        try {
            val key = keyProvider.getExistingKey()
                ?: throw lost(SecretUnavailableException.Reason.KEY_MISSING)
            val cipher = Cipher.getInstance(TRANSFORMATION)
            cipher.init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(GCM_TAG_BITS, sealed, 0, IV_BYTES))
            return cipher.doFinal(sealed, IV_BYTES, sealed.size - IV_BYTES)
        } catch (e: SecretUnavailableException) {
            throw e
        } catch (e: KeyPermanentlyInvalidatedException) {
            throw lost(SecretUnavailableException.Reason.KEY_INVALIDATED, e)
        } catch (e: AEADBadTagException) {
            throw lost(SecretUnavailableException.Reason.CORRUPT, e)
        } catch (e: Exception) {
            // Everything else means that the key store could not do its work just now. It reports
            // a restart, a full queue or a hardware hiccup as many different exceptions.
            throw SecretUnavailableException(SecretUnavailableException.Reason.BUSY, BUSY_MESSAGE, e)
        }
    }

    private fun lost(reason: SecretUnavailableException.Reason, cause: Exception? = null) =
        SecretUnavailableException(reason, REIMPORT_MESSAGE, cause)

    /**
     * Asks again after a short pause when the key store did not answer. A missing key is worth a
     * second look too: up to Android 11 a failed question looks exactly like "there is none".
     */
    private suspend fun <T> patiently(work: () -> T): T {
        for (pause in PAUSES) {
            try {
                return work()
            } catch (e: SecretUnavailableException) {
                if (e.reason != SecretUnavailableException.Reason.BUSY &&
                    e.reason != SecretUnavailableException.Reason.KEY_MISSING) throw e
            }
            delay(pause)
        }
        return work()
    }

    override suspend fun clearSecret(): Unit = withContext(ioDispatcher) {
        keyProvider.deleteKey()
        check(!secretFile.exists() || secretFile.delete()) { "Could not delete the encrypted key file" }
    }

    override suspend fun getProtectionLevel(): String? = withContext(ioDispatcher) {
        try {
            val key = keyProvider.peekKey() ?: return@withContext null
            keystoreProtectionLevelOf(key)
        } catch (_: Exception) {
            null
        }
    }
}

/** Maps a wrapping key to the user-visible protection level, without ever creating a key. */
internal fun keystoreProtectionLevelOf(key: SecretKey): String {
    return try {
        val factory = javax.crypto.SecretKeyFactory.getInstance(
            key.algorithm,
            AndroidWrappingKeyProvider.ANDROID_KEYSTORE
        )
        val info = factory.getKeySpec(
            key,
            android.security.keystore.KeyInfo::class.java
        ) as android.security.keystore.KeyInfo
        val strongBox = Build.VERSION.SDK_INT >= Build.VERSION_CODES.S &&
            info.isInsideSecureHardware &&
            info.securityLevel == KeyProperties.SECURITY_LEVEL_STRONGBOX
        protectionLevelLabel(info.isInsideSecureHardware, strongBox)
    } catch (_: Exception) {
        "Unknown"
    }
}

/** Pure mapping so the reported security claim can be unit-tested. */
internal fun protectionLevelLabel(insideSecureHardware: Boolean, strongBox: Boolean): String = when {
    insideSecureHardware && strongBox -> "StrongBox"
    insideSecureHardware -> "Hardware-backed"
    else -> "Software"
}

/**
 * Abstraction over the AndroidKeyStore wrapping key, so the read/create/delete invariants can be
 * unit-tested with a fake provider (the real AndroidKeyStore is not available on the JVM).
 */
internal interface WrappingKeyProvider {
    /**
     * Returns the existing key, or null when there is none. Never creates one, and throws when the
     * key store could not answer.
     */
    fun getExistingKey(): SecretKey?

    /** Returns the existing key without surfacing errors. Never creates one. */
    fun peekKey(): SecretKey?

    /** Returns the existing key, or creates one only when none exists. */
    fun getOrCreateKey(): Pair<SecretKey, String>

    fun deleteKey()
}

internal class AndroidWrappingKeyProvider(private val context: Context) : WrappingKeyProvider {

    companion object {
        const val ANDROID_KEYSTORE = "AndroidKeyStore"
        private const val TAG = "KeystoreKey"
        private const val ALIAS = "nostr_wrap_key"
    }

    /** Asked for anew each time, so a restarted key store service is never held on to. */
    private fun keyStore(): KeyStore = KeyStore.getInstance(ANDROID_KEYSTORE).apply { load(null) }

    // getKey() answers null for "there is none" and throws for "could not look". containsAlias()
    // answers false for both, so it must not decide whether a key is gone or may be created.
    override fun getExistingKey(): SecretKey? = keyStore().getKey(ALIAS, null) as? SecretKey

    override fun peekKey(): SecretKey? = try {
        getExistingKey()
    } catch (_: Exception) {
        null
    }

    override fun getOrCreateKey(): Pair<SecretKey, String> {
        val existing = getExistingKey() ?: return createKey()
        return Pair(existing, keystoreProtectionLevelOf(existing))
    }

    private fun createKey(): Pair<SecretKey, String> {
        val hasStrongBox = try {
            context.packageManager.hasSystemFeature(
                android.content.pm.PackageManager.FEATURE_STRONGBOX_KEYSTORE
            )
        } catch (_: Exception) {
            false
        }
        var lastException: Exception? = null
        val attempts = mutableListOf<Pair<Boolean, String>>()
        if (hasStrongBox) attempts.add(Pair(true, "StrongBox"))
        attempts.add(Pair(false, "Hardware-backed"))
        for ((useStrongBox, label) in attempts) {
            try {
                val key = generateKey(useStrongBox)
                Log.i(TAG, "Created wrapping key with $label (hasStrongBox=$hasStrongBox)")
                return Pair(key, keystoreProtectionLevelOf(key))
            } catch (e: StrongBoxUnavailableException) {
                Log.w(TAG, "StrongBox unavailable, fallback: ${e.message}")
                lastException = e
                continue
            } catch (e: Exception) {
                Log.w(TAG, "Failed to create key with $label: ${e.message}", e)
                lastException = e
                // Only clean up a partially-created key when this call created the alias.
                try { deleteKey() } catch (_: Exception) {}
                if (useStrongBox) continue else throw e
            }
        }
        throw SecretUnavailableException(
            SecretUnavailableException.Reason.KEY_MISSING,
            "This phone could not make a safe place for your key. Nothing was saved. Restart it and try again.",
            lastException
        )
    }

    private fun generateKey(useStrongBox: Boolean): SecretKey {
        val keyGen = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, ANDROID_KEYSTORE)
        val builder = KeyGenParameterSpec.Builder(
            ALIAS,
            KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT
        )
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .setRandomizedEncryptionRequired(true)
            .setKeySize(256)
            // Never bound to the screen lock: Android destroys such a key for good when the lock
            // is turned off, and the Nostr key with it. See [DeviceOwner] for asking the person.
            .setUserAuthenticationRequired(false)

        if (useStrongBox) builder.setIsStrongBoxBacked(true)
        keyGen.init(builder.build())
        return keyGen.generateKey()
    }

    /** Does nothing when there is no key, and throws when it could not be deleted. */
    override fun deleteKey() = keyStore().deleteEntry(ALIAS)
}
