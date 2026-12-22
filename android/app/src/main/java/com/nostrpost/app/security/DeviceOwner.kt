package com.nostrpost.app.security

import android.app.KeyguardManager
import android.content.Context
import android.content.Intent

/**
 * Lets the person holding the phone prove that it is theirs, with the same fingerprint, face, PIN
 * or pattern that unlocks it. Android shows and checks this screen, so the app learns only yes or no.
 *
 * It is a question to a person and stops someone who picked up an unlocked phone. It does not
 * encrypt the key a second time. A key bound to the screen lock would be destroyed for good when
 * the lock is turned off, and nobody should lose an identity to a settings change.
 */
internal object DeviceOwner {
    /** Without a screen lock there is nothing to ask for. */
    fun canAsk(context: Context): Boolean = keyguard(context)?.isDeviceSecure == true

    /** The system screen to launch for a result, or null when the phone has no screen lock. */
    @Suppress("DEPRECATION") // The replacement needs one more permission and shows the same sheet.
    fun question(context: Context, title: String, reason: String): Intent? =
        keyguard(context)?.createConfirmDeviceCredentialIntent(title, reason)

    private fun keyguard(context: Context) = context.getSystemService(KeyguardManager::class.java)
}
