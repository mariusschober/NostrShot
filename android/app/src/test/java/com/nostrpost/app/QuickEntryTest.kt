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

    private fun until(condition: () -> Boolean) {
        val deadline = System.nanoTime() + 5_000_000_000L
        while (!condition()) {
            shadowOf(Looper.getMainLooper()).idle()
            check(System.nanoTime() < deadline) { "Timed out waiting for quick entry" }
            Thread.sleep(5)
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

    @Test fun missingIdentityReturnsToSetupWithoutDroppingDraft() {
        val prefs = Preferences(app)
        runBlocking { prefs.setDraft("Waiting for setup") }
        val controller = Robolectric.buildActivity(MainActivity::class.java, intent).setup()
        until { controller.get().findViewById<EditText>(R.id.quick_text) == null }
        assertEquals("Waiting for setup", runBlocking { prefs.getDraftOnce() })
        controller.pause().stop().destroy()
    }
}
