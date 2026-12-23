package com.nostrpost.app.settings

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import com.nostrpost.app.R
import com.nostrpost.app.media.BlossomServer
import com.nostrpost.app.ui.Line
import com.nostrpost.app.ui.Note
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch

@Composable
internal fun BlossomSettings(server: BlossomServer?, save: suspend (BlossomServer) -> Unit) {
    var editing by rememberSaveable { mutableStateOf(false) }
    val colors = MaterialTheme.colorScheme
    Line(stringResource(R.string.blossom_title), server?.destination ?: stringResource(R.string.blossom_missing)) {
        TextButton(onClick = { editing = true }) { Text(stringResource(R.string.blossom_edit)) }
    }
    server?.cdn?.let { Note(stringResource(R.string.blossom_cdn_label, it.toString().removeSuffix("/"))) }
    if (server != null && server.base != BlossomServer.DEFAULT.base) Note(stringResource(R.string.blossom_backup_hint))
    Note(stringResource(R.string.blossom_help))
    if (!editing) return

    val scope = rememberCoroutineScope()
    var address by rememberSaveable { mutableStateOf(server?.address.orEmpty()) }
    var cdn by rememberSaveable { mutableStateOf(server?.cdn?.toString()?.removeSuffix("/").orEmpty()) }
    var advanced by rememberSaveable { mutableStateOf(cdn.isNotBlank()) }
    var saving by remember { mutableStateOf(false) }
    var failed by remember { mutableStateOf(false) }
    val validBase = remember(address) { BlossomServer.parse(address) != null }
    val candidate = remember(address, cdn) { BlossomServer.parse(address, cdn) }
    val keyboard = KeyboardOptions(keyboardType = KeyboardType.Uri, autoCorrectEnabled = false)
    AlertDialog(
        onDismissRequest = { if (!saving) editing = false },
        title = { Text(stringResource(R.string.blossom_title)) },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState()),
                verticalArrangement = Arrangement.spacedBy(8.dp)) {
                OutlinedTextField(value = address, onValueChange = { address = it; failed = false },
                    label = { Text(stringResource(R.string.blossom_url)) },
                    placeholder = { Text("https://media.example.com") },
                    singleLine = true, enabled = !saving, keyboardOptions = keyboard,
                    isError = address.isNotBlank() && !validBase)
                if (address.isNotBlank() && !validBase) Text(stringResource(R.string.blossom_bad_url), color = colors.error)
                if (advanced) {
                    OutlinedTextField(value = cdn, onValueChange = { cdn = it; failed = false },
                        label = { Text(stringResource(R.string.blossom_public)) },
                        singleLine = true, enabled = !saving, keyboardOptions = keyboard,
                        isError = validBase && candidate == null)
                    if (validBase && candidate == null) Text(stringResource(R.string.blossom_bad_cdn), color = colors.error)
                    else Text(stringResource(R.string.blossom_cdn_hint), style = MaterialTheme.typography.bodySmall)
                } else TextButton(onClick = { advanced = true }, enabled = !saving) {
                    Text(stringResource(R.string.blossom_cdn))
                }
                Text(stringResource(R.string.blossom_warning), style = MaterialTheme.typography.bodySmall)
                if (candidate != BlossomServer.DEFAULT) TextButton(enabled = !saving, onClick = {
                    address = BlossomServer.DEFAULT_ADDRESS
                    cdn = ""
                    advanced = false
                    failed = false
                }) { Text(stringResource(R.string.blossom_restore)) }
                if (failed) Text(stringResource(R.string.blossom_saved_error), color = colors.error)
            }
        },
        confirmButton = {
            Button(enabled = candidate != null && candidate != server && !saving, onClick = {
                val value = candidate ?: return@Button
                saving = true
                scope.launch {
                    try {
                        save(value)
                        editing = false
                    } catch (cancel: CancellationException) {
                        throw cancel
                    } catch (_: Exception) {
                        failed = true
                    } finally { saving = false }
                }
            }) { Text(stringResource(R.string.blossom_save)) }
        },
        dismissButton = {
            TextButton(enabled = !saving, onClick = { editing = false }) { Text(stringResource(R.string.action_cancel)) }
        }
    )
}
