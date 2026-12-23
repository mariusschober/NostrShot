package com.nostrpost.app.media

import com.nostrpost.app.nostr.SignedEvent
import java.io.File
import java.io.IOException
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.*
import okhttp3.OkHttpClient
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class UploadCancelTest {
    /** The connection blocks its thread. Without help it would go on after the person pressed Cancel. */
    @Test fun cancelEndsTheConnectionAtOnce() = runBlocking {
        val file = File.createTempFile("photo", ".jpg").apply { writeBytes(ByteArray(1000)) }
        val item = Attachment(file, "image/jpeg", "ab".repeat(32), file.length(),
            android.graphics.Bitmap.createBitmap(1, 1, android.graphics.Bitmap.Config.ARGB_8888), "1x1")
        val pass = SignedEvent("12".repeat(32), "34".repeat(32), 1, Blossom.KIND,
            Blossom.authorization(BlossomServer.DEFAULT, item.hash, 1), "", "56".repeat(64))
        val isConnected = CountDownLatch(1)
        val isOver = CountDownLatch(1)
        val client = OkHttpClient.Builder().addInterceptor { chain ->
            isConnected.countDown()
            while (!chain.call().isCanceled()) Thread.sleep(5)
            isOver.countDown()
            throw IOException("Canceled")
        }.build()
        val upload = launch(Dispatchers.Default) { Blossom.send(BlossomServer.DEFAULT, item, pass, {}, client) }
        assertTrue(isConnected.await(5, TimeUnit.SECONDS))
        upload.cancel()
        assertTrue("the connection is still open", isOver.await(2, TimeUnit.SECONDS))
        withTimeout(2000) { upload.join() }
        assertTrue(upload.isCancelled)
        file.delete()
        Unit
    }
}
