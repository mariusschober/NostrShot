package com.nostrpost.app

import androidx.compose.material3.Surface
import androidx.compose.ui.platform.LocalView
import org.robolectric.annotation.GraphicsMode
import androidx.compose.runtime.*
import androidx.compose.ui.test.*
import androidx.compose.ui.test.junit4.v2.createComposeRule
import com.nostrpost.app.media.hasTextEdges
import com.nostrpost.app.media.BlossomServer
import com.nostrpost.app.composer.ComposerScreen
import com.nostrpost.app.composer.ComposerState
import com.nostrpost.app.composer.ComposerErrorAction
import com.nostrpost.app.settings.SetupScreen
import com.nostrpost.app.ui.NostrShotTheme
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@GraphicsMode(GraphicsMode.Mode.NATIVE)
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], qualifiers = "w360dp-h720dp")
class ComposerUiTest {
    @get:Rule val ui = createComposeRule()

    private lateinit var view: android.view.View
    private fun capture(file: String) {
        ui.waitForIdle()
        val folder = System.getenv("NOSTR_SCREENSHOTS") ?: return
        val bitmap = ui.runOnIdle {
            val root = view.rootView
            android.graphics.Bitmap.createBitmap(root.width, root.height, android.graphics.Bitmap.Config.ARGB_8888)
                .also { root.draw(android.graphics.Canvas(it)) }
        }
        java.io.File(folder, "np-$file.png").outputStream().use {
            bitmap.compress(android.graphics.Bitmap.CompressFormat.PNG, 100, it)
        }
    }

    @Test fun chooseReviewAndRemoveCaptionlessMedia() {
        var chosen: com.nostrpost.app.media.MediaQuality? = null
        var backups = 0
        var mode: String? = "unset"
        val bitmap = android.graphics.Bitmap.createBitmap(256, 256, android.graphics.Bitmap.Config.ARGB_8888)
        bitmap.eraseColor(android.graphics.Color.rgb(44, 112, 145))
        val media = com.nostrpost.app.media.Attachment(java.io.File("local.jpg"),
            "image/jpeg", "a".repeat(64), 765432, bitmap, "256x256")
        var state by mutableStateOf(ComposerState(relays = listOf("wss://example.test")))
        ui.setContent {
            view = LocalView.current
            NostrShotTheme {
                Surface {
                    ComposerScreen(state, {}, {}, {}, onMedia = { mode = it }, onQuality = { chosen = it }, onBackup = { backups++ },
                        onRemoveMedia = { state = state.copy(media = null, failedUploadServer = null, errorMessage = null) })
                }
            }
        }
        ui.onNodeWithContentDescription("Take photo").performClick()
        ui.runOnIdle { check(mode == com.nostrpost.app.widget.PHOTO) }
        ui.onNodeWithContentDescription("Record video").performClick()
        ui.runOnIdle { check(mode == com.nostrpost.app.widget.VIDEO) }
        ui.onNodeWithContentDescription("Choose photo or video").performClick()
        ui.runOnIdle { check(mode == null); state = state.copy(preparing = true) }
        ui.onNodeWithText("Publish").assertIsNotEnabled()
        ui.runOnIdle { state = state.copy(media = media, preparing = false) }
        ui.onNodeWithText("Publish").assertIsEnabled()
        ui.onNodeWithContentDescription("Preview attachment").assertIsDisplayed()
        capture("preview")
        ui.onNodeWithText("Adaptive ·", substring = true).performClick()
        ui.onNodeWithText("Efficient").performClick()
        ui.runOnIdle { check(chosen == com.nostrpost.app.media.MediaQuality.EFFICIENT) }
        val backupText = "Use blossom.nostr.build for this post"
        ui.onNodeWithText(backupText).assertDoesNotExist()
        ui.runOnIdle {
            val server = requireNotNull(BlossomServer.parse("media.example"))
            state = state.copy(blossom = server, failedUploadServer = server, errorMessage = "Review your draft")
        }
        ui.onNodeWithText(backupText).assertDoesNotExist()
        ui.runOnIdle {
            state = state.copy(errorAction = ComposerErrorAction.RETRY, errorMessage = "Upload failed")
        }
        ui.onNodeWithText(backupText).performClick()
        ui.runOnIdle { check(backups == 1) }
        ui.onNodeWithContentDescription("Remove").performClick()
        ui.onNodeWithText("Publish").assertIsNotEnabled()
    }

    @Test fun documentDetectorDistinguishesStrokesFromBlankPaper() {
        val page = android.graphics.Bitmap.createBitmap(320, 320, android.graphics.Bitmap.Config.ARGB_8888)
        page.eraseColor(android.graphics.Color.WHITE)
        check(!page.hasTextEdges())
        val canvas = android.graphics.Canvas(page)
        val ink = android.graphics.Paint().apply { color = android.graphics.Color.BLACK }
        for (x in 20..300 step 10) canvas.drawRect(x.toFloat(), 24f, x + 3f, 290f, ink)
        check(page.hasTextEdges())
    }

    @Test fun editAndPreventDoublePublish() {
        var count = 0
        ui.setContent {
            view = LocalView.current
            var state by remember { mutableStateOf(ComposerState(pubkey = "aa".repeat(32), relays = listOf("wss://test.example"))) }
            NostrShotTheme {
                Surface {
                    ComposerScreen(state, { state = state.copy(content = it) },
                        { count++; state = state.copy(isPublishing = true) }, {})
                }
            }
        }
        ui.onNodeWithText("Publish").assertIsNotEnabled()
        ui.onNode(hasSetTextAction()).assertIsFocused().performTextInput("A quiet morning")
        capture("compose")
        ui.onNodeWithText("Publish").assertIsEnabled().performClick()
        ui.onNodeWithText("Publishing…").assertIsNotEnabled()
        ui.onNodeWithContentDescription("Settings").assertIsNotEnabled()
        ui.runOnIdle { check(count == 1) }
    }

    @Config(sdk = [34], qualifiers = "w480dp-h200dp")
    @Test fun shortViewportOffersRetryWithDraftIntact() {
        var retries = 0
        ui.setContent {
            view = LocalView.current
            NostrShotTheme {
                Surface {
                    ComposerScreen(ComposerState(content = "Still here", errorMessage = "Offline",
                        errorAction = com.nostrpost.app.composer.ComposerErrorAction.RETRY),
                        {}, {}, {}, onRetry = { retries++ })
                }
            }
        }
        ui.onNodeWithText("Still here").assertIsDisplayed()
        ui.onNodeWithText("Retry").assertIsDisplayed().performClick()
        ui.runOnIdle { check(retries == 1) }
    }

    @Test fun blossomCardShowsCustomHostAndBackupOnlyWhenConfigured() {
        var current by mutableStateOf(BlossomServer.DEFAULT)
        ui.setContent {
            NostrShotTheme {
                Surface {
                    com.nostrpost.app.settings.BlossomSettings(current) { current = it }
                }
            }
        }
        ui.onNodeWithText("blossom.nostr.build").assertIsDisplayed()
        ui.runOnIdle { current = requireNotNull(BlossomServer.parse("https://media.example/upload")) }
        ui.onNodeWithText("media.example").assertIsDisplayed()
        ui.onNodeWithText("Backup · blossom.nostr.build", substring = true).assertIsDisplayed()
        ui.runOnIdle { current = BlossomServer.DEFAULT }
        ui.onNodeWithText("blossom.nostr.build").assertIsDisplayed()
    }

    @Test fun settingsKeepLastRelayAndConfirmReset() {
        var reset = false
        ui.setContent {
            view = LocalView.current
            NostrShotTheme {
                Surface {
                    com.nostrpost.app.settings.SettingsScreen("aa".repeat(32), "local", null,
                        "Hardware-backed", listOf("wss://relay.example.com?token=hidden"),
                        {}, {}, {}, {}, {}, { reset = true }, {})
                }
            }
        }
        capture("settings")
        ui.onNodeWithContentDescription("Remove relay.example.com").performScrollTo().assertIsNotEnabled()
        ui.onNodeWithText("hidden", substring = true).assertDoesNotExist()
        ui.onNodeWithText("Reset defaults").performScrollTo().performClick()
        ui.onNodeWithText("Cancel").performClick()
        ui.runOnIdle { check(!reset) }
    }

    @Test fun setupWithoutSignerHasLocalOptions() {
        ui.setContent {
            view = LocalView.current
            NostrShotTheme(darkTheme = true) {
                Surface { SetupScreen(false, emptyList(), {}, {}, {}, {}) }
            }
        }
        capture("setup")
        ui.onNodeWithText("Get Amber ↗").assertIsDisplayed()
        ui.onNodeWithText("Import a private key").performScrollTo().assertIsDisplayed()
        ui.onNodeWithText("Create a new identity").performScrollTo().assertIsDisplayed()
    }
}
