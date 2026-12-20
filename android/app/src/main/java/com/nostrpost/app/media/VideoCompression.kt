package com.nostrpost.app.media

import android.content.Context
import android.media.MediaExtractor
import android.media.MediaFormat
import android.net.Uri
import androidx.annotation.OptIn
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.common.util.UnstableApi
import androidx.media3.effect.Presentation
import androidx.media3.transformer.*
import java.io.File
import kotlinx.coroutines.*

internal data class VideoInput(val width: Int, val height: Int, val bytes: Long, val bitrate: Long)

internal fun videoInput(context: Context, uri: Uri): VideoInput {
    val bytes = context.contentResolver.openAssetFileDescriptor(uri, "r")?.use { it.length } ?: -1L
    val source = MediaExtractor()
    try {
        source.setDataSource(context, uri, null)
        val track = (0 until source.trackCount).map { source.getTrackFormat(it) }
            .first { it.getString(MediaFormat.KEY_MIME)?.startsWith("video/") == true }
        val duration = if (track.containsKey(MediaFormat.KEY_DURATION)) track.getLong(MediaFormat.KEY_DURATION) else 0
        val rate = when {
            track.containsKey(MediaFormat.KEY_BIT_RATE) && track.getInteger(MediaFormat.KEY_BIT_RATE) > 0 ->
                track.getInteger(MediaFormat.KEY_BIT_RATE).toLong()
            duration > 0 && bytes > 0 -> (bytes * 8e6 / duration).toLong()
            else -> 0L
        }
        val w = track.getInteger(MediaFormat.KEY_WIDTH)
        val h = track.getInteger(MediaFormat.KEY_HEIGHT)
        val rotated = track.containsKey(MediaFormat.KEY_ROTATION) && track.getInteger(MediaFormat.KEY_ROTATION) % 180 != 0
        return VideoInput(if (rotated) h else w, if (rotated) w else h, bytes, rate)
    } finally { source.release() }
}

// Media3 owns the codec pipeline. All control calls including cancellation must run on its
// application looper. The intermediate output is never eligible for upload.
@OptIn(UnstableApi::class)
internal suspend fun compressVideo(context: Context, uri: Uri, input: VideoInput, plan: VideoPlan, file: File) =
    withContext(Dispatchers.Main.immediate) {
        val done = CompletableDeferred<Unit>()
        val encoder = DefaultEncoderFactory.Builder(context)
            .setVideoEncoderSelector { mime ->
                EncoderSelector.DEFAULT.selectEncoderInfos(mime).also { list ->
                    check(list.isNotEmpty() && EncoderUtil.isHardwareAccelerated(list.first(), mime))
                }
            }
            .setRequestedVideoEncoderSettings(VideoEncoderSettings.Builder().setBitrate(plan.bitrate).build())
            .build()
        val transformer = Transformer.Builder(context)
            .setUsePlatformDiagnostics(false)
            .setVideoMimeType(MimeTypes.VIDEO_H264)
            .setEncoderFactory(encoder)
            .addListener(object : Transformer.Listener {
                override fun onCompleted(composition: Composition, exportResult: ExportResult) {
                    done.complete(Unit)
                }
                override fun onError(composition: Composition, exportResult: ExportResult, exportException: ExportException) {
                    done.completeExceptionally(exportException)
                }
            }).build()
        val portrait = input.height > input.width
        val w = if (portrait) plan.shortEdge else plan.longEdge
        val h = if (portrait) plan.longEdge else plan.shortEdge
        val item = EditedMediaItem.Builder(MediaItem.fromUri(uri))
        if (input.width > w || input.height > h) {
            val scale = minOf(w.toDouble() / input.width, h.toDouble() / input.height)
            val target = maxOf(2, (input.height * scale).toInt() and -2)
            item.setEffects(Effects(emptyList(), listOf(Presentation.createForHeight(target))))
        }
        try {
            transformer.start(item.build(), file.path)
            while (withTimeoutOrNull(500) { done.await() } == null) {
                val size = withContext(Dispatchers.IO) { file.length() }
                check(size <= LIMIT && (input.bytes <= 0 || size < input.bytes)) {
                    "Export would exceed the file budget"
                }
            }
        } finally {
            if (!done.isCompleted) transformer.cancel()
        }
    }
