package com.nostrpost.app.composer

import android.app.Activity
import android.graphics.Bitmap
import android.graphics.Canvas
import android.os.Looper
import android.os.SystemClock
import android.view.View
import android.view.ViewGroup
import android.widget.TextView
import com.nostrpost.app.R
import com.nostrpost.app.media.Attachment
import com.nostrpost.app.media.BlossomServer
import java.io.File
import java.time.Duration
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/** The scene of a post: what it says has to be true at every moment. */
@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [34], qualifiers = "w411dp-h891dp-xhdpi")
class ShotSceneTest {
    private var done = 0
    private var stopped = 0
    private var closed = 0
    private val activity = Robolectric.buildActivity(Activity::class.java).setup().get()
    private val scene = ShotScene(activity, isCard = false, onDone = { done++ }, onCancelUpload = { stopped++ }, onClosed = { closed++ })
        .also(activity::setContentView)

    init {
        shadowOf(Looper.getMainLooper()).idle() // lays it out
    }

    private val photo = Attachment(File("local.jpg"), "image/jpeg", "a".repeat(64), 92_000,
        Bitmap.createBitmap(8, 6, Bitmap.Config.ARGB_8888), "8x6")
    private val sending = ComposerState(isPublishing = true, lights = List(5) { RelayLight.WAITING })
    private val published = sending.copy(isPublishing = false, showSuccess = true, saved = true,
        publishedNote = PublishedNote("id", "note1", "nevent1", "https://njump.me/nevent1", "relay.example"))

    private fun lights(accepted: Int, others: RelayLight = RelayLight.WAITING) =
        List(5) { if (it < accepted) RelayLight.ACCEPTED else others }

    /** Plays the scene like a display would, and keeps the last frame if someone wants to see it. */
    private fun play(state: ComposerState, millis: Long, picture: String? = null) {
        scene.render(state, scene.width * .8f, scene.height * .55f)
        val bitmap = Bitmap.createBitmap(scene.width, scene.height, Bitmap.Config.ARGB_8888)
        val end = SystemClock.uptimeMillis() + millis
        while (SystemClock.uptimeMillis() < end) {
            shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(16))
            scene.draw(Canvas(bitmap))
        }
        val folder = System.getenv("NOSTR_SCREENSHOTS") ?: return
        if (picture != null) File(folder, "scene-$picture.png").outputStream().use {
            bitmap.eraseColor(0xFFF6F4FF.toInt())
            scene.draw(Canvas(bitmap))
            bitmap.compress(Bitmap.CompressFormat.PNG, 100, it)
        }
    }

    private fun View.all(): List<View> = listOf(this) +
        if (this is ViewGroup) (0 until childCount).flatMap { getChildAt(it).all() } else emptyList()

    /** What a person can read right now. */
    private val words get() = scene.all().filterIsInstance<TextView>().filter { it.isShown }.map { it.text.toString() }
    private fun button(label: Int) = scene.all().filterIsInstance<TextView>().single { it.text == activity.getString(label) }

    @Test fun uploadFillsItsRingBeforeAnyLightLeaves() {
        val uploading = sending.copy(media = photo, uploadServer = BlossomServer.DEFAULT, uploadPercent = 0)
        play(uploading, 500)
        assertEquals(listOf("Uploading 0%", "to blossom.nostr.build", "Cancel"), words)
        play(uploading.copy(uploadPercent = 64), 700, "upload")
        assertEquals("Uploading 64%", words.first())
        button(R.string.action_cancel).performClick()
        assertEquals(1, stopped)
        play(uploading.copy(uploaded = true, uploadPercent = null), 200, "release")
        assertEquals(listOf("On its way", "0 of 5 relays"), words)
        assertFalse(button(R.string.action_cancel).isShown)
    }

    @Test fun linkAppearsOnlyWhenThereIsANote() {
        play(sending, 700, "sending")
        assertEquals(listOf("On its way", "0 of 5 relays"), words)
        play(sending.copy(lights = lights(2)), 300, "accepted")
        play(published.copy(lights = lights(5)), 400, "published")
        assertEquals(listOf("Published", "5 of 5 relays", "Copy link", "Open"), words)
    }

    @Test fun closesByItselfOnceEveryRelayAnswered() {
        play(sending, 500)
        play(published.copy(lights = lights(5)), 1200)
        assertEquals(0, done)
        play(published.copy(lights = lights(5)), 400)
        assertEquals(1, done)
    }

    @Test fun waitsForLateLightsButNotForever() {
        play(sending, 500)
        play(published.copy(lights = lights(1)), 1600)
        assertEquals("a relay still has not answered", 0, done)
        play(published.copy(lights = lights(4)), 1000)
        assertEquals("one never answers", 1, done)
    }

    @Test fun staysWhileTheSentTextIsStillStored() {
        play(sending, 300)
        play(published.copy(lights = lights(5), saved = false), 4000)
        assertEquals(0, done)
        play(published.copy(lights = lights(5), saved = false, errorMessage = "Disk full"), 100, "unsaved")
        assertTrue(button(R.string.retry_save).isShown)
    }

    @Test fun refusedNoteComesBackToTheButton() {
        play(sending, 600)
        assertEquals(0, closed)
        play(sending.copy(isPublishing = false, errorMessage = "Refused"), 1500, "refused")
        assertEquals(1, closed)
        assertEquals(0, done)
    }
}
