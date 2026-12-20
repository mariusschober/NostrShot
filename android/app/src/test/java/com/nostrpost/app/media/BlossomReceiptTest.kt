package com.nostrpost.app.media

import android.graphics.Bitmap
import com.nostrpost.app.nostr.Bech32
import com.nostrpost.app.nostr.Hex
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import java.io.File

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class BlossomReceiptTest {
    // Real HTTP 201 from a synthetic JPEG, uploaded under a disposable identity.
    private val raw = requireNotNull(javaClass.getResourceAsStream("/nostr-build-optimized.json"))
        .bufferedReader().use { it.readText() }
    private val npub = "npub1yerrrcz2uvjsfzn09swfyxr3p03w38y60tkhcn9tlkj7g2c2xews3pag9w"
    private val author = Hex.encode(Bech32.decodeNpub(npub))
    private val original = "d5ac272fbb6ecb469a80c754192a40dd2aec2195551fb00ee1d29a1dd2058af2"
    private val stored = "66a3a038a40910d068910e660afb516fefb6f8271e0450f5faadd83961b70480"
    private val media = Attachment(File("test.jpg"), "image/jpeg", original, 1232L,
        Bitmap.createBitmap(1, 1, Bitmap.Config.ARGB_8888), "96x96")
    private val default = BlossomServer.DEFAULT

    @Test fun acceptsOptimizedReceiptFromNostrBuild() {
        assertEquals(UploadedBlob("https://$npub.blossom.band/$stored.jpg", stored, 671L, "96x96"),
            Blossom.receipt(default, author, media, JSONObject(raw)))
    }

    @Test fun accountDomainIsBoundToAuthorAndHttpsOrigin() {
        val url = JSONObject(raw).getString("url")
        assertThrows(IllegalArgumentException::class.java) {
            Blossom.publicUrl(url, stored, default, "00".repeat(32))
        }
        for (domain in listOf("other.blossom.band", "$npub.blossom.band.example", "$npub.blossom.band:8443")) {
            assertThrows(IllegalArgumentException::class.java) {
                Blossom.publicUrl(url.replace("$npub.blossom.band", domain), stored, default, author)
            }
        }
    }

    @Test fun refusesUnlinkedOrInconsistentOptimizations() {
        for (index in listOf(0, 1, 2, 3, 4, 8)) {
            val json = JSONObject(raw)
            json.getJSONArray("nip94").getJSONArray(index).put(1, "invalid")
            assertThrows(IllegalArgumentException::class.java) { Blossom.receipt(default, author, media, json) }
        }
        val duplicate = JSONObject(raw)
        duplicate.getJSONArray("nip94").apply { put(getJSONArray(1)) }
        assertThrows(IllegalArgumentException::class.java) { Blossom.receipt(default, author, media, duplicate) }
        assertThrows(IllegalArgumentException::class.java) {
            Blossom.receipt(default, author, media, JSONObject(raw).put("type", "video/mp4"))
        }
        assertThrows(org.json.JSONException::class.java) {
            Blossom.receipt(default, author, media, JSONObject(raw).apply { remove("nip94") })
        }
    }

    @Test fun customServerCannotChangeBytesEvenWithExplicitCdn() {
        val custom = requireNotNull(BlossomServer.parse("files.example", "$npub.blossom.band"))
        assertThrows(IllegalArgumentException::class.java) {
            Blossom.receipt(custom, author, media, JSONObject(raw))
        }
        val url = "https://$npub.blossom.band/$original.jpg"
        val exact = JSONObject().put("url", url).put("sha256", original).put("size", media.size)
        for (server in listOf(default, custom)) {
            assertEquals(UploadedBlob(url, original, media.size, media.dimensions),
                Blossom.receipt(server, author, media, exact))
            assertThrows(IllegalArgumentException::class.java) {
                Blossom.receipt(server, author, media, JSONObject(exact.toString()).put("size", 671))
            }
        }
    }
}
