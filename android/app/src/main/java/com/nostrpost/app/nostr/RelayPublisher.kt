package com.nostrpost.app.nostr

import kotlinx.coroutines.*
import kotlinx.coroutines.channels.Channel
import okhttp3.*
import okio.ByteString
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.coroutines.resume

/** Result of one relay attempt. */
sealed class RelayAttempt {
    abstract val relay: String

    /** The relay has the note now, whether it is new there or was already stored. */
    val isDelivered: Boolean get() = this is Accepted || this is Rejected && isDuplicate

    data class Accepted(override val relay: String) : RelayAttempt()

    data class Rejected(
        override val relay: String,
        val reason: String
    ) : RelayAttempt() {
        /** NIP-20 relays use a `duplicate:` prefix when they already stored the event. */
        val isDuplicate: Boolean
            get() = reason.trimStart().startsWith("duplicate:", ignoreCase = true)
    }

    data class Timeout(override val relay: String) : RelayAttempt()

    data class Unreachable(
        override val relay: String,
        val detail: String? = null
    ) : RelayAttempt()
}

data class RelayFailure(
    val relay: String,
    val reason: String,
    val kind: Kind
) {
    enum class Kind { REJECTED, TIMEOUT, UNREACHABLE }
}

data class PublishResult(
    val success: Boolean,
    val relay: String?,
    val error: String?,
    val failures: List<RelayFailure> = emptyList(),
    /** True when every responding relay said the event already exists (safe to treat as published). */
    val alreadyPublished: Boolean = false,
    /** Relay failures are transient by nature; the UI should always offer Retry. */
    val retryable: Boolean = true
)

/** Small transport seam so relay completion can be tested deterministically without a network. */
internal interface RelayTransport {
    fun open(url: String, listener: RelaySocketListener): RelaySocket
}

internal interface RelaySocket {
    fun send(text: String): Boolean
    fun close(code: Int, reason: String)
    fun cancel()
}

internal interface RelaySocketListener {
    fun onOpen(socket: RelaySocket)
    fun onMessage(text: String)
    fun onFailure(error: Throwable, httpCode: Int?)
    fun onClosed(code: Int, reason: String)
}

private fun defaultClient(): OkHttpClient = OkHttpClient.Builder()
    .followRedirects(false)
    .connectTimeout(5, TimeUnit.SECONDS)
    .readTimeout(5, TimeUnit.SECONDS)
    .writeTimeout(5, TimeUnit.SECONDS)
    .build()

class RelayPublisher internal constructor(
    private val transport: RelayTransport,
    private val networkAvailable: () -> Boolean = { true }
) {
    constructor(networkAvailable: () -> Boolean = { true }) :
        this(OkHttpRelayTransport(), networkAvailable)

    /**
     * Outlives the screen that asked. The person is done as soon as one relay has the note, but
     * the other relays they chose must still get it.
     */
    private val delivery = CoroutineScope(SupervisorJob() + Dispatchers.IO)

    fun isOnline() = networkAvailable()

    companion object {
        const val OFFLINE = "You’re offline. Your draft is saved, so publish again once you’re back online."

        /** The relays a note really goes to, in the order in which [publish] reports them. */
        fun targets(relays: List<String>): List<String> =
            relays.map { RelayConfig.normalizeOrNull(it) ?: it }.distinct()
    }

    /**
     * Sends the note to all relays at once and returns when the first one acknowledges the exact
     * event id with `OK true`. The rest keep going, each until it answers or runs out of time.
     *
     * If no relay takes the note, the result explains why. If the caller is cancelled before any
     * relay has the note, nothing more is sent.
     *
     * @param onAnswer called once for each relay from a background thread, also after the return.
     */
    suspend fun publish(
        signed: SignedEvent,
        relays: List<String>,
        timeoutMs: Long = 8000,
        onAnswer: (RelayAttempt) -> Unit = {}
    ): PublishResult {
        if (relays.isEmpty()) return PublishResult(false, null, "No relays configured")
        if (!networkAvailable()) {
            return PublishResult(
                success = false,
                relay = null,
                error = OFFLINE,
                retryable = true
            )
        }

        val payload = "[\"EVENT\",${signed.toJson()}]"
        val targets = targets(relays)
        val answers = Channel<RelayAttempt>(targets.size) // room for all, so nobody waits for the reader
        val jobs = targets.map { relay ->
            delivery.launch {
                val attempt = send(relay, signed.id, payload, timeoutMs)
                onAnswer(attempt)
                answers.send(attempt)
            }
        }

        val heard = mutableListOf<RelayAttempt>()
        try {
            while (heard.size < targets.size && heard.none { it.isDelivered }) heard += answers.receive()
        } finally {
            if (heard.none { it.isDelivered }) jobs.forEach { it.cancel() }
        }

        val delivered = heard.firstOrNull { it.isDelivered }
        val failures = heard.filterNot { it.isDelivered }.map { it.toFailure() }
        return PublishResult(
            success = delivered != null,
            relay = delivered?.relay,
            error = if (delivered == null) PublishErrorFormatter.message(failures) else null,
            failures = failures,
            alreadyPublished = delivered is RelayAttempt.Rejected
        )
    }

    private suspend fun send(relay: String, eventId: String, payload: String, timeoutMs: Long): RelayAttempt {
        val started = System.nanoTime()
        val attempt = try {
            if (!RelayConfig.isValidRelayUrl(relay)) RelayAttempt.Unreachable(relay, "Invalid relay URL")
            else withTimeoutOrNull(timeoutMs) { publishToRelay(relay, eventId, payload) }
                ?: RelayAttempt.Timeout(relay)
        } catch (e: CancellationException) {
            throw e
        } catch (_: Exception) {
            RelayAttempt.Unreachable(relay)
        }
        val elapsed = (System.nanoTime() - started) / 1_000_000
        when {
            attempt.isDelivered -> RelayHealthStore.recordSuccess(relay, elapsed)
            attempt is RelayAttempt.Rejected ->
                RelayHealthStore.recordFailure(relay, attempt.reason.ifBlank { "rejected" })
            attempt is RelayAttempt.Timeout -> RelayHealthStore.recordFailure(relay, "timed out")
            else -> RelayHealthStore.recordFailure(relay, "unreachable")
        }
        return attempt
    }

    private suspend fun publishToRelay(
        relayUrl: String,
        expectedId: String,
        payload: String
    ): RelayAttempt = suspendCancellableCoroutine { cont ->
        val finished = AtomicBoolean(false)
        // A note is only sent on an open socket, so this is set before any answer can arrive.
        var opened: RelaySocket? = null

        // Exactly-once completion: onMessage/onFailure/onClosed/timeout can race on different
        // OkHttp threads. Only the first outcome may resume this continuation.
        fun finish(result: RelayAttempt) {
            if (!finished.compareAndSet(false, true)) return
            if (cont.isActive) cont.resume(result)
        }

        val listener = object : RelaySocketListener {
            override fun onOpen(socket: RelaySocket) {
                opened = socket
                try {
                    if (!socket.send(payload)) {
                        finish(RelayAttempt.Unreachable(relayUrl))
                        socket.cancel()
                    }
                } catch (e: Exception) {
                    finish(RelayAttempt.Unreachable(relayUrl))
                    socket.cancel()
                }
            }

            override fun onMessage(text: String) {
                val ok = RelayMessageParser.parseOk(text) ?: return
                if (!ok.id.equals(expectedId, ignoreCase = true)) return
                if (ok.accepted) {
                    finish(RelayAttempt.Accepted(relayUrl))
                    try { opened?.close(1000, "done") } catch (_: Exception) {}
                } else {
                    finish(RelayAttempt.Rejected(relayUrl, ok.reason))
                    try { opened?.close(1000, "rejected") } catch (_: Exception) {}
                }
            }

            override fun onFailure(error: Throwable, httpCode: Int?) {
                val detail = buildString {
                    append(error.message ?: error.javaClass.simpleName)
                    if (httpCode != null) append(" (HTTP $httpCode)")
                }
                finish(RelayAttempt.Unreachable(relayUrl, detail))
            }

            override fun onClosed(code: Int, reason: String) {
                if (!finished.get()) {
                    finish(
                        RelayAttempt.Unreachable(
                            relayUrl,
                            "connection closed before OK ($code${if (reason.isBlank()) "" else ": $reason"})"
                        )
                    )
                }
            }
        }

        val socket = try {
            transport.open(relayUrl, listener)
        } catch (e: Exception) {
            finish(RelayAttempt.Unreachable(relayUrl, e.message))
            null
        }

        cont.invokeOnCancellation {
            try { socket?.cancel() } catch (_: Exception) {}
        }
    }
}

private fun RelayAttempt.toFailure(): RelayFailure = when (this) {
    is RelayAttempt.Rejected -> RelayFailure(relay, reason.ifBlank { "rejected without a reason" }, RelayFailure.Kind.REJECTED)
    is RelayAttempt.Timeout -> RelayFailure(relay, "timed out", RelayFailure.Kind.TIMEOUT)
    is RelayAttempt.Unreachable -> RelayFailure(relay, detail ?: "unreachable", RelayFailure.Kind.UNREACHABLE)
    is RelayAttempt.Accepted -> RelayFailure(relay, "accepted", RelayFailure.Kind.UNREACHABLE)
}

/** Says in plain words why no relay has the note. */
object PublishErrorFormatter {

    fun message(failures: List<RelayFailure>): String {
        val refused = failures.filter { it.kind == RelayFailure.Kind.REJECTED }
        if (refused.isNotEmpty()) {
            val first = refused.first()
            return "${hostOf(first.relay)} refused your note: “${first.reason}”" + when (val others = refused.size - 1) {
                0 -> ""
                1 -> " One more relay refused it too."
                else -> " $others more relays refused it too."
            }
        }
        // The note may have arrived and only the answer got lost. A retry sends the same event again.
        if (failures.any { it.kind == RelayFailure.Kind.TIMEOUT })
            return "No relay confirmed your note in time. Trying again is safe, because it can’t appear twice."
        return if (failures.size == 1) "Couldn’t reach ${hostOf(failures.first().relay)}. Your note is still here."
            else "Couldn’t reach any of your relays. Your note is still here."
    }

    internal fun hostOf(url: String): String = try {
        java.net.URI(url).host ?: url
    } catch (_: Exception) {
        url
    }
}

private class OkHttpRelayTransport : RelayTransport {
    private val client by lazy { defaultClient() }
    override fun open(url: String, listener: RelaySocketListener): RelaySocket {
        val request = Request.Builder().url(url).build()
        val socket = OkHttpRelaySocket(client.newWebSocket(request, listener.toOkHttp()))
        return socket
    }

    private fun RelaySocketListener.toOkHttp(): WebSocketListener = object : WebSocketListener() {
        override fun onOpen(webSocket: WebSocket, response: Response) {
            this@toOkHttp.onOpen(OkHttpRelaySocket(webSocket))
        }

        override fun onMessage(webSocket: WebSocket, text: String) {
            this@toOkHttp.onMessage(text)
        }

        override fun onMessage(webSocket: WebSocket, bytes: ByteString) {
            // NIP-01 relay messages are text frames.
        }

        override fun onFailure(webSocket: WebSocket, t: Throwable, response: Response?) {
            this@toOkHttp.onFailure(t, response?.code)
        }

        override fun onClosing(webSocket: WebSocket, code: Int, reason: String) {
            webSocket.close(1000, null)
            this@toOkHttp.onClosed(code, reason)
        }

        override fun onClosed(webSocket: WebSocket, code: Int, reason: String) {
            this@toOkHttp.onClosed(code, reason)
        }
    }
}

private class OkHttpRelaySocket(private val webSocket: WebSocket) : RelaySocket {
    override fun send(text: String): Boolean = webSocket.send(text)
    override fun close(code: Int, reason: String) { webSocket.close(code, reason) }
    override fun cancel() = webSocket.cancel()
}
