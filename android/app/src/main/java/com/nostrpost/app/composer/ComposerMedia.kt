package com.nostrpost.app.composer

import android.text.format.DateUtils
import android.text.format.Formatter
import android.widget.MediaController
import android.widget.VideoView
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.spring
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.TransformOrigin
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.compose.ui.window.DialogWindowProvider
import androidx.core.view.WindowCompat
import com.nostrpost.app.R
import com.nostrpost.app.media.Attachment
import com.nostrpost.app.media.MediaQuality
import com.nostrpost.app.widget.PHOTO
import com.nostrpost.app.widget.VIDEO

@Composable
internal fun MediaTools(enabled: Boolean, launch: (String?) -> Unit) {
    Row(verticalAlignment = Alignment.CenterVertically) {
        IconButton(onClick = { launch(null) }, enabled = enabled, modifier = Modifier.size(48.dp)) {
            Icon(painterResource(R.drawable.ic_gallery), stringResource(R.string.shot_gallery))
        }
        IconButton(onClick = { launch(PHOTO) }, enabled = enabled, modifier = Modifier.size(48.dp)) {
            Icon(painterResource(R.drawable.ic_photo), stringResource(R.string.shot_photo))
        }
        IconButton(onClick = { launch(VIDEO) }, enabled = enabled, modifier = Modifier.size(48.dp)) {
            Icon(painterResource(R.drawable.ic_video), stringResource(R.string.shot_video))
        }
    }
}

/** The photo or video as it will be sent, at most [height] tall. */
@Composable
internal fun MediaPreview(state: ComposerState, height: Dp, enabled: Boolean, onRemove: () -> Unit) {
    val item = state.media
    val colors = MaterialTheme.colorScheme
    Column(Modifier.padding(start = 12.dp, end = 12.dp, bottom = 6.dp)) {
        if (item == null) Row(
            Modifier.fillMaxWidth().background(colors.primary.copy(alpha = .07f), RoundedCornerShape(22.dp)).padding(start = 18.dp, end = 4.dp),
            verticalAlignment = Alignment.CenterVertically) {
            CircularProgressIndicator(Modifier.size(20.dp), strokeWidth = 2.dp)
            Text(stringResource(R.string.shot_cleaning), Modifier.weight(1f).padding(horizontal = 14.dp),
                style = MaterialTheme.typography.bodyMedium, color = colors.onSurfaceVariant)
            RemoveButton(enabled, onRemove)
        } else {
            // It settles into its place once. Another quality only replaces the picture.
            val arrival = remember { Animatable(0f) }
            LaunchedEffect(Unit) { arrival.animateTo(1f, spring(.72f, 420f)) }
            Box(Modifier.graphicsLayer {
                val shown = arrival.value
                alpha = shown.coerceIn(0f, 1f)
                scaleX = .9f + .1f * shown
                scaleY = scaleX
                transformOrigin = TransformOrigin(0f, 1f)
            }) {
                Picture(item, Modifier.heightIn(max = height)
                    .aspectRatio(item.shape(), matchHeightConstraintsFirst = true), RoundedCornerShape(22.dp), state.preparing)
                RemoveButton(enabled, onRemove, Modifier.align(Alignment.TopEnd), isOnPicture = true)
            }
            if (item.compressionSkipped) Text(stringResource(R.string.quality_fallback), Modifier.padding(top = 6.dp),
                style = MaterialTheme.typography.bodySmall, color = colors.onSurfaceVariant)
        }
    }
}

/** The same on a page without space for [MediaPreview]. */
@Composable
internal fun SmallMedia(state: ComposerState, enabled: Boolean, onRemove: () -> Unit, modifier: Modifier = Modifier) {
    val item = state.media
    val shape = RoundedCornerShape(18.dp)
    Box(modifier.heightIn(max = 88.dp).aspectRatio(1f, matchHeightConstraintsFirst = true)) {
        if (item == null) Box(Modifier.fillMaxSize().background(MaterialTheme.colorScheme.primary.copy(alpha = .07f), shape),
            contentAlignment = Alignment.Center) { CircularProgressIndicator(Modifier.size(20.dp), strokeWidth = 2.dp) }
        else Picture(item, Modifier.fillMaxSize(), shape, state.preparing)
        RemoveButton(enabled, onRemove, Modifier.align(Alignment.TopEnd), isOnPicture = true)
    }
}

/** What can be decided about the attachment. */
@Composable
internal fun MediaChoice(state: ComposerState, enabled: Boolean, onQuality: (MediaQuality) -> Unit, modifier: Modifier = Modifier) {
    val item = state.media
    Row(modifier.padding(start = 12.dp, end = 4.dp), verticalAlignment = Alignment.CenterVertically) {
        val quality = state.pendingQuality ?: item?.quality
        if (item != null && state.uploaded) Text(stringResource(R.string.shot_uploaded), Modifier.weight(1f, fill = false),
            style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.onSurfaceVariant)
        else if (quality != null) Box(Modifier.weight(1f, fill = false)) {
            QualityPicker(quality, onQuality, item?.takeIf { !state.preparing }?.let {
                Formatter.formatShortFileSize(LocalContext.current, it.size)
            }, enabled, item?.let { it.seconds > 0 })
        }
    }
}

/** Neither a tower nor a thread. The whole picture opens with a tap. */
private fun Attachment.shape() = (preview.width.toFloat() / preview.height).coerceIn(.55f, 2.4f)

@Composable
private fun Picture(item: Attachment, modifier: Modifier, shape: Shape, isChanging: Boolean) {
    var isOpen by remember(item) { mutableStateOf(false) }
    val bitmap = remember(item) { item.preview.asImageBitmap() }
    Box(modifier.clip(shape).clickable { isOpen = true }) {
        Image(bitmap, stringResource(R.string.shot_preview), Modifier.fillMaxSize(), contentScale = ContentScale.Crop)
        if (item.seconds > 0) Text("▶ " + DateUtils.formatElapsedTime(item.seconds),
            Modifier.align(Alignment.BottomStart).padding(6.dp).background(shade, CircleShape).padding(horizontal = 9.dp, vertical = 3.dp),
            style = MaterialTheme.typography.labelSmall, color = Color.White)
        if (isChanging) Box(Modifier.matchParentSize().background(shade), contentAlignment = Alignment.Center) {
            CircularProgressIndicator(Modifier.size(24.dp), color = Color.White, strokeWidth = 2.dp)
        }
    }
    if (isOpen) Dialog({ isOpen = false }, DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false)) {
        val window = (LocalView.current.parent as? DialogWindowProvider)?.window
        SideEffect {
            if (window != null) WindowCompat.getInsetsController(window, window.decorView).isAppearanceLightStatusBars = false
        }
        Box(Modifier.fillMaxSize().background(Color.Black).clickable { isOpen = false }, contentAlignment = Alignment.Center) {
            if (item.seconds == 0L) Image(bitmap, null, Modifier.fillMaxSize())
            else AndroidView(factory = { context ->
                VideoView(context).apply {
                    setMediaController(MediaController(context))
                    setVideoPath(item.file.path)
                    setOnPreparedListener { start() }
                }
            }, onRelease = { it.stopPlayback() })
            IconButton(onClick = { isOpen = false }, modifier = Modifier.align(Alignment.TopEnd).safeDrawingPadding().padding(8.dp)) {
                Icon(painterResource(R.drawable.quick_close), stringResource(R.string.action_done), tint = Color.White)
            }
        }
    }
}

/** Dark enough for white signs on any picture. */
private val shade = Color.Black.copy(alpha = .52f)

@Composable
private fun RemoveButton(enabled: Boolean, onClick: () -> Unit, modifier: Modifier = Modifier, isOnPicture: Boolean = false) {
    IconButton(onClick = onClick, enabled = enabled, modifier = modifier.size(48.dp)) {
        Icon(painterResource(R.drawable.quick_close), stringResource(R.string.action_remove),
            if (isOnPicture) Modifier.size(30.dp).background(shade, CircleShape).padding(6.dp) else Modifier.size(22.dp),
            tint = if (isOnPicture) Color.White else LocalContentColor.current)
    }
}
