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
     * Publish concurrently to all relays and return success as soon as at least one relay
     * acknowledges the exact event id with `OK true`. All per-relay reasons are aggregated so the
     * UI can explain *why* a publish failed instead of showing a generic timeout.
     */
    suspend fun publish(signed: SignedEvent, relays: List<String>, timeoutMs: Long = 8000): PublishResult =
        coroutineScope {
            if (relays.isEmpty()) {
                return@coroutineScope PublishResult(false, null, "No relays configured")
            }
            if (!networkAvailable()) {
                return@coroutineScope PublishResult(
                    success = false,
                    relay = null,
                    error = "You're offline — your draft is saved. Publish again when you're back online.",
                    retryable = true
                )
            }

            val payload = "[\"EVENT\",${signed.toJson()}]"

            val targets = relays.map { RelayConfig.normalizeOrNull(it) ?: it }.distinct()
            val results = Channel<RelayAttempt>(targets.size)
            val jobs = targets.map { relay ->
                launch(Dispatchers.IO) {
                    val started = System.nanoTime()
                    val attempt = try {
                        if (!RelayConfig.isValidRelayUrl(relay)) {
                            RelayAttempt.Unreachable(relay, "Invalid relay URL")
                        } else {
                            withTimeoutOrNull(timeoutMs) {
                                publishToRelay(relay, signed.id, payload)
                            } ?: RelayAttempt.Timeout(relay)
                        }
                    } catch (e: CancellationException) {
                        throw e
                    } catch (_: Exception) {
                        RelayAttempt.Unreachable(relay)
                    }
                    val elapsed = (System.nanoTime() - started) / 1_000_000
                    when (attempt) {
                        is RelayAttempt.Accepted -> RelayHealthStore.recordSuccess(relay, elapsed)
                        is RelayAttempt.Rejected -> if (attempt.isDuplicate) {
                            RelayHealthStore.recordSuccess(relay, elapsed)
                        } else RelayHealthStore.recordFailure(relay, attempt.reason.ifBlank { "rejected" })
                        is RelayAttempt.Timeout -> RelayHealthStore.recordFailure(relay, "timed out")
                        is RelayAttempt.Unreachable -> RelayHealthStore.recordFailure(relay, "unreachable")
                    }
                    results.send(attempt)
                }
            }

            val snapshot = mutableListOf<RelayAttempt>()
            try {
                while (snapshot.size < targets.size) {
                    val attempt = results.receive()
                    snapshot.add(attempt)
                    if (attempt is RelayAttempt.Accepted ||
                        (attempt is RelayAttempt.Rejected && attempt.isDuplicate)) break
                }
            } finally {
                jobs.forEach { it.cancel() }
            }
            // Cancelled siblings have no outcome. They did not time out.
            val firstSuccess = snapshot.filterIsInstance<RelayAttempt.Accepted>().firstOrNull()?.relay
            val failures = snapshot.filterNot { it is RelayAttempt.Accepted || (it is RelayAttempt.Rejected && it.isDuplicate) }.map { it.toFailure() }
            val duplicate = snapshot.filterIsInstance<RelayAttempt.Rejected>().firstOrNull { it.isDuplicate }

            when {
                firstSuccess != null -> PublishResult(true, firstSuccess, null, failures)
                duplicate != null -> PublishResult(
                    success = true,
                    relay = duplicate.relay,
                    error = null,
                    failures = failures,
                    alreadyPublished = true
                )
                else -> PublishResult(
                    success = false,
                    relay = null,
                    error = PublishErrorFormatter.message(failures),
                    failures = failures,
                    retryable = true
                )
            }
        }

    private suspend fun publishToRelay(
        relayUrl: String,
        expectedId: String,
        payload: String
    ): RelayAttempt = suspendCancellableCoroutine { cont ->
        val finished = AtomicBoolean(false)
        var socket: RelaySocket? = null

        // Exactly-once completion: onMessage/onFailure/onClosed/timeout can race on different
        // OkHttp threads. Only the first outcome may resume this continuation.
        fun finish(result: RelayAttempt) {
            if (!finished.compareAndSet(false, true)) return
            if (cont.isActive) cont.resume(result)
        }

        val listener = object : RelaySocketListener {
            override fun onOpen(socket: RelaySocket) {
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
                    try { socket?.close(1000, "done") } catch (_: Exception) {}
                } else {
                    finish(RelayAttempt.Rejected(relayUrl, ok.reason))
                    try { socket?.close(1000, "rejected") } catch (_: Exception) {}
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

        socket = try {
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

/** Turns per-relay attempts into one actionable sentence. */
object PublishErrorFormatter {

    fun message(failures: List<RelayFailure>): String {
        if (failures.isEmpty()) return "Couldn't publish — no relay answered. Your post is still here."
        val rejected = failures.filter { it.kind == RelayFailure.Kind.REJECTED }
        if (rejected.isNotEmpty()) {
            val first = rejected.first()
            val host = hostOf(first.relay)
            val detail = if (rejected.size > 1) " (+${rejected.size - 1} more)" else ""
            return "Relay $host rejected the post: ${first.reason}$detail"
        }
        val timedOut = failures.count { it.kind == RelayFailure.Kind.TIMEOUT }
        val unreachable = failures.count { it.kind == RelayFailure.Kind.UNREACHABLE }
        return buildString {
            append("Couldn't reach a relay (")
            if (timedOut > 0) append("$timedOut timed out")
            if (timedOut > 0 && unreachable > 0) append(", ")
            if (unreachable > 0) append("$unreachable unreachable")
            append("). Your post is still here.")
        }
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
