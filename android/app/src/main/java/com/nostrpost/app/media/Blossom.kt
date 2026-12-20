package com.nostrpost.app.media

import android.util.Base64
import com.nostrpost.app.nostr.SignedEvent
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

internal object Blossom {
    const val KIND = 24242
    private val client by lazy {
        OkHttpClient.Builder().followRedirects(false).followSslRedirects(false)
            .retryOnConnectionFailure(false).callTimeout(5, TimeUnit.MINUTES)
            .writeTimeout(30, TimeUnit.SECONDS).build()
    }

    fun authorization(server: BlossomServer, hash: String, now: Long) = listOf(
        listOf("t","upload"), listOf("x",hash), listOf("expiration",(now + 300).toString()),
        listOf("server",server.base.host)
    )

    fun publicUrl(value: String, hash: String, server: BlossomServer = BlossomServer.DEFAULT): String {
        val url = value.toHttpUrl()
        require(url.isHttps && url.username.isEmpty() && url.password.isEmpty())
        require(url.query == null && url.fragment == null && value == url.toString())
        require(server.accepts(url))
        require(hash.matches(Regex("[0-9a-f]{64}")))
        require(url.encodedPath.matches(Regex("/([a-zA-Z0-9._~-]+/)*$hash(\\.(jpg|jpeg|mp4))?")))
        return value
    }

    suspend fun upload(server: BlossomServer, media: Attachment, auth: SignedEvent, progress: (Int) -> Unit): String =
        send(server, media, auth, progress, client)

    internal suspend fun send(server: BlossomServer, media: Attachment, auth: SignedEvent, progress: (Int) -> Unit, transport: OkHttpClient): String =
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
            transport.newCall(request).execute().use { response ->
                check(response.isSuccessful)
                val src = requireNotNull(response.body).source()
                require(!src.request(65537))
                val json = JSONObject(src.readUtf8())
                require(json.getString("sha256") == media.hash && json.getLong("size") == media.size)
                publicUrl(json.getString("url"), media.hash, server)
            }
        }
}
