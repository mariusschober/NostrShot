package com.nostrpost.app.media

import android.util.Base64
import com.nostrpost.app.nostr.SignedEvent
import com.nostrpost.app.nostr.Bech32
import java.io.IOException
import kotlinx.coroutines.*
import okhttp3.*
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.RequestBody.Companion.asRequestBody
import okio.BufferedSink
import okio.ForwardingSink
import okio.buffer
import org.json.JSONObject
import java.util.concurrent.TimeUnit

data class UploadedBlob(val url: String, val hash: String, val size: Long, val dimensions: String?)

internal class UploadRejected(val status: Int) : IOException()

internal object Blossom {
    const val KIND = 24242
    private val client by lazy {
        OkHttpClient.Builder().followRedirects(false).followSslRedirects(false)
            .retryOnConnectionFailure(false).callTimeout(5, TimeUnit.MINUTES)
            .writeTimeout(30, TimeUnit.SECONDS).readTimeout(45, TimeUnit.SECONDS).build()
    }

    fun authorization(server: BlossomServer, hash: String, now: Long) = listOf(
        listOf("t","upload"), listOf("x",hash), listOf("expiration",(now + 300).toString()),
        listOf("server",server.base.host)
    )

    fun publicUrl(
        value: String, hash: String, server: BlossomServer = BlossomServer.DEFAULT, author: String? = null
    ): String {
        val url = value.toHttpUrl()
        require(url.isHttps && url.username.isEmpty() && url.password.isEmpty())
        require(url.query == null && url.fragment == null && value == url.toString())
        // The built-in host serves each account under its own domain. Never trust
        // arbitrary blossom.band subdomains, or send an upload token to this CDN.
        require(server.accepts(url) || (server == BlossomServer.DEFAULT && author != null &&
            url.port == 443 && url.host == "${Bech32.toNpub(author)}.blossom.band"))
        require(hash.matches(Regex("[0-9a-f]{64}")))
        require(url.encodedPath.matches(Regex("/([a-zA-Z0-9._~-]+/)*$hash(\\.(jpg|jpeg|mp4))?")))
        return value
    }

    internal fun receipt(
        server: BlossomServer, author: String, media: Attachment, json: JSONObject
    ): UploadedBlob {
        val hash = json.getString("sha256")
        val size = json.get("size").toString().toLong()
        val url = publicUrl(json.getString("url"), hash, server, author)
        if (hash == media.hash) {
            require(size == media.size)
            return UploadedBlob(url, hash, size, media.dimensions)
        }
        // nostr.build can optimize a JPEG or video even on /upload. Its NIP-94
        // ox tag links the bytes we authorized to the public representation.
        require(server == BlossomServer.DEFAULT && size in 1..LIMIT)
        val tags = json.getJSONArray("nip94")
        val fields = mutableMapOf<String, String>()
        for (i in 0 until tags.length()) {
            val tag = tags.getJSONArray(i)
            val key = tag.getString(0)
            when (key) {
                "ox", "x", "m", "url", "size", "dim" ->
                    require(fields.put(key, tag.getString(1)) == null)
            }
        }
        require(fields["ox"] == media.hash && fields["x"] == hash)
        require(fields["url"] == url && fields["size"] == size.toString())
        require(json.getString("type") == media.mime && fields["m"] == media.mime)
        val dimensions = fields["dim"]?.also { require(it.matches(Regex("[1-9][0-9]{0,5}x[1-9][0-9]{0,5}"))) }
        return UploadedBlob(url, hash, size, dimensions)
    }

    suspend fun upload(server: BlossomServer, media: Attachment, auth: SignedEvent, progress: (Int) -> Unit): UploadedBlob =
        send(server, media, auth, progress, client)

    internal suspend fun send(server: BlossomServer, media: Attachment, auth: SignedEvent, progress: (Int) -> Unit, transport: OkHttpClient): UploadedBlob =
        withContext(Dispatchers.IO) {
            require(auth.kind == KIND && media.file.length() == media.size)
            require(auth.tags.filter { it.firstOrNull() == "server" } == listOf(listOf("server", server.base.host)))
            require(listOf("t", "upload") in auth.tags && listOf("x", media.hash) in auth.tags)
            val token = Base64.encodeToString(auth.toJson().toByteArray(), Base64.NO_WRAP or Base64.URL_SAFE or Base64.NO_PADDING)
            val fileBody = media.file.asRequestBody(media.mime.toMediaType())
            val job = currentCoroutineContext().job
            val body = object : RequestBody() {
                override fun contentType() = fileBody.contentType()
                override fun contentLength() = media.size
                override fun isOneShot() = true
                override fun writeTo(sink: BufferedSink) {
                    var sent = 0L
                    var previous = 0
                    val counting = object : ForwardingSink(sink) {
                        override fun write(source: okio.Buffer, byteCount: Long) {
                            job.ensureActive()
                            super.write(source, byteCount)
                            sent += byteCount
                            val percent = (100 * sent / media.size).toInt()
                            if (percent > previous) { previous = percent; progress(percent) }
                        }
                    }.buffer()
                    fileBody.writeTo(counting)
                    counting.emit()
                }
            }
            val request = Request.Builder().url(server.uploadUrl).put(body)
                .header("Authorization","Nostr $token").header("X-SHA-256",media.hash).build()
            val call = transport.newCall(request)
            // The call blocks its thread, so somebody else has to end it when the upload is cancelled.
            val guard = launch(start = CoroutineStart.UNDISPATCHED) { try { awaitCancellation() } finally { call.cancel() } }
            try {
                call.execute().use { response ->
                    if (!response.isSuccessful) throw UploadRejected(response.code)
                    val src = requireNotNull(response.body).source()
                    require(!src.request(65537))
                    receipt(server, auth.pubkey, media, JSONObject(src.readUtf8()))
                }
            } catch (e: IOException) {
                ensureActive() // A connection that ended because the person stopped it is no failure.
                throw e
            } finally {
                guard.cancel()
            }
        }
}
