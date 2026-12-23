package com.nostrpost.app.composer

import android.content.Context
import android.graphics.Bitmap
import androidx.core.content.FileProvider
import androidx.lifecycle.viewModelScope
import androidx.test.core.app.ApplicationProvider
import com.nostrpost.app.FakeRelays
import com.nostrpost.app.MemoryKeys
import com.nostrpost.app.media.Attachment
import com.nostrpost.app.media.UploadedBlob
import com.nostrpost.app.nostr.*
import com.nostrpost.app.security.AndroidKeystoreSecretStore
import com.nostrpost.app.signing.SignerRepository
import com.nostrpost.app.storage.Preferences
import com.nostrpost.app.until
import java.io.File
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.cancel
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/** What stands between a tap on Publish and the world. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class ComposerFlowTest {
    private val app = ApplicationProvider.getApplicationContext<Context>()
    private val prefs = Preferences(app)
    private val keys = MemoryKeys()
    private val signer = SignerRepository(app, prefs, AndroidKeystoreSecretStore(keys, File(app.filesDir, "flow-test.enc")))
    private val relays = FakeRelays()
    private var isOnline = true
    private var upload: suspend (Attachment, (Int) -> Unit) -> UploadedBlob = { _, _ -> error("No upload expected") }
    private val secret = ByteArray(32) { 4 }
    private val nsec = Bech32.encode("nsec", secret)
    private lateinit var model: ComposerViewModel
    private val state get() = model.state.value

    private fun open(asks: Boolean = false, relay: String = "wss://one.example") {
        runBlocking {
            prefs.setRelays(listOf(relay))
            signer.storeLocalIdentity(secret, NostrCrypto.pubkeyFromPrivBytes(secret))
            prefs.setAsks(asks)
        }
        model = ComposerViewModel(prefs, signer, RelayPublisher(relays) { isOnline }, { _, item, _, progress -> upload(item, progress) })
        until("the draft") { state.loaded }
    }

    @After fun tearDown() {
        model.viewModelScope.cancel()
        runBlocking {
            prefs.clearIdentityOnly()
            prefs.setRelays(RelayConfig.DEFAULT_RELAYS)
            prefs.setDraft("")
        }
    }

    private fun publish(text: String) {
        model.onContentChange(text)
        model.onPublishClicked()
    }

    private fun assertAsked() {
        assertEquals(ComposerEffect.AskOwner, model.effect.value)
        assertFalse(state.isPublishing)
        assertTrue(relays.posts.isEmpty())
        model.clearEffect()
    }

    @Test fun ownerIsAskedOncePerNote() {
        open(asks = true)
        publish("Hello")
        assertAsked()
        model.onOwnerAnswer(false)
        assertFalse(state.isPublishing)
        assertEquals("Hello", state.content)

        model.onPublishClicked()
        assertAsked()
        model.onOwnerAnswer(true)
        until("the note") { relays.posts.isNotEmpty() }
        val first = relays.next()
        first.drop()
        until("the error") { state.errorMessage != null }

        // The same note again needs no second answer, and it is the very same event.
        model.onRetry()
        assertNull(model.effect.value)
        until("the retry") { relays.posts.isNotEmpty() }
        assertEquals(first.text, relays.posts.peek()!!.text)
        relays.next().drop()
        until("the error") { state.errorMessage != null }

        publish("Hello!")
        assertAsked()
    }

    @Test fun answerWithoutAQuestionPublishesNothing() {
        open(asks = true)
        model.onContentChange("Hello")
        model.onOwnerAnswer(true)
        assertFalse(state.isPublishing)
        assertTrue(relays.posts.isEmpty())
    }

    @Test fun offlineIsSaidBeforeAnybodyIsAsked() {
        open(asks = true)
        isOnline = false
        publish("Hello")
        assertNull(model.effect.value)
        assertEquals(RelayPublisher.OFFLINE, state.errorMessage)
        assertEquals(ComposerErrorAction.RETRY, state.errorAction)
        assertEquals("no key was touched", 1, keys.looks) // the one look is the check after saving it
        until("the draft") { state.saved }
        assertEquals("Hello", runBlocking { prefs.getDraftOnce() })
    }

    @Test fun privateKeyIsTakenOutAndTheRestStays() {
        open()
        publish("Dear diary $nsec good night")
        assertFalse(state.isPublishing)
        assertEquals(ComposerErrorAction.REMOVE_KEY, state.errorAction)
        assertTrue(relays.posts.isEmpty())
        assertFalse(runBlocking { prefs.getDraftOnce() }.contains("nsec1"))
        model.removeKey()
        assertEquals("Dear diary  good night", state.content)
        assertNull(state.errorMessage)
        model.onSharedText("Look at $nsec")
        assertEquals("Dear diary  good night", state.content)
        assertNotNull(state.errorMessage)
    }

    private fun attachPhoto() {
        val file = File(app.cacheDir, "captures/flow.jpg").apply { parentFile!!.mkdirs() }
        file.outputStream().use { Bitmap.createBitmap(64, 48, Bitmap.Config.ARGB_8888).compress(Bitmap.CompressFormat.JPEG, 90, it) }
        val authority = "${app.packageName}.shots"
        FileProvider().attachInfo(app, app.packageManager.resolveContentProvider(authority, android.content.pm.PackageManager.GET_META_DATA)!!)
        model.attach(app, FileProvider.getUriForFile(app, authority, file), file)
        until("the photo") { !state.preparing }
        assertNotNull(state.errorMessage, state.media)
    }

    @GraphicsMode(GraphicsMode.Mode.NATIVE)
    @Test fun stoppedUploadGoesBackToTheDraft() {
        open()
        attachPhoto()
        var isStopped = false
        lateinit var report: (Int) -> Unit
        upload = { _, progress ->
            report = progress
            progress(40)
            try { awaitCancellation() } finally { isStopped = true }
        }
        publish("Sunset")
        until("the upload") { state.uploadPercent == 40 }
        model.cancelUpload()
        until("the end of the upload") { isStopped }
        assertFalse(state.isPublishing)
        assertNull("nothing was left behind, so there is nothing to say", state.errorMessage)
        assertEquals("Sunset", state.content)
        assertNotNull(state.media)
        report(60) // a late word from the old connection
        until("quiet") { true }
        assertNull(state.uploadPercent)
        assertTrue(relays.posts.isEmpty())
        model.cancelUpload() // a second tap on Cancel

        // Once every byte is out the file may be public, and that has to be said.
        upload = { _, progress -> progress(100); awaitCancellation() }
        model.onPublishClicked()
        until("the last byte") { state.uploadPercent == 100 }
        model.cancelUpload()
        assertTrue(state.errorMessage!!.contains("may already be public on blossom.nostr.build"))
        assertTrue(relays.posts.isEmpty())
    }
}
