package com.nostrpost.app

import android.os.Bundle
import android.os.Looper
import android.os.SystemClock
import android.view.InputDevice
import android.view.MotionEvent
import android.view.WindowManager
import androidx.compose.runtime.MutableState
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import androidx.lifecycle.Lifecycle
import androidx.test.platform.app.InstrumentationRegistry
import com.nostrpost.app.nostr.RelayPublisher
import com.nostrpost.app.storage.Preferences
import java.time.Duration
import kotlinx.coroutines.runBlocking
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.shadows.ShadowToast

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class MainActivityTest {
    @get:Rule val ui = createAndroidComposeRule<MainActivity>()

    @Test fun importIsProtectedAndBackReturnsToSetup() {
        val importAction = "Import a private key"
        ui.waitUntil(5000) { ui.onAllNodesWithText(importAction).fetchSemanticsNodes().isNotEmpty() }
        ui.onNodeWithText(importAction).performScrollTo().performClick()
        ui.onNodeWithText("Private key").assertIsDisplayed()
        ui.runOnIdle {
            check(ui.activity.window.attributes.flags and WindowManager.LayoutParams.FLAG_SECURE != 0)
            ui.activity.onBackPressedDispatcher.onBackPressed()
        }
        ui.onNodeWithText(importAction).assertExists()
        ui.runOnIdle {
            check(ui.activity.window.attributes.flags and WindowManager.LayoutParams.FLAG_SECURE == 0)
        }
    }

    /** Taps in the middle of [node] the way Android reports it when another app's window lies on top. */
    private fun coveredTap(node: SemanticsNodeInteraction) {
        val at = node.fetchSemanticsNode().boundsInWindow.center
        val now = SystemClock.uptimeMillis()
        ui.runOnUiThread {
            for (action in listOf(MotionEvent.ACTION_DOWN, MotionEvent.ACTION_UP)) {
                val finger = arrayOf(MotionEvent.PointerProperties().apply { id = 0; toolType = MotionEvent.TOOL_TYPE_FINGER })
                val place = arrayOf(MotionEvent.PointerCoords().apply { x = at.x; y = at.y; pressure = 1f; size = 1f })
                val event = MotionEvent.obtain(now, now + 20, action, 1, finger, place, 0, 0, 1f, 1f, 0, 0,
                    InputDevice.SOURCE_TOUCHSCREEN, MotionEvent.FLAG_WINDOW_IS_OBSCURED)
                ui.activity.dispatchTouchEvent(event)
                event.recycle()
            }
        }
        ui.waitForIdle()
    }

    @Test fun keyPagesDoNotReactThroughAnotherAppsWindow() {
        ui.waitUntil(5000) { ui.onAllNodesWithText("Import a private key").fetchSemanticsNodes().isNotEmpty() }
        ui.onNodeWithText("Import a private key").performScrollTo().performClick()
        coveredTap(ui.onNodeWithText("Back"))
        ui.onNodeWithText("Private key").assertIsDisplayed()
        assertEquals(ui.activity.getString(R.string.covered), ShadowToast.getTextOfLatestToast())
        ui.onNodeWithText("Back").performClick()
        ui.onNodeWithText("Private key").assertDoesNotExist()
    }

    @Test fun coveredTapNeverPublishes() {
        val prefs = Preferences(ui.activity)
        try {
            runBlocking { prefs.setIdentity("ab".repeat(32), signerPackage = "signer.gone") }
            ui.waitUntil(5000) { ui.onAllNodes(hasSetTextAction()).fetchSemanticsNodes().isNotEmpty() }
            ui.onNode(hasSetTextAction()).performTextInput("Hello")
            coveredTap(ui.onNodeWithText("Publish"))
            assertEquals(ui.activity.getString(R.string.covered), ShadowToast.getTextOfLatestToast())
            ui.onNodeWithText(RelayPublisher.OFFLINE).assertDoesNotExist()

            // An ordinary tap a moment later goes through, here as far as the missing network.
            shadowOf(Looper.getMainLooper()).idleFor(Duration.ofSeconds(1))
            ui.onNodeWithText("Publish").performClick()
            ui.waitUntil(5000) { ui.onAllNodesWithText(RelayPublisher.OFFLINE).fetchSemanticsNodes().isNotEmpty() }
        } finally {
            runBlocking { prefs.clearIdentityOnly(); prefs.setDraft("") }
        }
    }

    /** The key is shown to its owner for a moment and must not outlive it anywhere. */
    @Test fun backupPageIsGoneOnceTheAppIsLeft() {
        val nsec = "nsec1" + "q".repeat(58)
        val prefs = Preferences(ui.activity)
        try {
            runBlocking { prefs.setIdentity("ab".repeat(32)) }
            ui.waitUntil(5000) { ui.onAllNodes(hasSetTextAction()).fetchSemanticsNodes().isNotEmpty() }
            fun open() = ui.runOnIdle {
                val field = MainActivity::class.java.getDeclaredField("backupKey\$delegate").apply { isAccessible = true }
                @Suppress("UNCHECKED_CAST")
                (field.get(ui.activity) as MutableState<String?>).value = nsec
            }
            open()
            ui.onNodeWithText("Your private key").assertIsDisplayed()
            ui.onNodeWithText(nsec).assertDoesNotExist()
            ui.onNodeWithText("Show").performClick()
            ui.onNodeWithText(nsec).assertIsDisplayed()
            ui.runOnIdle {
                check(ui.activity.window.attributes.flags and WindowManager.LayoutParams.FLAG_SECURE != 0)
                val saved = Bundle()
                InstrumentationRegistry.getInstrumentation().callActivityOnSaveInstanceState(ui.activity, saved)
                assertFalse(saved.isEmpty)
                assertFalse(saved.toString().contains("nsec1"))
            }
            ui.activityRule.scenario.moveToState(Lifecycle.State.CREATED)
            ui.activityRule.scenario.moveToState(Lifecycle.State.RESUMED)
            ui.onNodeWithText("Your private key").assertDoesNotExist()

            open()
            ui.runOnIdle { ui.activity.onBackPressedDispatcher.onBackPressed() }
            ui.onNodeWithText("Your private key").assertDoesNotExist()
            assertFalse(ui.activity.isFinishing)
        } finally {
            runBlocking { prefs.clearIdentityOnly() }
        }
    }
}
