package com.nostrpost.app

import android.view.WindowManager
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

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
}
