package com.nostrpost.app.composer

import android.content.Context
import android.graphics.Bitmap
import android.media.ExifInterface
import androidx.core.content.FileProvider
import com.nostrpost.app.media.Blossom
import com.nostrpost.app.media.MediaQuality
import org.robolectric.annotation.GraphicsMode
import android.os.Looper
import androidx.test.core.app.ApplicationProvider
import com.nostrpost.app.nostr.*
import com.nostrpost.app.security.AndroidKeystoreSecretStore
import com.nostrpost.app.security.WrappingKeyProvider
import com.nostrpost.app.signing.SignerRepository
import com.nostrpost.app.storage.Preferences
import kotlinx.coroutines.runBlocking
import org.junit.Assert.*
import okhttp3.OkHttpClient
import okhttp3.Protocol
import okhttp3.Response
import okhttp3.ResponseBody.Companion.toResponseBody
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import java.io.File
import java.util.concurrent.LinkedBlockingQueue
import javax.crypto.KeyGenerator

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class PublishFlowTest {
    private fun until(condition: () -> Boolean) {
        val deadline = System.nanoTime() + 5_000_000_000L
        while (!condition()) {
            shadowOf(Looper.getMainLooper()).idle()
            check(System.nanoTime() < deadline) { "Timed out waiting for composer" }
            Thread.sleep(5)
        }
    }

    @Test fun lostAckRetriesExactEventAndRetainsIncomingShare() = exercise(false)

    @GraphicsMode(GraphicsMode.Mode.NATIVE)
    @Test fun photoStripsGpsAndRetriesWithoutReupload() = exercise(true)

    private fun exercise(media: Boolean) {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val prefs = Preferences(context)
        val provider = object : WrappingKeyProvider {
            val key = KeyGenerator.getInstance("AES").generateKey()
            override fun getOrCreateKey() = key to "Software"
            override fun getExistingKey() = key
            override fun peekKey() = key
            override fun deleteKey() {}
        }
        val store = AndroidKeystoreSecretStore(provider, File(context.filesDir, "test.enc"))
        val signer = SignerRepository(context, prefs, store)
        val attempts = LinkedBlockingQueue<Pair<String, RelaySocketListener>>()
        val transport = object : RelayTransport {
            override fun open(url: String, listener: RelaySocketListener): RelaySocket {
                val socket = object : RelaySocket {
                    override fun send(text: String): Boolean = attempts.offer(text to listener)
                    override fun close(code: Int, reason: String) {}
                    override fun cancel() {}
                }
                listener.onOpen(socket)
                return socket
            }
        }
        runBlocking {
            prefs.setDraft("Existing")
            prefs.setRelays(listOf("wss://private.example/path?token=hidden"))
            val secret = ByteArray(32) { 1 }
            signer.storeLocalIdentity(secret, NostrCrypto.pubkeyFromPrivBytes(secret))
        }
        var calls = 0
        val vm = ComposerViewModel(prefs, signer, RelayPublisher(transport)) { item, authorization, progress ->
            calls++
            assertEquals(Blossom.KIND, authorization.kind)
            assertTrue(authorization.tags.contains(listOf("x", item.hash)))
            assertTrue(authorization.tags.contains(listOf("server", Blossom.HOST)))
            assertTrue(EventVerifier.verify(authorization, UnsignedEvent(authorization.pubkey,
                authorization.createdAt, authorization.kind, authorization.tags, authorization.content)))
            val transport = OkHttpClient.Builder().addInterceptor { chain ->
                val request = chain.request()
                assertEquals("https://blossom.nostr.build/upload", request.url.toString())
                assertEquals("PUT", request.method)
                assertEquals(item.hash, request.header("X-SHA-256"))
                val token = requireNotNull(request.header("Authorization")).removePrefix("Nostr ")
                assertEquals(authorization.toJson(), String(android.util.Base64.decode(token, 0)))
                val buffer = okio.Buffer()
                request.body!!.writeTo(buffer)
                assertEquals(item.size, buffer.size)
                assertEquals(item.hash, buffer.sha256().hex())
                assertFalse(buffer.readByteArray().toString(Charsets.ISO_8859_1).contains("TEST_CAMERA_123"))
                val json = """{"sha256":"${item.hash}","size":${item.size},"url":"https://image.nostr.build/${item.hash}.jpg"}"""
                Response.Builder().request(request).protocol(Protocol.HTTP_1_1)
                    .code(200).message("OK").body(json.toResponseBody()).build()
            }.build()
            Blossom.send(item, authorization, progress, transport)
        }
        vm.onSharedText("shared")
        until { vm.state.value.loaded && vm.state.value.saved }
        assertEquals("Existing\n\nshared", vm.state.value.content)
        val key = Bech32.encode("nsec", ByteArray(32) { 2 })
        vm.onContentChange("oops $key")
        vm.onPublishClicked()
        assertTrue(attempts.isEmpty())
        assertFalse(vm.state.value.isPublishing)
        assertFalse(runBlocking { prefs.getDraftOnce() }.contains(key))
        vm.onContentChange("Existing\n\nshared")
        var copy: File? = null
        if (media) {
            val file = File(context.cacheDir, "captures/source.jpg")
            file.parentFile!!.mkdirs()
            file.outputStream().use {
                check(Bitmap.createBitmap(96, 64, Bitmap.Config.ARGB_8888).compress(Bitmap.CompressFormat.JPEG, 90, it))
            }
            ExifInterface(file).apply {
                setAttribute(ExifInterface.TAG_MAKE, "TEST_CAMERA_123")
                setAttribute(ExifInterface.TAG_GPS_LATITUDE_REF, "N")
                setAttribute(ExifInterface.TAG_GPS_LATITUDE, "28/1,20/1,0/1")
                setAttribute(ExifInterface.TAG_GPS_LONGITUDE_REF, "W")
                setAttribute(ExifInterface.TAG_GPS_LONGITUDE, "16/1,20/1,0/1")
                saveAttributes()
            }
            assertNotNull(ExifInterface(file).getAttribute(ExifInterface.TAG_GPS_LATITUDE))
            vm.onContentChange("")
            runBlocking { prefs.setQuality(MediaQuality.EFFICIENT) }
            vm.attach(context, FileProvider.getUriForFile(context, "${context.packageName}.shots", file), file)
            until { !vm.state.value.preparing }
            val item = requireNotNull(vm.state.value.media) { vm.state.value.errorMessage.orEmpty() }
            assertEquals(MediaQuality.EFFICIENT, item.quality)
            assertTrue(file.exists())
            vm.selectQuality(MediaQuality.ORIGINAL)
            vm.onPublishClicked()
            assertFalse(vm.state.value.isPublishing)
            until { !vm.state.value.preparing }
            assertEquals(MediaQuality.ORIGINAL, vm.state.value.media!!.quality)
            assertEquals(MediaQuality.EFFICIENT, vm.state.value.defaultQuality)
            assertFalse(item.file.exists())
            copy = vm.state.value.media!!.file
            assertNull(ExifInterface(copy).getAttribute(ExifInterface.TAG_GPS_LATITUDE))
            assertNull(ExifInterface(copy).getAttribute(ExifInterface.TAG_MAKE))
            assertFalse(copy.readBytes().toString(Charsets.ISO_8859_1).contains("TEST_CAMERA_123"))
            assertEquals(0, calls)
        }
        vm.onPublishClicked()
        vm.onPublishClicked()
        until { attempts.isNotEmpty() || vm.state.value.errorMessage != null }
        assertNull(vm.state.value.errorMessage)
        val (payload, first) = attempts.remove()
        val event = EventFactory.signedEventFromJson(org.json.JSONArray(payload).getJSONObject(1).toString())
        assertTrue(EventVerifier.verify(event))
        first.onFailure(java.io.IOException(), null)
        until { !vm.state.value.isPublishing }
        if (media) {
            assertEquals(1, calls)
            assertEquals("imeta", event.tags.single().first())
            assertEquals("https://image.nostr.build/${vm.state.value.media!!.hash}.jpg", event.content)
            assertTrue(copy!!.isFile)
            assertFalse(File(context.cacheDir, "captures/source.jpg").exists())
            vm.selectQuality(MediaQuality.ADAPTIVE)
            assertEquals(MediaQuality.ORIGINAL, vm.state.value.media!!.quality)
        }
        assertEquals(if (media) "" else event.content, runBlocking { prefs.getDraftOnce() })
        vm.onRetry()
        until { attempts.isNotEmpty() }
        val (secondPayload, retry) = attempts.remove()
        assertEquals(payload, secondPayload)
        vm.onSharedText("Next note")
        retry.onMessage("""["OK","${event.id}",true,""]""")
        until { !vm.state.value.isPublishing && vm.state.value.saved }
        assertFalse(vm.state.value.showSuccess)
        assertEquals("Next note", vm.state.value.content)
        assertEquals("Next note", runBlocking { prefs.getDraftOnce() })
        assertEquals(if (media) 1 else 0, calls)
        assertNull(vm.state.value.media)
        if (media) assertFalse(copy!!.exists())
        val note = requireNotNull(vm.state.value.publishedNote)
        assertFalse(String(Bech32.decode(note.nevent).second).contains("hidden"))
        assertTrue(attempts.isEmpty())
    }
}
