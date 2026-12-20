package com.nostrpost.app.composer

import android.text.format.Formatter
import android.widget.MediaController
import android.widget.VideoView
import androidx.compose.foundation.Image
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.compose.ui.window.Dialog
import com.nostrpost.app.R
import com.nostrpost.app.ui.glass
import com.nostrpost.app.widget.PHOTO
import com.nostrpost.app.widget.VIDEO

@Composable
internal fun MediaTools(enabled: Boolean, launch: (String?) -> Unit) {
    Row(verticalAlignment = Alignment.CenterVertically) {
        IconButton(onClick = { launch(null) }, enabled = enabled) {
            Icon(painterResource(R.drawable.ic_gallery), stringResource(R.string.shot_gallery))
        }
        IconButton(onClick = { launch(PHOTO) }, enabled = enabled) {
            Icon(painterResource(R.drawable.ic_photo), stringResource(R.string.shot_photo))
        }
        IconButton(onClick = { launch(VIDEO) }, enabled = enabled) {
            Icon(painterResource(R.drawable.ic_video), stringResource(R.string.shot_video))
        }
    }
}

@Composable
internal fun MediaStrip(state: ComposerState, compact: Boolean, onQuality: (com.nostrpost.app.media.MediaQuality) -> Unit, remove: () -> Unit) {
    val item = state.media
    val colors = MaterialTheme.colorScheme
    val edge = if (compact) 44.dp else 76.dp
    Row(Modifier.fillMaxWidth().glass(RoundedCornerShape(22.dp)).padding(6.dp),
        verticalAlignment = Alignment.CenterVertically) {
        if (item == null || state.preparing) {
            CircularProgressIndicator(Modifier.padding(12.dp).size(24.dp), strokeWidth = 2.dp)
            Column(Modifier.weight(1f)) {
                state.pendingQuality?.let { QualityPicker(it, onQuality) }
                Text(stringResource(R.string.shot_cleaning), style = MaterialTheme.typography.bodySmall)
            }
        } else {
            var expanded by remember(item) { mutableStateOf(false) }
            val bitmap = remember(item) { item.preview.asImageBitmap() }
            Box(Modifier.size(edge).clip(RoundedCornerShape(16.dp)).clickable { expanded = true }) {
                Image(bitmap, stringResource(R.string.shot_preview), Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
                if (item.seconds > 0) Surface(Modifier.align(Alignment.BottomCenter),
                    color = Color.Black.copy(alpha = .7f)) {
                    Text(" ▶ " + android.text.format.DateUtils.formatElapsedTime(item.seconds) + " ",
                        style = MaterialTheme.typography.labelSmall, color = Color.White)
                }
            }
            if (expanded) Dialog(onDismissRequest = { expanded = false }) {
                Column(horizontalAlignment = Alignment.CenterHorizontally) {
                    if (item.seconds == 0L) Image(bitmap, null, Modifier.fillMaxWidth().weight(1f))
                    else AndroidView(factory = { context ->
                        VideoView(context).apply {
                            setMediaController(MediaController(context))
                            setVideoPath(item.file.path)
                            setOnPreparedListener { start() }
                        }
                    }, modifier = Modifier.fillMaxWidth().weight(1f), onRelease = { it.stopPlayback() })
                    Button(onClick = { expanded = false }) { Text(stringResource(R.string.action_dismiss)) }
                }
            }
            Column(Modifier.weight(1f).padding(horizontal = 10.dp)) {
                val percent = state.uploadPercent
                val size = Formatter.formatShortFileSize(LocalContext.current, item.size)
                when {
                    percent != null -> Text(stringResource(R.string.shot_progress, percent))
                    state.uploaded -> Text(stringResource(R.string.shot_uploaded))
                    else -> {
                        QualityPicker(item.quality, onQuality, size, !state.isPublishing, item.seconds > 0)
                        if (item.compressionSkipped) Text(stringResource(R.string.quality_fallback),
                            style = MaterialTheme.typography.bodySmall, color = colors.error)
                    }
                }
                val server = state.uploadServer ?: state.blossom
                Text(if (server == null) stringResource(R.string.blossom_missing)
                    else stringResource(R.string.shot_public, server.destination),
                    style = MaterialTheme.typography.bodySmall,
                    color = colors.onSurfaceVariant)
                if (percent != null) LinearProgressIndicator(progress = { percent / 100f })
            }
        }
        IconButton(onClick = remove, enabled = !state.isPublishing) {
            Icon(painterResource(R.drawable.quick_close), stringResource(R.string.action_remove))
        }
    }
}
