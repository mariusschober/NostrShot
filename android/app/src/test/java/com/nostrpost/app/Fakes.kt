package com.nostrpost.app

import android.os.Looper
import com.nostrpost.app.nostr.RelaySocket
import com.nostrpost.app.nostr.RelaySocketListener
import com.nostrpost.app.nostr.RelayTransport
import com.nostrpost.app.security.WrappingKeyProvider
import java.io.IOException
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import org.json.JSONArray
import org.robolectric.Shadows.shadowOf

/** Stands in for Android's key store, which does not exist on the JVM. */
internal class MemoryKeys : WrappingKeyProvider {
    var key: SecretKey? = null

    /** Runs before each look at the key. It can throw like a key store that does not answer. */
    var onLook: (Int) -> Unit = {}
    var looks = 0

    override fun getExistingKey(): SecretKey? {
        onLook(++looks)
        return key
    }

    override fun peekKey() = key
    override fun getOrCreateKey() = (key ?: newKey().also { key = it }) to "Software"
    override fun deleteKey() { key = null }

    fun newKey(): SecretKey = KeyGenerator.getInstance("AES").apply { init(256) }.generateKey()
}

/** Relays that answer only when a test tells them to. */
internal class FakeRelays : RelayTransport {
    class Post(val relay: String, val text: String, private val listener: RelaySocketListener) {
        val event get() = JSONArray(text).getJSONObject(1)!!
        fun accept() = answer(true, "")
        fun refuse(reason: String) = answer(false, reason)
        fun drop() = listener.onFailure(IOException("gone"), null)
        private fun answer(isAccepted: Boolean, reason: String) =
            listener.onMessage(JSONArray(listOf("OK", event.getString("id"), isAccepted, reason)).toString())
    }

    val posts = LinkedBlockingQueue<Post>()
    val cancelled = LinkedBlockingQueue<String>()

    override fun open(url: String, listener: RelaySocketListener): RelaySocket {
        val socket = object : RelaySocket {
            override fun send(text: String) = posts.offer(Post(url, text, listener))
            override fun close(code: Int, reason: String) {}
            override fun cancel() { cancelled += url }
        }
        listener.onOpen(socket)
        return socket
    }

    fun next(): Post = checkNotNull(posts.poll(5, TimeUnit.SECONDS)) { "No relay was asked" }
}

/** Lets the main thread work until [condition] holds. */
internal fun until(what: String = "it", condition: () -> Boolean) {
    val deadline = System.nanoTime() + 5_000_000_000L
    while (!condition()) {
        shadowOf(Looper.getMainLooper()).idle()
        check(System.nanoTime() < deadline) { "Waited too long for $what" }
        Thread.sleep(5)
    }
}
