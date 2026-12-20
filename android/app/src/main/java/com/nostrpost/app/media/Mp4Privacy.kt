package com.nostrpost.app.media

import java.io.File
import java.io.RandomAccessFile

// Only run on our own muxer's output. Leave offsets and encoded samples intact.
// The system writer can introduce fresh creation times and OS/version tags.
internal fun scrubMuxerMetadata(file: File) {
    RandomAccessFile(file, "rw").use { output ->
        fun boxes(end: Long, depth: Int) {
            require(depth < 6)
            while (output.filePointer < end) {
                val start = output.filePointer
                require(end - start >= 8)
                val shortSize = output.readInt().toLong() and 0xffffffffL
                val type = ByteArray(4).also { output.readFully(it) }.toString(Charsets.ISO_8859_1)
                val size = when (shortSize) {
                    0L -> end - start
                    1L -> output.readLong()
                    else -> shortSize
                }
                require(size in (output.filePointer - start)..(end - start))
                val next = start + size
                when (type) {
                    "moov", "trak", "mdia", "minf", "stbl" -> boxes(next, depth + 1)
                    "mvhd", "tkhd", "mdhd" -> {
                        val version = output.readUnsignedByte()
                        require(version == 0 || version == 1)
                        val length = if (version == 0) 8 else 16
                        require(next - output.filePointer >= 3 + length)
                        output.skipBytes(3)
                        output.write(ByteArray(length))
                    }
                    "udta", "meta", "uuid" -> {
                        val data = output.filePointer
                        output.seek(start + 4)
                        output.writeBytes("free")
                        output.seek(data)
                        val zeros = ByteArray(4096)
                        while (output.filePointer < next)
                            output.write(zeros, 0, minOf(4096L, next - output.filePointer).toInt())
                    }
                }
                output.seek(next)
            }
        }
        boxes(output.length(), 0)
    }
}
