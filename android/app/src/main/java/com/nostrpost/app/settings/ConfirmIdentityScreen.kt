package com.nostrpost.app.settings

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.nostrpost.app.R
import com.nostrpost.app.ui.*
import com.nostrpost.app.nostr.Bech32

/** Confirms the full npub of an imported key before it is saved and used to publish. */
@Composable
fun ConfirmIdentityScreen(
    pubkeyHex: String,
    saving: Boolean,
    onConfirm: () -> Unit,
    onBack: () -> Unit
) {
    val npub = remember(pubkeyHex) {
        try { Bech32.toNpub(pubkeyHex) } catch (_: Exception) { pubkeyHex }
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
            stringResource(R.string.confirm_title),
            style = MaterialTheme.typography.headlineSmall.copy(fontWeight = FontWeight.Bold),
            textAlign = TextAlign.Center
        )
        Spacer(Modifier.height(12.dp))
        Text(
            stringResource(R.string.confirm_intro),
            style = MaterialTheme.typography.bodyMedium,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            textAlign = TextAlign.Center
        )
        Spacer(Modifier.height(20.dp))
        GlassPanel(Modifier.fillMaxWidth()) {
            SelectionContainer {
                Text(
                    text = npub,
                    modifier = Modifier.padding(16.dp),
                    style = MaterialTheme.typography.bodySmall.copy(fontFamily = FontFamily.Monospace)
                )
            }
        }
        Spacer(Modifier.height(24.dp))
        GlassAction(
            onClick = onConfirm, enabled = !saving,
            modifier = Modifier.fillMaxWidth().height(48.dp)
        ) { Text(stringResource(R.string.confirm_button)) }
        Spacer(Modifier.height(8.dp))
        OutlinedButton(onClick = onBack, enabled = !saving, modifier = Modifier.fillMaxWidth()) {
            Text(stringResource(R.string.import_back))
        }
        Spacer(Modifier.height(24.dp))
    }
}
