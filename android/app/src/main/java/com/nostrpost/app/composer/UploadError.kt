package com.nostrpost.app.composer

import com.nostrpost.app.media.UploadRejected
import java.io.IOException
import java.io.InterruptedIOException
import java.net.UnknownHostException

// Never surface raw server text, local paths or signed request details.
internal fun uploadErrorMessage(host: String, error: Exception): String = when (error) {
    is UploadRejected -> when (error.status) {
        401, 403 -> "$host refused upload authorization (HTTP ${error.status}). Check your account or server."
        413 -> "$host rejected the file size (HTTP 413). Try Efficient quality or a smaller file."
        429 -> "$host is limiting uploads (HTTP 429). Try again later."
        else -> "$host returned HTTP ${error.status}. The note was not sent."
    }
    is UnknownHostException -> "Could not reach $host. Check the server address and your connection."
    is InterruptedIOException -> "Upload to $host timed out. The file may already be public."
    is IOException -> "Connection to $host failed. The file may already be public."
    else -> "Could not verify the file details returned by $host. The file may already be public."
}
