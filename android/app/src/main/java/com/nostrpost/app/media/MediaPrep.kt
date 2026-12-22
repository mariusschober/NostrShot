package com.nostrpost.app.media

import android.content.Context
import android.graphics.*
import android.media.*
import android.net.Uri
import android.util.Size
import com.nostrpost.app.nostr.Hex
import kotlinx.coroutines.*
import java.io.File
import java.nio.ByteBuffer
import java.security.MessageDigest

class Attachment internal constructor(
    internal val file: File, val mime: String, val hash: String, val size: Long,
    val preview: Bitmap, val dimensions: String, val seconds: Long = 0,
    val quality: MediaQuality = MediaQuality.ADAPTIVE, val compressionSkipped: Boolean = false
)

internal const val LIMIT = 150L * 1024 * 1024

/** The longer edge of a preview, enough for the width of a phone. */
private const val PREVIEW = 1280

// Own the output across the dispatch boundary so cancellation during the
// return to the UI cannot leave a finished but unreachable private file.
internal suspend fun prepare(context: Context, uri: Uri, quality: MediaQuality = MediaQuality.ADAPTIVE): Attachment {
    var pending: File? = null
    return try {
        withContext(Dispatchers.IO) {
            prepareFile(context, uri, quality) { pending = it }
        }
    } catch (failure: Throwable) {
        pending?.delete()
        throw failure
    }
}

private suspend fun prepareFile(context: Context, uri: Uri, quality: MediaQuality, created: (File) -> Unit): Attachment {
    require(uri.scheme == "content")
    val resolver = context.contentResolver
    val video = resolver.getType(uri)?.startsWith("video/") == true
    val output = File.createTempFile("shot-", if (video) ".mp4" else ".jpg", context.cacheDir)
    created(output)
    val duration: Long
    val preview: Bitmap
    val dimensions: String
    var compressionSkipped = false
    if (video) {
        val input = if (quality == MediaQuality.ORIGINAL) null else videoInput(context, uri)
        val plan = input?.let { quality.video(it.bitrate) }
        val converted = if (input == null || plan == null) null else {
            val temp = File.createTempFile("shot-encode-", ".mp4", context.cacheDir)
            try {
                compressVideo(context, uri, input, plan, temp)
                currentCoroutineContext().ensureActive()
                // Never send the encoder output directly. Remove container metadata and
                // encoder user data exactly as on the no-transcode path.
                if (temp.length() in 1..LIMIT && (input.bytes <= 0 || temp.length() < input.bytes)) {
                    remux(context, uri, output, temp)
                } else null
            } catch (cancel: CancellationException) {
                throw cancel
            } catch (_: Exception) {
                currentCoroutineContext().ensureActive()
                compressionSkipped = true
                null
            } finally { temp.delete() }
        }
        val info = converted ?: remux(context, uri, output)
        scrubMuxerMetadata(output)
        duration = info.first
        dimensions = info.second
        val frames = MediaMetadataRetriever()
        try {
            frames.setDataSource(output.path)
            val width = dimensions.substringBefore('x').toInt()
            val height = dimensions.substringAfter('x').toInt()
            val scale = minOf(1f, PREVIEW.toFloat() / maxOf(width, height))
            preview = requireNotNull(frames.getScaledFrameAtTime(0,
                MediaMetadataRetriever.OPTION_CLOSEST_SYNC, maxOf(1,(width*scale).toInt()),
                maxOf(1,(height*scale).toInt())))
        } finally { frames.release() }
    } else {
        // ImageDecoder bakes EXIF orientation into pixels. A fresh opaque
        // sRGB canvas discards profiles, thumbnails, gain maps and metadata.
        duration = 0
        var jpeg = 95
        val pixels = ImageDecoder.decodeBitmap(ImageDecoder.createSource(resolver, uri)) { decoder, info, _ ->
            require(!info.isAnimated && info.size.width.toLong()*info.size.height <= 100_000_000)
            decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
            decoder.setTargetColorSpace(ColorSpace.get(ColorSpace.Named.SRGB))
            val graphic = info.mimeType == "image/png" || info.size.height > info.size.width * 2L
            val plan = quality.photo(info.size.width, info.size.height, graphic)
            // Bound simultaneous decoder and canvas allocations on low-memory devices.
            require(plan.width.toLong() * plan.height * 8 <= Runtime.getRuntime().maxMemory() * 3 / 4)
            jpeg = plan.jpeg
            decoder.setTargetSize(plan.width, plan.height)
        }
        currentCoroutineContext().ensureActive()
        val clean = Bitmap.createBitmap(pixels.width, pixels.height, Bitmap.Config.ARGB_8888)
        Canvas(clean).apply { drawColor(Color.WHITE); drawBitmap(pixels, 0f, 0f, null) }
        pixels.recycle()
        if (jpeg < 90 && clean.hasTextEdges()) jpeg = if (quality == MediaQuality.EFFICIENT) 82 else 90
        dimensions = "${clean.width}x${clean.height}"
        output.outputStream().buffered().use { check(clean.compress(Bitmap.CompressFormat.JPEG, jpeg, it)) }
        val small = fit(Size(clean.width, clean.height), PREVIEW)
        preview = Bitmap.createScaledBitmap(clean, small.width, small.height, true)
        if (preview !== clean) clean.recycle()
    }
    require(output.length() in 1..LIMIT)
    val digest = MessageDigest.getInstance("SHA-256")
    output.inputStream().use { input ->
        val buffer = ByteArray(128 * 1024)
        while (true) {
            currentCoroutineContext().ensureActive()
            val n = input.read(buffer)
            if (n < 0) break
            digest.update(buffer, 0, n)
        }
    }
    return Attachment(output, if (video) "video/mp4" else "image/jpeg",
        Hex.encode(digest.digest()), output.length(), preview, dimensions, duration, quality, compressionSkipped)

}

// Sparse high-contrast strokes on a predominantly light/dark page are a useful
// signal for documents and screenshots saved as JPEG. No OCR or extra decode.
internal fun Bitmap.hasTextEdges(): Boolean {
    if (width < 64 || height < 64) return false
    val row = IntArray(width)
    var strokes = 0
    var paper = 0
    var count = 0
    for (y in 0 until height step maxOf(1, height / 32)) {
        getPixels(row, 0, width, 0, y, width, 1)
        var previous = -1
        for (rgb in row) {
            val light = (Color.red(rgb) + 2 * Color.green(rgb) + Color.blue(rgb)) / 4
            if (light >= 220 || light <= 35) paper++
            if (previous >= 0 && kotlin.math.abs(previous - light) > 80) strokes++
            previous = light
        }
        count += width
    }
    return paper * 10 > count * 7 && strokes * 100 > count
}

private fun fit(size: Size, edge: Int): Size {
    val scale = minOf(1f, edge.toFloat()/maxOf(size.width, size.height))
    return Size(maxOf(1,(size.width*scale).toInt()), maxOf(1,(size.height*scale).toInt()))
}

private fun MediaFormat.config(key: String, hevc: Boolean): ByteBuffer {
    val raw = requireNotNull(getByteBuffer(key))
    require(raw.remaining() in 1..1_048_576)
    val clean = ByteBuffer.allocate(raw.remaining()*2)
    require(NalFilter.clean(raw, clean, hevc, true) > 0)
    return clean
}

// Rebuild the MP4 from an allowlist, never copy the source container,
// track metadata, timed GPS, chapters, subtitles, artwork or device fields.
private suspend fun remux(context: Context, uri: Uri, output: File, encoded: File? = null): Pair<Long, String> {
    val source = MediaExtractor()
    try {
        if (encoded == null) source.setDataSource(context, uri, null) else source.setDataSource(encoded.path)
        val tracks = (0 until source.trackCount).map { source.getTrackFormat(it) }
        fun mime(i: Int) = tracks[i].getString(MediaFormat.KEY_MIME).orEmpty()
        val video = tracks.indices.first { mime(it).startsWith("video/") }
        val audio = tracks.indices.firstOrNull { mime(it).startsWith("audio/") }
        val format = tracks[video]
        val hevc = mime(video) == "video/hevc"
        require(hevc || mime(video) == "video/avc")
        val w = format.getInteger(MediaFormat.KEY_WIDTH)
        val h = format.getInteger(MediaFormat.KEY_HEIGHT)
        require(w in 1..8192 && h in 1..8192)
        val rotation = if (format.containsKey(MediaFormat.KEY_ROTATION)) format.getInteger(MediaFormat.KEY_ROTATION) else 0
        val mux = MediaMuxer(output.path, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
        try {
            mux.setOrientationHint(rotation)
            val v = mux.addTrack(MediaFormat.createVideoFormat(mime(video), w, h).apply {
                setByteBuffer("csd-0", format.config("csd-0", hevc))
                if (!hevc) setByteBuffer("csd-1", format.config("csd-1", false))
            })
            source.selectTrack(video)
            val a = if (audio == null) -1 else {
                require(mime(audio) == "audio/mp4a-latm")
                val input = tracks[audio]
                val rate = input.getInteger(MediaFormat.KEY_SAMPLE_RATE)
                val channels = input.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
                // Regenerate AAC-LC AudioSpecificConfig instead of copying vendor data.
                val index = listOf(96000,88200,64000,48000,44100,32000,24000,22050,16000,12000,11025,8000,7350).indexOf(rate)
                val config = requireNotNull(input.getByteBuffer("csd-0"))
                require(channels in 1..2 && index >= 0 && config.remaining() >= 2)
                val asc = (2 shl 11) or (index shl 7) or (channels shl 3)
                require((config.order(java.nio.ByteOrder.BIG_ENDIAN).short.toInt() and 65535) == asc)
                source.selectTrack(audio)
                mux.addTrack(MediaFormat.createAudioFormat(mime(audio),rate,channels).apply {
                    setByteBuffer("csd-0", ByteBuffer.wrap(byteArrayOf((asc shr 8).toByte(),asc.toByte())))
                })
            }
            mux.start()
            val raw = ByteBuffer.allocateDirect(5 * 1024 * 1024)
            val clean = ByteBuffer.allocateDirect(raw.capacity()+65536)
            var scratch = ByteArray(128 * 1024)
            val info = MediaCodec.BufferInfo()
            var bytes = 0L
            var last = -1L
            val origin = source.sampleTime.coerceAtLeast(0L)
            while (source.sampleTrackIndex >= 0) {
                currentCoroutineContext().ensureActive()
                val picture = source.sampleTrackIndex == video
                require(source.sampleSize in 1L..raw.capacity().toLong())
                raw.clear()
                val length = source.readSampleData(raw, 0)
                require(length > 0)
                raw.position(0)
                raw.limit(length)
                val size = if (picture) {
                    if (scratch.size < length) scratch = ByteArray(minOf(raw.capacity(), length * 2))
                    raw.get(scratch, 0, length)
                    NalFilter.clean(scratch, length, clean, hevc, false)
                } else length
                bytes += size
                require(bytes <= LIMIT && source.sampleFlags and MediaExtractor.SAMPLE_FLAG_ENCRYPTED == 0)
                if (size > 0) {
                    val time = (source.sampleTime - origin).coerceAtLeast(0L)
                    if (picture) last = maxOf(last, time)
                    val sync = source.sampleFlags and MediaExtractor.SAMPLE_FLAG_SYNC != 0
                    info.set(0, size, time, if (sync) MediaCodec.BUFFER_FLAG_KEY_FRAME else 0)
                    mux.writeSampleData(if (picture) v else a, if (picture) clean else raw, info)
                }
                if (!source.advance()) break
            }
            require(last >= 0)
            mux.stop()
            return (last / 1_000_000 + 1) to if (rotation % 180 == 0) "${w}x$h" else "${h}x$w"
        } finally { mux.release() }
    } finally { source.release() }
}
