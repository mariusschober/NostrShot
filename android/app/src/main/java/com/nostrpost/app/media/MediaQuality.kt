package com.nostrpost.app.media

import kotlin.math.roundToInt

enum class MediaQuality {
    ORIGINAL, ADAPTIVE, EFFICIENT;

    companion object {
        fun stored(value: String?) = entries.firstOrNull { it.name == value } ?: ADAPTIVE
    }
}

internal data class PhotoPlan(val width: Int, val height: Int, val jpeg: Int)
internal data class VideoPlan(val longEdge: Int, val shortEdge: Int, val bitrate: Int)

internal fun MediaQuality.photo(width: Int, height: Int, graphic: Boolean): PhotoPlan {
    require(width > 0 && height > 0)
    val tall = height.toLong() * 3 > width.toLong() * 4
    val (edge, jpeg) = when (this) {
        MediaQuality.ORIGINAL -> maxOf(width, height) to 95
        MediaQuality.ADAPTIVE -> when {
            graphic -> 2560 to 90
            tall -> 1920 to 82
            else -> 1600 to 82
        }
        MediaQuality.EFFICIENT -> if (graphic) 1600 to 82 else (if (height > width) 1440 else 1280) to 76
    }
    val ratio = minOf(1.0, edge.toDouble() / maxOf(width, height))
    return PhotoPlan(maxOf(1, (width * ratio).roundToInt()), maxOf(1, (height * ratio).roundToInt()), jpeg)
}

// Avoid generation loss and wait time when there is little to save. Keep low-bitrate
// 4K intact too. The dimensions are ceilings for transcoding, never upscale targets.
internal fun MediaQuality.video(bitsPerSecond: Long): VideoPlan? {
    val plan = when (this) {
        MediaQuality.ORIGINAL -> return null
        MediaQuality.ADAPTIVE -> VideoPlan(1920, 1080, 6_000_000)
        MediaQuality.EFFICIENT -> VideoPlan(1280, 720, 2_000_000)
    }
    return plan.takeIf { bitsPerSecond > it.bitrate * 12L / 10 }
}
