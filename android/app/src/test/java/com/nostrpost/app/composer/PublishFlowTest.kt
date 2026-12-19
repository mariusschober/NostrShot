package com.nostrpost.app.composer

import android.content.Context
import android.os.Looper
import androidx.test.core.app.ApplicationProvider
import com.nostrpost.app.nostr.*
import com.nostrpost.app.security.AndroidKeystoreSecretStore
import com.nostrpost.app.security.WrappingKeyProvider
import com.nostrpost.app.signing.SignerRepository
import com.nostrpost.app.storage.Preferences
import kotlinx.coroutines.runBlocking
import org.junit.Assert.*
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

    @Test fun lostAckRetriesExactEventAndRetainsIncomingShare() {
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
        val vm = ComposerViewModel(prefs, signer, RelayPublisher(transport))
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
        vm.onPublishClicked()
        vm.onPublishClicked()
        until { attempts.isNotEmpty() || vm.state.value.errorMessage != null }
        assertNull(vm.state.value.errorMessage)
        val (payload, first) = attempts.remove()
        val event = EventFactory.signedEventFromJson(org.json.JSONArray(payload).getJSONObject(1).toString())
        assertTrue(EventVerifier.verify(event))
        first.onFailure(java.io.IOException(), null)
        until { !vm.state.value.isPublishing }
        assertEquals(event.content, runBlocking { prefs.getDraftOnce() })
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
        val note = requireNotNull(vm.state.value.publishedNote)
        assertFalse(String(Bech32.decode(note.nevent).second).contains("hidden"))
        assertTrue(attempts.isEmpty())
    }
}
