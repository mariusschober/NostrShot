package com.nostrpost.app.settings

import android.app.StatusBarManager
import android.appwidget.AppWidgetManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.widget.Toast
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.TextAutoSize
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.nostrpost.app.BuildConfig
import com.nostrpost.app.R
import com.nostrpost.app.composer.QualityPicker
import com.nostrpost.app.composer.shortKey
import com.nostrpost.app.media.BlossomServer
import com.nostrpost.app.media.MediaQuality
import com.nostrpost.app.nostr.Bech32
import com.nostrpost.app.nostr.RelayConfig
import com.nostrpost.app.nostr.RelayHealthStore
import com.nostrpost.app.signing.Nip55
import com.nostrpost.app.tile.QuickPostTileService
import com.nostrpost.app.ui.*
import com.nostrpost.app.widget.QuickPostWidgetReceiver
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

private const val SOURCE = "https://github.com/mariusschober/NostrShot"

@Composable
fun SettingsScreen(
    pubkeyHex: String?,
    signerMode: String?,
    signerPackage: String?,
    protectionLevel: String?,
    relays: List<String>,
    onCopyNpub: (String) -> Unit = {},
    onChangeSigner: () -> Unit,
    onRemoveKey: () -> Unit,
    onAddRelay: (String) -> Unit,
    onRemoveRelay: (String) -> Unit,
    onResetRelays: () -> Unit,
    onBack: () -> Unit,
    defaultQuality: MediaQuality = MediaQuality.ADAPTIVE,
    onQuality: (MediaQuality) -> Unit = {},
    blossom: BlossomServer? = BlossomServer.DEFAULT,
    onSaveBlossom: suspend (BlossomServer) -> Unit = {},
    asks: Boolean = false,
    /** Whether the phone has a screen lock that can confirm a post. */
    canAsk: Boolean = false,
    onAsks: (Boolean) -> Unit = {},
    onBackup: () -> Unit = {}
) {
    val context = LocalContext.current
    val npub = remember(pubkeyHex) { pubkeyHex?.let { runCatching { Bech32.toNpub(it) }.getOrNull() } }
    Column(Modifier.page(isGround = true).scrollPage(), horizontalAlignment = Alignment.CenterHorizontally) {
        Column(Modifier.widthIn(max = 620.dp).padding(horizontal = 16.dp),
            verticalArrangement = Arrangement.spacedBy(26.dp)) {
            Row(Modifier.padding(top = 6.dp), verticalAlignment = Alignment.CenterVertically) {
                BackButton(stringResource(R.string.action_back), onBack, Modifier.offset(x = (-8).dp))
                Text(stringResource(R.string.settings_title), Modifier.semantics { heading() },
                    style = MaterialTheme.typography.headlineMedium, fontWeight = FontWeight.SemiBold)
            }
            You(npub, pubkeyHex, signerMode, signerPackage, protectionLevel, asks, canAsk,
                onCopyNpub, onAsks, onBackup, onRemoveKey, onChangeSigner)
            Relays(relays, onAddRelay, onRemoveRelay, onResetRelays)
            Faster()
            Group(stringResource(R.string.settings_media)) {
                Line(stringResource(R.string.quality_title), stringResource(R.string.quality_hint)) {
                    QualityPicker(defaultQuality, onQuality)
                }
                BlossomSettings(blossom, onSaveBlossom)
            }
            Group(stringResource(R.string.settings_about)) {
                Line(stringResource(R.string.settings_about_version, BuildConfig.VERSION_NAME),
                    stringResource(R.string.settings_about_body))
                Line(stringResource(R.string.settings_source), color = MaterialTheme.colorScheme.primary,
                    onClick = { context.open(Intent(Intent.ACTION_VIEW, Uri.parse(SOURCE))) })
            }
            Spacer(Modifier.height(12.dp))
        }
    }
}

private fun Context.open(intent: Intent) {
    try { startActivity(intent) } catch (_: Exception) {}
}

@Composable
private fun You(
    npub: String?, pubkeyHex: String?, signerMode: String?, signerPackage: String?, protectionLevel: String?,
    asks: Boolean, canAsk: Boolean, onCopyNpub: (String) -> Unit, onAsks: (Boolean) -> Unit,
    onBackup: () -> Unit, onRemoveKey: () -> Unit, onChangeSigner: () -> Unit
) {
    val colors = MaterialTheme.colorScheme
    var isRemoving by remember { mutableStateOf(false) }
    var isChanging by remember { mutableStateOf(false) }
    Group(stringResource(R.string.settings_identity)) {
        if (npub == null || signerMode == null) {
            Note(stringResource(R.string.settings_not_setup), colors.error)
            return@Group
        }
        Row(Modifier.fillMaxWidth().padding(start = 18.dp, top = 8.dp, end = 10.dp, bottom = 8.dp),
            verticalAlignment = Alignment.CenterVertically) {
            KeyDisc(npub, Modifier.size(44.dp))
            Column(Modifier.weight(1f).padding(horizontal = 14.dp)) {
                Text(shortKey(npub), style = MaterialTheme.typography.bodyLarge, fontWeight = FontWeight.Medium, maxLines = 1,
                    autoSize = TextAutoSize.StepBased(11.sp, MaterialTheme.typography.bodyLarge.fontSize, .5.sp))
                Text(if (signerMode == "nip55") stringResource(R.string.settings_android_signer)
                    else stringResource(R.string.settings_local), style = MaterialTheme.typography.bodySmall,
                    color = colors.onSurfaceVariant)
            }
            TextButton(onClick = { onCopyNpub(npub) }) { Text(stringResource(R.string.action_copy)) }
        }
        if (signerMode == "nip55") {
            Signer(signerPackage, pubkeyHex)
            Line(stringResource(R.string.settings_change_signer), color = colors.error, onClick = { isChanging = true })
        } else {
            Line(stringResource(R.string.settings_asks),
                stringResource(if (canAsk) R.string.settings_asks_help else R.string.settings_asks_none),
                onClick = if (canAsk || asks) ({ onAsks(!asks) }) else null) {
                Switch(asks, onCheckedChange = null, enabled = canAsk || asks)
            }
            Line(stringResource(R.string.settings_backup), stringResource(R.string.settings_protection,
                protectionLevel ?: stringResource(R.string.settings_protection_unknown)), onClick = onBackup)
            Line(stringResource(R.string.settings_remove_key), color = colors.error, onClick = { isRemoving = true })
        }
    }
    if (isRemoving) AlertDialog(
        onDismissRequest = { isRemoving = false },
        title = { Text(stringResource(R.string.settings_remove_title)) },
        text = { Text(stringResource(R.string.settings_remove_text)) },
        // The safe way out is the bright one.
        confirmButton = {
            Button(onClick = { isRemoving = false; onBackup() }) { Text(stringResource(R.string.settings_remove_backup)) }
        },
        dismissButton = {
            TextButton(onClick = { isRemoving = false; onRemoveKey() },
                colors = ButtonDefaults.textButtonColors(contentColor = colors.error)) {
                Text(stringResource(R.string.settings_remove_confirm))
            }
        }
    )
    if (isChanging) AlertDialog(
        onDismissRequest = { isChanging = false },
        title = { Text(stringResource(R.string.settings_change_title)) },
        text = { Text(stringResource(R.string.settings_change_text)) },
        confirmButton = {
            Button(onClick = { isChanging = false; onChangeSigner() }) { Text(stringResource(R.string.settings_change_confirm)) }
        },
        dismissButton = { TextButton(onClick = { isChanging = false }) { Text(stringResource(R.string.action_cancel)) } }
    )
}

/** The two places to post from without opening the app first. Android asks before it adds one. */
@Composable
private fun Faster() {
    val context = LocalContext.current
    val widgets = remember { AppWidgetManager.getInstance(context)?.takeIf { it.isRequestPinAppWidgetSupported } }
    if (widgets == null && Build.VERSION.SDK_INT < 33) return
    val name = stringResource(R.string.app_name)
    Group(stringResource(R.string.settings_faster)) {
        if (widgets != null) Line(stringResource(R.string.settings_add_widget),
            stringResource(R.string.settings_add_widget_help), onClick = {
                widgets.requestPinAppWidget(ComponentName(context, QuickPostWidgetReceiver::class.java), null, null)
            })
        if (Build.VERSION.SDK_INT >= 33) Line(stringResource(R.string.settings_add_tile),
            stringResource(R.string.settings_add_tile_help), onClick = {
                context.getSystemService(StatusBarManager::class.java)?.requestAddTileService(
                    ComponentName(context, QuickPostTileService::class.java), name,
                    android.graphics.drawable.Icon.createWithResource(context, R.drawable.ic_shot), context.mainExecutor
                ) { result ->
                    if (result == StatusBarManager.TILE_ADD_REQUEST_RESULT_TILE_ALREADY_ADDED)
                        Toast.makeText(context, R.string.settings_tile_there, Toast.LENGTH_SHORT).show()
                }
            })
    }
}

/** Whether the signer app signs in the background, and how to allow it. */
@Composable
private fun Signer(signerPackage: String?, pubkeyHex: String?) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var isChecking by remember { mutableStateOf(false) }
    var isReady by remember { mutableStateOf<Boolean?>(null) }
    val name = remember(signerPackage) { signerPackage?.let { Nip55.getSignerLabel(context, it) } }
    Line(stringResource(if (isChecking) R.string.settings_checking else R.string.settings_test_one_tap), name, onClick = {
        if (signerPackage != null && pubkeyHex != null && !isChecking) {
            isChecking = true
            scope.launch {
                isReady = withContext(Dispatchers.IO) { Nip55.isBackgroundAvailable(context, signerPackage, pubkeyHex) }
                isChecking = false
            }
        }
    })
    when (isReady) {
        true -> Note(stringResource(R.string.settings_one_tap_ready), MaterialTheme.colorScheme.primary)
        false -> {
            Note(stringResource(R.string.settings_one_tap_pin))
            Line(stringResource(R.string.settings_open_signer), color = MaterialTheme.colorScheme.primary, onClick = {
                signerPackage?.let { context.packageManager.getLaunchIntentForPackage(it) }?.let { context.open(it) }
            })
        }
        null -> {}
    }
}

@Composable
private fun Relays(
    relays: List<String>, onAdd: (String) -> Unit, onRemove: (String) -> Unit, onReset: () -> Unit
) {
    val colors = MaterialTheme.colorScheme
    var text by remember { mutableStateOf("") }
    var isResetting by remember { mutableStateOf(false) }
    val address = RelayConfig.normalizeOrNull(text)
    val isKnown = address != null && RelayConfig.isDuplicate(text, relays)
    val problem = when {
        text.isBlank() -> null
        address == null -> stringResource(R.string.settings_relay_invalid)
        isKnown -> stringResource(R.string.settings_relay_duplicate)
        else -> null
    }
    val add: () -> Unit = {
        if (address != null && !isKnown) {
            onAdd(address)
            text = ""
        }
    }
    Group(stringResource(R.string.settings_relays)) {
        Row(Modifier.fillMaxWidth().padding(horizontal = 18.dp, vertical = 10.dp),
            verticalAlignment = Alignment.CenterVertically) {
            Lights(List(relays.size) { 1f }, Modifier.size(44.dp))
            Column(Modifier.padding(start = 14.dp)) {
                Text(pluralStringResource(R.plurals.settings_relay_count, relays.size, relays.size),
                    style = MaterialTheme.typography.bodyLarge, fontWeight = FontWeight.Medium)
                Text(stringResource(R.string.settings_relays_help), style = MaterialTheme.typography.bodySmall,
                    color = colors.onSurfaceVariant)
            }
        }
        relays.forEach { relay ->
            val health = RelayHealthStore.forRelay(RelayConfig.normalize(relay)) ?: RelayHealthStore.forRelay(relay)
            // A private relay can carry its password after the question mark.
            Line(relay.substringBefore("?").removePrefix("wss://"), health?.statusText()) {
                val address = relay.substringBefore("?").removePrefix("wss://")
                IconButton(enabled = relays.size > 1, onClick = { onRemove(relay) }) {
                    Icon(painterResource(R.drawable.quick_close), stringResource(R.string.settings_remove_relay, address),
                        Modifier.size(20.dp), tint = if (relays.size > 1) colors.onSurfaceVariant else colors.outlineVariant)
                }
            }
        }
        if (relays.size == 1) Note(stringResource(R.string.relay_minimum))
        OutlinedTextField(
            value = text,
            onValueChange = { text = it },
            placeholder = { Text(stringResource(R.string.settings_relay_hint)) },
            modifier = Modifier.fillMaxWidth().padding(horizontal = 14.dp, vertical = 6.dp),
            singleLine = true,
            shape = RoundedCornerShape(20.dp),
            colors = OutlinedTextFieldDefaults.colors(unfocusedBorderColor = colors.outlineVariant),
            keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Uri, autoCorrectEnabled = false, imeAction = ImeAction.Done),
            keyboardActions = KeyboardActions(onDone = { add() }),
            trailingIcon = {
                TextButton(onClick = add, enabled = address != null && !isKnown) { Text(stringResource(R.string.action_add)) }
            },
            isError = problem != null,
            supportingText = if (problem == null) null else ({ Text(problem) })
        )
        if (relays.toSet() != RelayConfig.DEFAULT_RELAYS.toSet())
            Line(stringResource(R.string.settings_reset_relays), color = colors.primary, onClick = { isResetting = true })
    }
    if (isResetting) AlertDialog(
        onDismissRequest = { isResetting = false },
        title = { Text(stringResource(R.string.reset_question)) },
        confirmButton = {
            Button(onClick = { isResetting = false; onReset() }) { Text(stringResource(R.string.settings_reset_relays)) }
        },
        dismissButton = { TextButton(onClick = { isResetting = false }) { Text(stringResource(R.string.action_cancel)) } }
    )
}
