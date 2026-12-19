package com.nostrpost.app.settings

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel
import com.nostrpost.app.R
import com.nostrpost.app.ui.*
import com.nostrpost.app.ui.SecureWindow
import kotlinx.coroutines.flow.filterNotNull

/**
 * Generates a new identity and shows the nsec exactly once, followed by a full-npub
 * confirmation before anything is saved.
 */
@Composable
fun CreateIdentityScreen(
    onStore: suspend (secret: ByteArray, pubkeyHex: String) -> Unit,
    onCreated: () -> Unit,
    onError: (String) -> Unit,
    onBack: () -> Unit
) {
    // The nsec is visible on this screen, so keep it out of screenshots and the recents preview.
    SecureWindow()

    // Activity-scoped, so a rotation keeps the generated identity. Every explicit way out of the
    // route calls discard() below; the ViewModel is only recreated after the activity finishes.
    val viewModel: CreateIdentityViewModel = viewModel()
    val step by viewModel.step.collectAsStateWithLifecycle()
    val saving by viewModel.saving.collectAsStateWithLifecycle()
    var seen by remember { mutableStateOf(false) }
    var revealed by remember { mutableStateOf(false) }

    // System back must abandon the generated identity, not just leave the route (which would keep
    // the nsec alive in the activity-scoped ViewModel). This is the only BackHandler for the route.
    // While a save is in flight the ViewModel owns a copy of the key, so back must not discard it.
    BackHandler { if (!saving) viewModel.discardAndBack(onBack) }

    LaunchedEffect(viewModel) {
        viewModel.prepare()
        viewModel.effect.filterNotNull().collect { effect ->
            viewModel.clearEffect()
            when (effect) {
                CreateIdentityEffect.Stored -> {
                    viewModel.discard()
                    onCreated()
                }
                is CreateIdentityEffect.Failed -> {
                    viewModel.discard()
                    onError(effect.message)
                }
            }
        }
    }

    Column(
        modifier = Modifier
            .widthIn(max = 600.dp)
            .fillMaxSize().ambientLight()
            .safeDrawingPadding()
            .imePadding()
            .verticalScroll(rememberScrollState())
            .padding(24.dp),
        horizontalAlignment = Alignment.CenterHorizontally
    ) {
        Text(
            if (step == 0) stringResource(R.string.create_backup_title)
            else stringResource(R.string.create_confirm_title),
            style = MaterialTheme.typography.headlineSmall.copy(fontWeight = FontWeight.Bold),
            textAlign = TextAlign.Center
        )
        Spacer(Modifier.height(12.dp))

        if (step == 0) {
            Text(
                stringResource(R.string.create_backup_intro),
                style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                textAlign = TextAlign.Center
            )
            Spacer(Modifier.height(20.dp))
            GlassPanel(Modifier.fillMaxWidth()) {
                Column(Modifier.padding(16.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                    Text(stringResource(R.string.create_private_key_label), style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.primary)
                    Spacer(Modifier.height(8.dp))
                    SelectionContainer {
                        Text(
                            text = if (revealed) viewModel.nsec() else "nsec1" + "•".repeat(24),
                            style = MaterialTheme.typography.bodyMedium.copy(fontFamily = FontFamily.Monospace),
                            textAlign = TextAlign.Center
                        )
                    }
                    Spacer(Modifier.height(8.dp))
                    TextButton(onClick = { revealed = !revealed; seen = true }) {
                        Text(
                            stringResource(
                                if (revealed) R.string.create_hide_secret
                                else R.string.create_show_secret
                            )
                        )
                    }
                }
            }
            Spacer(Modifier.height(20.dp))
            GlassAction(
                onClick = { viewModel.goToConfirmStep() },
                enabled = seen,
                modifier = Modifier.fillMaxWidth().height(48.dp)
            ) { Text(stringResource(R.string.create_stored)) }
            Spacer(Modifier.height(8.dp))
            OutlinedButton(
                onClick = { viewModel.discardAndBack(onBack) },
                modifier = Modifier.fillMaxWidth(),
                enabled = !saving
            ) {
                Text(stringResource(R.string.action_cancel))
            }
        } else {
            Text(
                stringResource(R.string.create_confirm_intro),
                style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                textAlign = TextAlign.Center
            )
            Spacer(Modifier.height(16.dp))
            GlassPanel(Modifier.fillMaxWidth()) {
                SelectionContainer {
                    Text(
                        text = viewModel.npub(),
                        modifier = Modifier.padding(16.dp),
                        style = MaterialTheme.typography.bodySmall.copy(fontFamily = FontFamily.Monospace)
                    )
                }
            }
            Spacer(Modifier.height(20.dp))
            GlassAction(
                onClick = { viewModel.confirm(onStore) },
                modifier = Modifier.fillMaxWidth().height(48.dp),
                enabled = !saving
            ) { Text(stringResource(R.string.create_button)) }
            Spacer(Modifier.height(8.dp))
            OutlinedButton(
                onClick = { viewModel.goBackToBackupStep() },
                modifier = Modifier.fillMaxWidth(),
                enabled = !saving
            ) {
                Text(stringResource(R.string.create_back_to_key))
            }
        }
        Spacer(Modifier.height(24.dp))
    }
}
