package com.nostrpost.app.composer

import android.content.Context
import android.graphics.Bitmap
import android.media.ExifInterface
import androidx.core.content.FileProvider
import androidx.lifecycle.viewModelScope
import kotlinx.coroutines.cancel
import com.nostrpost.app.media.Blossom
import com.nostrpost.app.media.BlossomServer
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
    private var composer: ComposerViewModel? = null

    @org.junit.After fun tearDown() {
        composer?.viewModelScope?.cancel()
        // The process-wide DataStore delegate survives Robolectric application resets.
        val prefs = Preferences(ApplicationProvider.getApplicationContext())
        runBlocking {
            prefs.clearIdentityOnly()
            prefs.setBlossom(BlossomServer.DEFAULT)
            prefs.setQuality(MediaQuality.ADAPTIVE)
            prefs.setRelays(RelayConfig.DEFAULT_RELAYS)
            prefs.setDraft("")
        }
    }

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

    @GraphicsMode(GraphicsMode.Mode.NATIVE)
    @Test fun customServerFailureAndRetryStayOnChosenServer() = exercise(true, true)

    @GraphicsMode(GraphicsMode.Mode.NATIVE)
    @Test fun backupRequiresExplicitTapAndKeepsCustomDefault() = exercise(true, true, true)

    @GraphicsMode(GraphicsMode.Mode.NATIVE)
    @Test fun optimizedPhotoUsesPublicMetadataAndRetriesWithoutReupload() = exercise(true, optimized = true)

    @Test fun uploadErrorsDistinguishServerAndNetworkFailuresWithoutLeakingDetails() {
        val host = "files.example"
        for (code in listOf(401, 413, 429, 503)) {
            assertTrue(uploadErrorMessage(host, com.nostrpost.app.media.UploadRejected(code)).contains("HTTP $code"))
        }
        assertTrue(uploadErrorMessage(host, java.net.SocketTimeoutException()).contains("timed out"))
        assertFalse(uploadErrorMessage(host, java.io.IOException("secret")).contains("secret"))
        assertTrue(uploadErrorMessage(host, IllegalArgumentException()).contains("verify"))
    }

    private fun exercise(media: Boolean, custom: Boolean = false, backup: Boolean = false, optimized: Boolean = false) {
        val chosen = if (custom) requireNotNull(BlossomServer.parse("files.example:8443/nostr", "static.example"))
            else BlossomServer.DEFAULT
        val storedHash = "ab".repeat(32)
        val publicBase = when {
            optimized -> "https://${Bech32.toNpub(NostrCrypto.pubkeyFromPrivBytes(ByteArray(32) { 1 }))}.blossom.band"
            custom && !backup -> "https://static.example"
            else -> "https://image.nostr.build"
        }
        val expectedUploads = if (custom) 2 else if (media) 1 else 0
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
            prefs.setBlossom(chosen)
            prefs.setDraft("Existing")
            prefs.setRelays(listOf("wss://private.example/path?token=hidden"))
            val secret = ByteArray(32) { 1 }
            signer.storeLocalIdentity(secret, NostrCrypto.pubkeyFromPrivBytes(secret))
        }
        var calls = 0
        val vm = ComposerViewModel(prefs, signer, RelayPublisher(transport)) { server, item, authorization, progress ->
            val target = if (backup && calls == 1) BlossomServer.DEFAULT else chosen
            assertEquals(target, server)
            calls++
            assertEquals(Blossom.KIND, authorization.kind)
            assertTrue(authorization.tags.contains(listOf("x", item.hash)))
            assertTrue(authorization.tags.contains(listOf("server", target.base.host)))
            assertTrue(EventVerifier.verify(authorization, UnsignedEvent(authorization.pubkey,
                authorization.createdAt, authorization.kind, authorization.tags, authorization.content)))
            val transport = OkHttpClient.Builder().addInterceptor { chain ->
                val request = chain.request()
                assertEquals(if (target != BlossomServer.DEFAULT) "https://files.example:8443/nostr/upload"
                    else "https://blossom.nostr.build/upload", request.url.toString())
                assertEquals("PUT", request.method)
                assertEquals(item.hash, request.header("X-SHA-256"))
                val token = requireNotNull(request.header("Authorization")).removePrefix("Nostr ")
                assertTrue(token.matches(Regex("[a-zA-Z0-9_-]+")))
                assertEquals(authorization.toJson(), String(android.util.Base64.decode(token, android.util.Base64.URL_SAFE)))
                val buffer = okio.Buffer()
                request.body!!.writeTo(buffer)
                assertEquals(item.size, buffer.size)
                assertEquals(item.hash, buffer.sha256().hex())
                assertFalse(buffer.readByteArray().toString(Charsets.ISO_8859_1).contains("TEST_CAMERA_123"))
                if (custom && calls == 1) throw java.io.IOException("offline")
                val url = "$publicBase/$storedHash.jpg"
                val json = if (optimized) """
                    {"url":"$url","type":"image/jpeg","sha256":"$storedHash","size":321,
                     "nip94":[["ox","${item.hash}"],["x","$storedHash"],["url","$url"],
                              ["m","image/jpeg"],["size","321"],["dim","48x32"]]}
                """.trimIndent() else """{"sha256":"${item.hash}","size":${item.size},"url":"$publicBase/${item.hash}.jpg"}"""
                Response.Builder().request(request).protocol(Protocol.HTTP_1_1)
                    .code(if (optimized) 201 else 200).message("OK").body(json.toResponseBody()).build()
            }.build()
            Blossom.send(server, item, authorization, progress, transport)
        }
        composer = vm
        vm.onSharedText("shared")
        until { vm.state.value.loaded && vm.state.value.saved }
        assertEquals(chosen, vm.state.value.blossom)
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
            // Robolectric recreates the cache root between tests. Attach this test's
            // provider before asking AndroidX to resolve a path in that root.
            val authority = "${context.packageName}.shots"
            FileProvider().attachInfo(context, context.packageManager.resolveContentProvider(authority,
                android.content.pm.PackageManager.GET_META_DATA)!!)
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
        vm.onBackupClicked()
        assertFalse(vm.state.value.isPublishing)
        vm.onPublishClicked()
        vm.onPublishClicked()
        until { attempts.isNotEmpty() || vm.state.value.errorMessage != null }
        if (custom) {
            assertEquals(1, calls)
            assertTrue(attempts.isEmpty())
            assertNotNull(vm.state.value.errorMessage)
            assertTrue(vm.state.value.media!!.file.exists())
            assertTrue(vm.state.value.canUseBackup)
            if (backup) vm.onBackupClicked() else vm.onRetry()
            until { attempts.isNotEmpty() || vm.state.value.errorMessage != null }
        }
        assertNull(vm.state.value.errorMessage)
        val (payload, first) = attempts.remove()
        val event = EventFactory.signedEventFromJson(org.json.JSONArray(payload).getJSONObject(1).toString())
        assertTrue(EventVerifier.verify(event))
        first.onFailure(java.io.IOException(), null)
        until { !vm.state.value.isPublishing }
        if (media) {
            assertEquals(expectedUploads, calls)
            assertFalse(vm.state.value.canUseBackup)
            if (backup) {
                assertEquals(chosen, runBlocking { prefs.launchState().blossom })
                assertEquals(BlossomServer.DEFAULT, vm.state.value.uploadServer)
            } else if (custom) {
                runBlocking { prefs.setBlossom(BlossomServer.DEFAULT) }
                until { vm.state.value.blossom == BlossomServer.DEFAULT }
                assertEquals(chosen, vm.state.value.uploadServer)
            }
            assertEquals("imeta", event.tags.single().first())
            if (optimized) {
                val url = "$publicBase/$storedHash.jpg"
                assertEquals(url, event.content)
                assertEquals(listOf("imeta", "url $url", "m image/jpeg", "x $storedHash",
                    "size 321", "dim 48x32"), event.tags.single())
            } else {
                assertEquals("$publicBase/${vm.state.value.media!!.hash}.jpg", event.content)
            }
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
        assertEquals(expectedUploads, calls)
        assertNull(vm.state.value.media)
        if (media) assertFalse(copy!!.exists())
        val note = requireNotNull(vm.state.value.publishedNote)
        assertFalse(String(Bech32.decode(note.nevent).second).contains("hidden"))
        assertTrue(attempts.isEmpty())
    }
}
