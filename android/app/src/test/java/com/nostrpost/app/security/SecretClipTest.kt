package com.nostrpost.app.security

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.os.Looper
import androidx.test.core.app.ApplicationProvider
import java.time.Duration
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

/** A copied private key does not stay on the clipboard, and nothing else is touched. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class SecretClipTest {
    private val app = ApplicationProvider.getApplicationContext<Context>()
    private val clipboard = app.getSystemService(ClipboardManager::class.java)
    private val text get() = clipboard.primaryClip?.getItemAt(0)?.text?.toString()
    private fun pass(seconds: Long) = shadowOf(Looper.getMainLooper()).idleFor(Duration.ofSeconds(seconds))

    @Test fun isMarkedAsSecretAndGoneAfterAMinute() {
        SecretClip.copy(app, "Private key", "nsec1secret")
        assertEquals("nsec1secret", text)
        assertTrue(clipboard.primaryClipDescription!!.extras.getBoolean("android.content.extra.IS_SENSITIVE"))
        pass(59)
        assertEquals("nsec1secret", text)
        pass(2)
        assertNull(text)
    }

    @Test fun leavesWhatWasCopiedLater() {
        SecretClip.copy(app, "Private key", "nsec1secret")
        clipboard.setPrimaryClip(ClipData.newPlainText("", "Shopping list"))
        pass(61)
        assertEquals("Shopping list", text)
    }

    @Test fun secondCopyGetsItsOwnMinute() {
        SecretClip.copy(app, "Private key", "nsec1first")
        pass(40)
        SecretClip.copy(app, "Private key", "nsec1second")
        pass(40)
        assertEquals("nsec1second", text)
        pass(21)
        assertNull(text)
    }

    @Test fun importedKeyIsTakenOffTheClipboard() {
        clipboard.setPrimaryClip(ClipData.newPlainText("", " nsec1mine\n"))
        SecretClip.clear(app, "nsec1other")
        assertNotNull(text)
        SecretClip.clear(app, "nsec1mine")
        assertNull(text)
    }
}
