package com.nostrpost.app.composer

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Intent
import android.net.Uri
import android.view.HapticFeedbackConstants
import android.widget.Toast
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.platform.LocalAccessibilityManager
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.semantics.*
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.input.TextFieldValue
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.nostrpost.app.R
import com.nostrpost.app.ui.*
import com.nostrpost.app.nostr.Bech32
import kotlinx.coroutines.delay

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
    onQuality: (com.nostrpost.app.media.MediaQuality) -> Unit = {},
    onRemoveMedia: () -> Unit = {}
) {
    val colors = MaterialTheme.colorScheme
    val view = LocalView.current
    val focus = remember { FocusRequester() }
    val npub = remember(state.pubkey) {
        state.pubkey?.let { runCatching { Bech32.toNpub(it) }.getOrNull() }
    }
    val label = stringResource(R.string.public_note)
    BoxWithConstraints(Modifier.widthIn(max = 720.dp).fillMaxSize().imePadding().ambientLight().safeDrawingPadding()) {
        val compact = maxHeight < 250.dp
        if (state.showSuccess && state.publishedNote != null) {
            Published(state.publishedNote, state.saved, state.errorMessage != null, onDone)
            return@BoxWithConstraints
        }
        val attached = state.media != null || state.preparing
        LaunchedEffect(Unit) { if (!attached) focus.requestFocus() }
        Column(Modifier.fillMaxSize().padding(horizontal = 14.dp)) {
            if (!compact) {
                NoteHeader(npub, label, !state.isPublishing, onSettingsClick)
            }
            // Keep selection and IME composition on normal edits. Only reset the caret
            // for external changes (restored draft, incoming share, new note).
            var field by remember { mutableStateOf(TextFieldValue()) }
            val value = if (field.text == state.content) field
                else TextFieldValue(state.content, TextRange(state.content.length))
            val style = MaterialTheme.typography.bodyLarge.copy(fontSize = 22.sp,
                lineHeight = 32.sp, letterSpacing = 0.sp, color = colors.onSurface)
            BasicTextField(
                value = value,
                onValueChange = {
                    field = it
                    if (it.text != state.content) onContentChange(it.text)
                },
                modifier = Modifier.weight(1f).fillMaxWidth().padding(horizontal = 9.dp, vertical = if (compact) 4.dp else 22.dp)
                    .graphicsLayer().focusRequester(focus).semantics { contentDescription = label },
                readOnly = state.isPublishing,
                textStyle = style,
                keyboardOptions = KeyboardOptions(capitalization = KeyboardCapitalization.Sentences),
                cursorBrush = SolidColor(colors.primary),
                decorationBox = { inner ->
                    Box(Modifier.fillMaxSize()) {
                        if (state.content.isEmpty()) Text(stringResource(if (attached) R.string.shot_caption else R.string.composer_hint),
                            style = style, color = colors.onSurfaceVariant)
                        inner()
                    }
                }
            )
            if (attached) MediaStrip(state, compact, onQuality, onRemoveMedia)
            state.errorMessage?.let { message ->
                Surface(color = colors.errorContainer, shape = MaterialTheme.shapes.medium,
                    modifier = Modifier.fillMaxWidth().heightIn(max = 156.dp).semantics { liveRegion = LiveRegionMode.Polite }) {
                    Column(Modifier.verticalScroll(rememberScrollState()).padding(horizontal = 14.dp, vertical = 6.dp)) {
                        Text(message, style = MaterialTheme.typography.bodyMedium)
                        if (state.canUseBackup) {
                            TextButton(onClick = onBackup) { Text(stringResource(R.string.blossom_backup_action)) }
                        }
                        Row {
                            if (state.errorAction == ComposerErrorAction.OPEN_SETTINGS) {
                                TextButton(onClick = onOpenSettingsFromError) { Text(stringResource(R.string.action_settings)) }
                            }
                            TextButton(onClick = onDismissError) { Text(stringResource(R.string.action_dismiss)) }
                        }
                    }
                }
            }
            val destinations = pluralStringResource(R.plurals.public_relays, state.relays.size, state.relays.size)
            if (!compact && !attached) Row(Modifier.fillMaxWidth().padding(horizontal = 8.dp, vertical = 6.dp),
                verticalAlignment = Alignment.CenterVertically) {
                Icon(painterResource(R.drawable.ic_globe), null, Modifier.size(16.dp), tint = colors.primary)
                Spacer(Modifier.width(6.dp))
                Text(destinations, style = MaterialTheme.typography.labelLarge)
                Spacer(Modifier.weight(1f))
                if (state.content.isNotEmpty()) {
                    val status = stringResource(when {
                        state.saved -> R.string.draft_saved
                        state.errorMessage != null -> R.string.draft_unsaved
                        else -> R.string.draft_saving
                    })
                    Text(stringResource(R.string.draft_info, status, state.content.codePointCount(0, state.content.length)),
                        style = MaterialTheme.typography.bodySmall, color = colors.onSurfaceVariant,
                        maxLines = 1, overflow = TextOverflow.Ellipsis)
                }
            }
            Row(Modifier.fillMaxWidth().padding(vertical = if (compact) 2.dp else 8.dp)
                .glass().padding(horizontal = 5.dp, vertical = 5.dp),
                verticalAlignment = Alignment.CenterVertically) {
                if (!attached) {
                    MediaTools(!state.isPublishing, onMedia)
                    Spacer(Modifier.weight(1f))
                } else Text(destinations, Modifier.padding(start = 12.dp).weight(1f),
                    style = MaterialTheme.typography.labelMedium)
                if (compact && this@BoxWithConstraints.maxWidth >= 374.dp) IconButton(onClick = onSettingsClick, enabled = !state.isPublishing) {
                    Icon(painterResource(R.drawable.ic_settings), stringResource(R.string.cd_settings))
                }
                val retry = state.errorMessage != null && state.errorAction == ComposerErrorAction.RETRY
                GlassAction(
                    onClick = {
                        view.performHapticFeedback(HapticFeedbackConstants.KEYBOARD_TAP)
                        if (retry) onRetry() else onPublish()
                    },
                    enabled = (state.content.isNotBlank() || state.media != null) && !state.isPublishing && !state.preparing,
                    modifier = Modifier.widthIn(min = 124.dp).heightIn(min = 50.dp)
                ) {
                    if (state.isPublishing) {
                        CircularProgressIndicator(Modifier.size(18.dp), color = colors.onSurfaceVariant, strokeWidth = 2.dp)
                        Spacer(Modifier.width(8.dp))
                    }
                    Text(stringResource(when {
                        state.isPublishing -> R.string.action_publishing
                        retry -> R.string.action_retry
                        else -> R.string.action_publish
                    }), fontSize = 16.sp, fontWeight = FontWeight.SemiBold)
                    if (!state.isPublishing && this@BoxWithConstraints.maxWidth >= 340.dp) {
                        Spacer(Modifier.width(7.dp))
                        Icon(painterResource(R.drawable.ic_shot), null, Modifier.size(19.dp))
                    }
                }
            }
        }
    }
}

@Composable
private fun NoteHeader(npub: String?, label: String, enabled: Boolean, onSettings: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    Row(Modifier.fillMaxWidth().padding(top = 10.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.SpaceBetween) {
        Row(Modifier.weight(1f, fill = false).glass().padding(6.dp),
            verticalAlignment = Alignment.CenterVertically) {
            IdentityMark(npub.orEmpty(), Modifier.size(40.dp))
            Column(Modifier.padding(start = 10.dp, end = 14.dp)) {
                Text(label, style = MaterialTheme.typography.titleMedium, fontWeight = FontWeight.SemiBold)
                if (npub != null) Text(npub.take(10) + "…" + npub.takeLast(5),
                    style = MaterialTheme.typography.bodySmall, color = colors.onSurfaceVariant, maxLines = 1)
            }
        }
        IconButton(onClick = onSettings, enabled = enabled, modifier = Modifier.size(50.dp).glass()) {
            Icon(painterResource(R.drawable.ic_settings), stringResource(R.string.cd_settings),
                tint = colors.onSurface)
        }
    }
}

@Composable
private fun Published(note: PublishedNote, saved: Boolean, saveFailed: Boolean, onDone: () -> Unit) {
    val context = LocalContext.current
    val appName = stringResource(R.string.app_name)
    val accessibility = LocalAccessibilityManager.current
    var copied by remember { mutableStateOf(false) }
    LaunchedEffect(note, saved, copied) {
        if (saved) {
            val duration = if (copied) 1000L else 2200L
            delay(accessibility?.calculateRecommendedTimeoutMillis(duration, containsText = true,
                containsControls = true) ?: duration)
            onDone()
        }
    }
    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(20.dp),
        horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center) {
        Box(Modifier.size(76.dp).glass(accent = true), contentAlignment = Alignment.Center) {
            Text("✓", fontSize = 38.sp, color = androidx.compose.ui.graphics.Color.White)
        }
        Spacer(Modifier.height(18.dp))
        Text(stringResource(R.string.status_published), style = MaterialTheme.typography.headlineMedium,
            modifier = Modifier.semantics { liveRegion = LiveRegionMode.Polite })
        Text(stringResource(R.string.published_on, note.relayHost), style = MaterialTheme.typography.bodyMedium,
            color = MaterialTheme.colorScheme.onSurfaceVariant)
        if (saveFailed) Text(stringResource(R.string.failed_clear), color = MaterialTheme.colorScheme.error)
        Spacer(Modifier.height(20.dp))
        GlassAction(onClick = {
            context.getSystemService(ClipboardManager::class.java)?.setPrimaryClip(ClipData.newPlainText(appName, note.url))
            copied = true
        }) { Text(stringResource(if (copied) R.string.copied_link else R.string.action_copy_link)) }
        Row {
            TextButton(onClick = {
                try {
                    context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(note.url)).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                } catch (_: Exception) {
                    Toast.makeText(context, R.string.no_app_for_link, Toast.LENGTH_SHORT).show()
                }
            }) { Text(stringResource(R.string.action_open)) }
            TextButton(onClick = onDone, enabled = saved || saveFailed) {
                Text(stringResource(if (saveFailed) R.string.retry_save else R.string.action_done))
            }
        }
    }
}
