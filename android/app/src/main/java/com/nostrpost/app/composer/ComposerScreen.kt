package com.nostrpost.app.composer

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.layout.boundsInRoot
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.input.TextFieldValue
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.min
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import com.nostrpost.app.R
import com.nostrpost.app.media.MediaQuality
import com.nostrpost.app.nostr.Bech32
import com.nostrpost.app.ui.*
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

@Composable
fun ComposerScreen(
    state: ComposerState,
    onContentChange: (String) -> Unit,
    onPublish: () -> Unit,
    onSettingsClick: () -> Unit,
    onRetry: () -> Unit = onPublish,
    onBackup: () -> Unit = {},
    onDismissError: () -> Unit = {},
    onOpenSettingsFromError: () -> Unit = onSettingsClick,
    onDone: () -> Unit = {},
    onMedia: (String?) -> Unit = {},
    onQuality: (MediaQuality) -> Unit = {},
    onRemoveMedia: () -> Unit = {},
    onRemoveKey: () -> Unit = {},
    onCancelUpload: () -> Unit = {}
) {
    // The shot leaves from the middle of the Publish button, and comes back to it if nobody took the note.
    var muzzle by remember { mutableStateOf(Offset.Zero) }
    val isShooting = state.isPublishing || state.showSuccess
    var isClosing by remember { mutableStateOf(false) }
    LaunchedEffect(isShooting) { if (isShooting) isClosing = true }
    // Drawing the lights takes a few frames, so it happens while there is time.
    LaunchedEffect(state.relays.size) { withContext(Dispatchers.Default) { ShotArt.of(state.relays.size) } }

    Box(Modifier.fillMaxSize().page(), contentAlignment = Alignment.TopCenter) {
        Editor(state, onContentChange, onPublish, onSettingsClick, onRetry, onBackup, onDismissError,
            onOpenSettingsFromError, onMedia, onQuality, onRemoveMedia, onRemoveKey) { muzzle = it }
        if (isShooting || isClosing) {
            val done by rememberUpdatedState(onDone)
            val cancel by rememberUpdatedState(onCancelUpload)
            NightBars()
            AndroidView(modifier = Modifier.fillMaxSize(),
                factory = { ShotScene(it, isCard = false, onDone = { done() }, onCancelUpload = { cancel() },
                    onClosed = { isClosing = false }) },
                update = { it.render(state, muzzle.x, muzzle.y) })
        }
    }
}

@Composable
private fun Editor(
    state: ComposerState,
    onContentChange: (String) -> Unit,
    onPublish: () -> Unit,
    onSettings: () -> Unit,
    onRetry: () -> Unit,
    onBackup: () -> Unit,
    onDismissError: () -> Unit,
    onOpenSettingsFromError: () -> Unit,
    onMedia: (String?) -> Unit,
    onQuality: (MediaQuality) -> Unit,
    onRemoveMedia: () -> Unit,
    onRemoveKey: () -> Unit,
    onButtonPlaced: (Offset) -> Unit
) {
    val colors = MaterialTheme.colorScheme
    val focus = remember { FocusRequester() }
    val label = stringResource(R.string.public_note)
    BoxWithConstraints(Modifier.widthIn(max = 720.dp).fillMaxSize().safeDrawingPadding()) {
        val compact = maxHeight < 250.dp
        val isWide = maxWidth >= 374.dp
        val attached = state.media != null || state.preparing
        val hasProblem = state.errorMessage != null
        // The photo and the text share what the rest of the page leaves over. Without enough of it they sit side by side.
        val room = (maxHeight - 176.dp - when {
            !hasProblem -> 0.dp
            state.hasRemedy -> 128.dp
            else -> 84.dp
        }) / 2
        val isSmall = compact || room < 100.dp
        val isBusy = state.isPublishing || state.showSuccess
        // The page keeps the note until the night has covered it.
        var sent by remember { mutableStateOf("") }
        LaunchedEffect(state.isPublishing) { if (state.isPublishing) sent = state.content }
        val content = if (state.showSuccess) sent else state.content
        val isLoaded = content.isNotBlank() || state.media != null
        LaunchedEffect(Unit) { if (!attached) focus.requestFocus() }
        Column(Modifier.fillMaxSize().padding(horizontal = 12.dp)) {
            if (!compact) Header(state.pubkey, !isBusy, onSettings)
            // Keep selection and IME composition on normal edits. Only reset the caret
            // for external changes (restored draft, incoming share, new note).
            var field by remember { mutableStateOf(TextFieldValue()) }
            val value = if (field.text == content) field else TextFieldValue(content, TextRange(content.length))
            val style = MaterialTheme.typography.bodyLarge.copy(fontSize = 24.sp, lineHeight = 34.sp,
                letterSpacing = (-.2).sp, color = colors.onSurface)
            // Only this part gives way, so the Publish button is always whole.
            Column(Modifier.weight(1f)) {
                val margin = if (compact || (isSmall && (hasProblem || attached))) 4.dp else 16.dp
                Row(Modifier.weight(1f)) {
                    BasicTextField(
                        value = value,
                        onValueChange = {
                            field = it
                            if (it.text != content) onContentChange(it.text)
                        },
                        modifier = Modifier.weight(1f).fillMaxHeight().padding(horizontal = 12.dp, vertical = margin)
                            .graphicsLayer().focusRequester(focus).semantics { contentDescription = label },
                        readOnly = isBusy, // which also keeps the keyboard away from the scene
                        textStyle = style,
                        keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Sentences),
                        cursorBrush = SolidColor(colors.primary),
                        decorationBox = { inner ->
                            Box(Modifier.fillMaxSize()) {
                                if (content.isEmpty()) Text(
                                    stringResource(if (attached) R.string.shot_caption else R.string.composer_hint),
                                    style = style, color = colors.onSurfaceVariant.copy(alpha = .72f))
                                inner()
                            }
                        }
                    )
                    if (attached && isSmall) SmallMedia(state, !isBusy, onRemoveMedia,
                        Modifier.padding(top = margin / 2, end = 12.dp, bottom = 4.dp))
                }
                if (attached && !isSmall) MediaPreview(state, min(room, 320.dp), !isBusy, onRemoveMedia)
                if (state.errorMessage != null) Problem(state, state.errorMessage, onBackup, onDismissError,
                    onOpenSettingsFromError, onRemoveKey,
                    // A long message scrolls before it takes the last line of the note.
                    Modifier.heightIn(max = min(156.dp, this@BoxWithConstraints.maxHeight - if (compact) 116.dp else 176.dp)))
            }

            val destinations = pluralStringResource(R.plurals.public_relays, state.relays.size, state.relays.size)
            if (!compact && !(isSmall && hasProblem)) Row(Modifier.padding(top = 4.dp).clip(CircleShape)
                .clickable(enabled = !isBusy, onClick = onSettings)
                .padding(horizontal = 12.dp, vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                // The lights come out as soon as there is something to shoot.
                Lights(List(state.relays.size) { 1f }, Modifier.size(24.dp), isOut = isLoaded, isSmall = true)
                Spacer(Modifier.width(9.dp))
                val server = state.uploadServer ?: state.blossom
                Text(when {
                    !attached -> destinations
                    server == null -> stringResource(R.string.blossom_missing)
                    else -> stringResource(R.string.public_with_media, destinations, server.destination)
                }, style = MaterialTheme.typography.labelLarge, color = colors.onSurfaceVariant)
            }
            Row(Modifier.fillMaxWidth().padding(top = 2.dp, bottom = if (compact) 2.dp else 12.dp),
                verticalAlignment = Alignment.CenterVertically) {
                if (attached) MediaChoice(state, !isBusy, onQuality, Modifier.weight(1f))
                else {
                    MediaTools(!isBusy, onMedia)
                    Spacer(Modifier.weight(1f))
                }
                if (compact && isWide) SettingsButton(!isBusy, onSettings)
                val retry = hasProblem && state.errorAction == ComposerErrorAction.RETRY
                val view = LocalView.current
                ShotButton(
                    onClick = {
                        view.shotHaptic()
                        if (retry) onRetry() else onPublish()
                    },
                    enabled = isLoaded && !isBusy && !state.preparing,
                    modifier = Modifier.onGloballyPositioned { onButtonPlaced(it.boundsInRoot().center) }
                ) {
                    Text(stringResource(when {
                        isBusy -> R.string.action_publishing
                        retry -> R.string.action_retry
                        else -> R.string.action_publish
                    }), fontSize = 17.sp, fontWeight = FontWeight.SemiBold)
                    if (!isBusy && this@BoxWithConstraints.maxWidth >= 340.dp) {
                        Spacer(Modifier.width(8.dp))
                        Icon(painterResource(R.drawable.ic_shot), null, Modifier.size(19.dp))
                    }
                }
            }
        }
    }
}

@Composable
private fun Header(pubkey: String?, enabled: Boolean, onSettings: () -> Unit) {
    val npub = remember(pubkey) { pubkey?.let { runCatching { Bech32.toNpub(it) }.getOrNull() } }
    Row(Modifier.fillMaxWidth().padding(top = 6.dp), verticalAlignment = Alignment.CenterVertically) {
        Row(Modifier.weight(1f).padding(start = 12.dp), verticalAlignment = Alignment.CenterVertically) {
            if (npub != null) {
                KeyDisc(npub, Modifier.size(28.dp))
                Text(shortKey(npub), Modifier.padding(start = 10.dp), maxLines = 1, overflow = TextOverflow.Ellipsis,
                    style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
        }
        SettingsButton(enabled, onSettings)
    }
}

/** Enough of a public name to recognize it. */
internal fun shortKey(npub: String) = npub.take(10) + "…" + npub.takeLast(5)

@Composable
private fun SettingsButton(enabled: Boolean, onClick: () -> Unit) {
    IconButton(onClick = onClick, enabled = enabled, modifier = Modifier.size(48.dp)) {
        Icon(painterResource(R.drawable.ic_settings), stringResource(R.string.action_settings))
    }
}

@Composable
private fun Problem(
    state: ComposerState, message: String, onBackup: () -> Unit, onDismiss: () -> Unit,
    onSettings: () -> Unit, onRemoveKey: () -> Unit, modifier: Modifier
) {
    val colors = MaterialTheme.colorScheme
    Surface(color = colors.errorContainer, contentColor = colors.onErrorContainer, shape = RoundedCornerShape(22.dp),
        modifier = modifier.fillMaxWidth().padding(vertical = 4.dp)
            .semantics { liveRegion = LiveRegionMode.Polite }) {
        Row {
            Column(Modifier.weight(1f).verticalScroll(rememberScrollState()).padding(start = 18.dp)) {
                Text(message, Modifier.padding(vertical = 14.dp), style = MaterialTheme.typography.bodyMedium)
                if (state.hasRemedy) TextButton(when {
                    state.canUseBackup -> onBackup
                    state.errorAction == ComposerErrorAction.REMOVE_KEY -> onRemoveKey
                    else -> onSettings
                }, Modifier.offset(x = (-12).dp, y = (-8).dp), colors = ButtonDefaults.textButtonColors(contentColor = colors.onErrorContainer)) {
                    Text(stringResource(when {
                        state.canUseBackup -> R.string.blossom_backup_action
                        state.errorAction == ComposerErrorAction.REMOVE_KEY -> R.string.remove_key
                        else -> R.string.action_settings
                    }))
                }
            }
            IconButton(onDismiss, Modifier.size(48.dp)) {
                Icon(painterResource(R.drawable.quick_close), stringResource(R.string.action_dismiss), Modifier.size(20.dp))
            }
        }
    }
}

/** Whether the problem comes with a button that solves it. */
private val ComposerState.hasRemedy
    get() = canUseBackup || errorAction == ComposerErrorAction.OPEN_SETTINGS || errorAction == ComposerErrorAction.REMOVE_KEY
