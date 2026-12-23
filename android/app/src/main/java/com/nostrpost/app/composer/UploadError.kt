package com.nostrpost.app.composer

import com.nostrpost.app.media.UploadRejected
import java.io.IOException
import java.io.InterruptedIOException
import java.net.UnknownHostException

// Never surface raw server text, local paths or signed request details.
internal fun uploadErrorMessage(host: String, error: Exception): String = when (error) {
    is UploadRejected -> when (error.status) {
        401, 403 -> "$host doesn’t take files from your account (HTTP ${error.status}). You can choose another server in Settings."
        413 -> "This file is too big for $host (HTTP 413). Choose Efficient, or a smaller file."
        429 -> "$host is busy (HTTP 429). Wait a moment, then retry."
        else -> "$host couldn’t take the file (HTTP ${error.status}). Nothing was posted."
    }
    is UnknownHostException -> "$host can’t be reached. Check your connection, or the server in Settings."
    is InterruptedIOException -> "The upload to $host timed out. Nothing was posted, but the file may already be public."
    is IOException -> "The connection to $host broke off. Nothing was posted, but the file may already be public."
    else -> "$host’s answer doesn’t match your file, so Nostr Shot couldn’t verify it. Nothing was posted, but the file may already be public."
}
