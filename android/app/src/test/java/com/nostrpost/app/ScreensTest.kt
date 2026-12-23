package com.nostrpost.app

import android.graphics.Bitmap
import android.graphics.Canvas
import android.view.View
import androidx.compose.runtime.*
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.createComposeRule
import com.nostrpost.app.settings.*
import com.nostrpost.app.ui.NostrShotTheme
import java.io.File
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/**
 * The pages about private keys. They refuse screenshots on a phone, so this is where they can be
 * looked at: set `NOSTR_SCREENSHOTS` to a folder. Everything must also be within reach on a small
 * phone with large type.
 */
@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [34], qualifiers = PHONE)
class ScreensTest {
    @get:Rule val ui = createComposeRule()
    private lateinit var view: View
    private val nsec = "nsec1" + "q".repeat(58)

    private fun show(content: @Composable () -> Unit) = ui.setContent {
        view = LocalView.current
        NostrShotTheme { content() }
    }

    private fun picture(name: String) {
        ui.waitForIdle()
        val folder = System.getenv("NOSTR_SCREENSHOTS") ?: return
        val bitmap = ui.runOnIdle {
            view.rootView.let { root ->
                Bitmap.createBitmap(root.width, root.height, Bitmap.Config.ARGB_8888).also { root.draw(Canvas(it)) }
            }
        }
        File(folder, "page-$name.png").outputStream().use { bitmap.compress(Bitmap.CompressFormat.PNG, 100, it) }
    }

    private fun reach(vararg labels: String) {
        for (label in labels) ui.onNodeWithText(label, substring = true).performScrollTo().assertIsDisplayed()
    }

    @Composable private fun Welcome(signers: List<String>) =
        SetupScreen(signers.isNotEmpty(), signers, {}, {}, {}, {})

    @Test fun welcome() {
        show { Welcome(emptyList()) }
        ui.mainClock.advanceTimeBy(1500)
        reach("Create a new identity", "Import a private key", "Get Amber")
        picture("welcome")
    }

    @Test fun welcomeWithSigner() {
        show { Welcome(listOf("Amber")) }
        reach("Create a new identity", "Import a private key", "Amber")
        picture("welcome-signer")
    }

    @Test fun createHidesTheKeyUntilAsked() {
        show { CreateIdentityScreen({ _, _ -> }, {}, {}, {}) }
        ui.onNodeWithText("nsec1", substring = true).assertDoesNotExist()
        ui.onNodeWithText("Start posting").assertIsNotEnabled()
        picture("create")
        ui.onNodeWithText("Show").performScrollTo().performClick()
        ui.onNodeWithText("nsec1", substring = true).assertExists()
        ui.onNode(isToggleable()).performScrollTo().performClick()
        ui.onNodeWithText("Start posting").performScrollTo().assertIsEnabled()
        picture("create-shown")
    }

    @Test fun backup() {
        show { BackupScreen(nsec) {} }
        ui.onNodeWithText(nsec).assertDoesNotExist()
        reach("Copy", "Show", "Done")
        picture("backup")
    }

    @Test fun importing() {
        show { ImportScreen({}, {}, "There’s a typo in this key. Check it and try again.") }
        reach("Back", "typo")
        picture("import")
    }

    @Test fun confirming() {
        show { ConfirmIdentityScreen("ab".repeat(32), false, {}, {}) }
        reach("npub1", "Back")
        picture("confirm")
    }

    @Config(qualifiers = SMALL)
    @Test fun everythingIsInReachOnSmallPhones() {
        RuntimeEnvironment.setFontScale(1.3f)
        var page by mutableIntStateOf(0)
        show {
            when (page) {
                0 -> Welcome(emptyList())
                1 -> CreateIdentityScreen({ _, _ -> }, {}, {}, {})
                2 -> BackupScreen(nsec) {}
                3 -> ImportScreen({}, {}, "There’s a typo in this key. Check it and try again.")
                else -> ConfirmIdentityScreen("ab".repeat(32), false, {}, {})
            }
        }
        listOf(listOf("Create a new identity", "Import a private key", "Get Amber"), listOf("Copy", "Start posting", "Back"),
            listOf("Copy", "Done"), listOf("typo", "Back"), listOf("npub1", "Back")).forEachIndexed { i, labels ->
            ui.runOnIdle { page = i }
            picture("small-$i")
            reach(*labels.toTypedArray())
        }
    }
}

private const val PHONE = "w411dp-h891dp-xxhdpi"
private const val SMALL = "w320dp-h533dp-xhdpi"
