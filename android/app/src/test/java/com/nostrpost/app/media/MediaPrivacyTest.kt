package com.nostrpost.app.media

import org.junit.Assert.*
import org.junit.Test
import java.io.File
import java.nio.ByteBuffer

class MediaPrivacyTest {
    @Test fun rejectsUnknownAndPrivateUploadUrls() {
        val hash = "ab".repeat(32)
        val valid = "https://image.nostr.build/$hash.jpg"
        assertEquals(valid, Blossom.publicUrl(valid, hash))
        for (bad in listOf("$valid?q=tracker", "$valid#ref", valid.replace("https:", "http:"),
            valid.replace("nostr.build","nostr.build.evil.com"), valid.replace(hash, "ee".repeat(32)))) {
            assertThrows(IllegalArgumentException::class.java) { Blossom.publicUrl(bad, hash) }
        }
    }

    @Test fun dropVideoUserDataPreserveSlicesAndFailClosedOnInvalidFraming() {
        for (hevc in listOf(false, true)) {
            val out = ByteBuffer.allocate(128)
            val sei = byteArrayOf(0,0,0,1, if (hevc) 78 else 6,1) + "GPS".toByteArray()
            val frame = byteArrayOf(0,0,0,1, if (hevc) 38 else 5,1,2,3)
            val length = NalFilter.clean(ByteBuffer.wrap(sei + frame), out, hevc, false)
            assertArrayEquals(frame, out.array().copyOf(length))
            assertEquals(0, NalFilter.clean(ByteBuffer.wrap(sei), out, hevc, true))
            assertThrows(IllegalArgumentException::class.java) {
                NalFilter.clean(ByteBuffer.wrap(byteArrayOf(1,2,3)), out, hevc, false)
            }
        }
    }

    @Test fun eraseContainerMetadataWithoutMovingMediaOrAlteringIt() {
        fun box(type: String, data: ByteArray) = ByteBuffer.allocate(data.size + 8)
            .putInt(data.size + 8).put(type.toByteArray()).put(data).array()
        val media = box("mdat", byteArrayOf(1,2,3,4))
        val date = byteArrayOf(0,0,0,0) + ByteArray(8) { 17 }
        val moov = box("moov", box("mvhd",date) + box("udta","GPS".toByteArray()))
        val file = File.createTempFile("privacy", ".mp4")
        try {
            file.writeBytes(moov + media)
            scrubMuxerMetadata(file)
            val actual = file.readBytes()
            assertEquals(moov.size + media.size, actual.size)
            assertArrayEquals(media, actual.copyOfRange(moov.size, actual.size))
            assertArrayEquals(ByteArray(8), actual.copyOfRange(20,28))
            assertFalse(String(actual).contains("GPS"))
            file.writeBytes(moov.copyOf(15))
            assertThrows(IllegalArgumentException::class.java) { scrubMuxerMetadata(file) }
        } finally { file.delete() }
    }
}
