package com.nostrpost.app.security

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.os.Handler
import android.os.Looper
import android.os.PersistableBundle
import java.security.MessageDigest

/**
 * Puts a private key on the clipboard so it can go into a password manager, and takes it off again.
 *
 * Android hides the text in its clipboard preview and lets only the app in front read the clipboard.
 * That is why a key copied a minute ago is removed at once while the app is open, and otherwise
 * when the person returns. Anything copied later stays where it is.
 */
internal object SecretClip {
    private const val STAY_MS = 60_000L
    private const val SENSITIVE = "android.content.extra.IS_SENSITIVE" // ClipDescription, API 33

    private val main = Handler(Looper.getMainLooper())
    private var print: ByteArray? = null // SHA-256, so the key itself is not kept here
    private var isDue = false

    fun copy(context: Context, label: String, secret: String) {
        val clipboard = context.getSystemService(ClipboardManager::class.java) ?: return
        val clip = ClipData.newPlainText(label, secret)
        clip.description.extras = PersistableBundle().apply { putBoolean(SENSITIVE, true) }
        clipboard.setPrimaryClip(clip)
        print = digest(secret)
        isDue = false
        val app = context.applicationContext
        main.removeCallbacksAndMessages(null)
        main.postDelayed({
            isDue = true
            clearIfDue(app)
        }, STAY_MS)
    }

    /** Call when the app comes to the front: only then may it look at the clipboard. */
    fun clearIfDue(context: Context) {
        if (!isDue) return
        val expected = print ?: return
        val clipboard = context.getSystemService(ClipboardManager::class.java) ?: return
        val current = read(clipboard) ?: return
        if (MessageDigest.isEqual(digest(current), expected)) clear(clipboard)
        print = null
        isDue = false
    }

    /** Removes [secret] from the clipboard if it is still there, after it was pasted into the app. */
    fun clear(context: Context, secret: String) {
        val clipboard = context.getSystemService(ClipboardManager::class.java) ?: return
        if (read(clipboard)?.trim() == secret.trim()) clear(clipboard)
    }

    private fun read(clipboard: ClipboardManager): String? = try {
        clipboard.primaryClip?.takeIf { it.itemCount > 0 }?.getItemAt(0)?.text?.toString()
    } catch (_: Exception) {
        null
    }

    private fun clear(clipboard: ClipboardManager) {
        try { clipboard.clearPrimaryClip() } catch (_: Exception) {}
    }

    private fun digest(text: String) = MessageDigest.getInstance("SHA-256").digest(text.toByteArray())
}
