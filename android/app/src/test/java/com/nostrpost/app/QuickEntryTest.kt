package com.nostrpost.app

import android.content.Context
import android.content.Intent
import android.os.Looper
import android.widget.EditText
import android.widget.TextView
import androidx.test.core.app.ApplicationProvider
import com.nostrpost.app.storage.Preferences
import kotlinx.coroutines.runBlocking
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class QuickEntryTest {
    private val app = ApplicationProvider.getApplicationContext<Context>()
    private val intent = Intent(app, MainActivity::class.java)
        .setAction(Intent.ACTION_VIEW).putExtra("quick_compose", true)

    @org.junit.After fun tearDown() {
        val prefs = Preferences(app)
        runBlocking {
            prefs.clearIdentityOnly()
            prefs.setDraft("")
        }
    }

    private fun until(condition: () -> Boolean) {
        val deadline = System.nanoTime() + 5_000_000_000L
        while (!condition()) {
            shadowOf(Looper.getMainLooper()).idle()
            check(System.nanoTime() < deadline) { "Timed out waiting for quick entry" }
            Thread.sleep(5)
        }
    }

    @Test fun photoAndVideoShortcutsRequestPrivateCameraOutput() {
        val prefs = Preferences(app)
        runBlocking { prefs.setIdentity("ab".repeat(32)); prefs.setDraft("Keep my caption") }
        for ((mode, action) in listOf(
            com.nostrpost.app.widget.PHOTO to android.provider.MediaStore.ACTION_IMAGE_CAPTURE,
            com.nostrpost.app.widget.VIDEO to android.provider.MediaStore.ACTION_VIDEO_CAPTURE
        )) {
            val launch = Intent(app, MainActivity::class.java).setAction(mode)
            val controller = Robolectric.buildActivity(MainActivity::class.java, launch).setup()
            val camera = shadowOf(controller.get()).nextStartedActivityForResult
            assertEquals(action, camera.intent.action)
            val output = camera.intent.getParcelableExtra(android.provider.MediaStore.EXTRA_OUTPUT, android.net.Uri::class.java)
            assertEquals("${app.packageName}.shots", output?.authority)
            assertEquals("content", output?.scheme)
            assertEquals("Keep my caption", runBlocking { prefs.getDraftOnce() })
            controller.pause().stop().destroy()
        }
    }

    @Test fun widgetLoadsDraftAndFlushesEditsOnPause() {
        val prefs = Preferences(app)
        runBlocking {
            prefs.setIdentity("ab".repeat(32))
            prefs.setDraft("Existing")
        }
        val controller = Robolectric.buildActivity(MainActivity::class.java, intent).setup()
        val activity = controller.get()
        val text = activity.findViewById<EditText>(R.id.quick_text)
        val action = activity.findViewById<TextView>(R.id.quick_publish)
        until { text.isEnabled && text.text.toString() == "Existing" }
        assertTrue(action.isEnabled)
        assertFalse(text.isSaveEnabled)
        text.setText("   ")
        until { !action.isEnabled }
        text.setText("Edited")
        controller.pause()
        until { runBlocking { prefs.getDraftOnce() } == "Edited" }
        controller.stop().destroy()
    }

    /** The card is a piece of night on a dimmed screen, whatever the phone's theme is. */
    @Test @Config(qualifiers = "notnight") fun quickEditorIsReadableInTheLightTheme() {
        val prefs = Preferences(app)
        runBlocking { prefs.setIdentity("ab".repeat(32)) }
        val controller = Robolectric.buildActivity(MainActivity::class.java, intent).setup()
        val activity = controller.get()
        val bars = androidx.core.view.WindowCompat.getInsetsController(activity.window, activity.window.decorView)
        val text = activity.findViewById<EditText>(R.id.quick_text)
        val accent = text.context.obtainStyledAttributes(intArrayOf(android.R.attr.colorAccent))
        assertEquals(0xFFBBA2FF.toInt(), accent.getColor(0, 0))
        accent.recycle()
        assertFalse(bars.isAppearanceLightStatusBars)
        until { text.isEnabled }
        activity.findViewById<android.view.View>(R.id.quick_expand).performClick()
        until { activity.findViewById<EditText>(R.id.quick_text) == null }
        assertTrue("The light page needs a dark clock", bars.isAppearanceLightStatusBars)
        controller.pause().stop().destroy()
    }

    @Test fun missingIdentityReturnsToSetupWithoutDroppingDraft() {
        val prefs = Preferences(app)
        runBlocking { prefs.setDraft("Waiting for setup") }
        val controller = Robolectric.buildActivity(MainActivity::class.java, intent).setup()
        until { controller.get().findViewById<EditText>(R.id.quick_text) == null }
        assertEquals("Waiting for setup", runBlocking { prefs.getDraftOnce() })
        controller.pause().stop().destroy()
    }
}
