package com.nostrpost.app.settings

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.nostrpost.app.R
import com.nostrpost.app.ui.*
import androidx.compose.ui.unit.sp

/** First installed signer's display label, or empty when none/unknown. */
internal fun firstSignerLabel(labels: List<String>): String =
    labels.firstOrNull()?.trim().orEmpty()

@Composable
fun SetupScreen(
    hasSigner: Boolean,
    signerLabels: List<String>,
    onConnectSigner: () -> Unit,
    onUseLocal: () -> Unit,
    onCreateNew: () -> Unit,
    onInstallAmber: () -> Unit
) {
    val signerLabel = firstSignerLabel(signerLabels)
    val colors = MaterialTheme.colorScheme
    Column(
        Modifier.widthIn(max = 520.dp).fillMaxSize().ambientLight().safeDrawingPadding()
            .verticalScroll(rememberScrollState()).padding(horizontal = 24.dp, vertical = 32.dp)
    ) {
        Box(Modifier.glass(MaterialTheme.shapes.large, accent = true)) {
            Icon(androidx.compose.ui.res.painterResource(R.drawable.ic_shot), null,
                Modifier.size(56.dp).padding(13.dp), tint = androidx.compose.ui.graphics.Color.White)
        }
        Spacer(Modifier.height(20.dp))
        Text(stringResource(R.string.setup_title), style = MaterialTheme.typography.headlineLarge,
            fontWeight = FontWeight.Bold)
        Spacer(Modifier.height(6.dp))
        Text(stringResource(R.string.setup_intro), style = MaterialTheme.typography.bodyLarge,
            color = colors.onSurfaceVariant)
        Spacer(Modifier.height(32.dp))
        GlassPanel() {
            Column(Modifier.fillMaxWidth().padding(20.dp)) {
                Text(stringResource(R.string.setup_recommended), color = colors.primary,
                    style = MaterialTheme.typography.labelLarge)
                Spacer(Modifier.height(6.dp))
                Text(if (hasSigner && signerLabels.size == 1 && signerLabel.isNotEmpty()) signerLabel else stringResource(R.string.external_signer),
                    style = MaterialTheme.typography.titleLarge, fontWeight = FontWeight.SemiBold)
                Spacer(Modifier.height(8.dp))
                Text(stringResource(if (hasSigner) R.string.setup_signer_help else R.string.setup_install_signer),
                    color = colors.onSurfaceVariant, style = MaterialTheme.typography.bodyMedium)
                Spacer(Modifier.height(20.dp))
                GlassAction(onClick = if (hasSigner) onConnectSigner else onInstallAmber,
                    modifier = Modifier.fillMaxWidth().heightIn(min = 52.dp)) {
                    Text(stringResource(if (hasSigner) R.string.setup_use_signer else R.string.setup_learn_signers))
                }
            }
        }
        Spacer(Modifier.height(28.dp))
        Text(stringResource(R.string.on_device), style = MaterialTheme.typography.titleMedium,
            fontWeight = FontWeight.SemiBold)
        Spacer(Modifier.height(6.dp))
        Text(stringResource(R.string.setup_local_help), color = colors.onSurfaceVariant,
            style = MaterialTheme.typography.bodyMedium)
        Spacer(Modifier.height(16.dp))
        OutlinedButton(onClick = onUseLocal, modifier = Modifier.fillMaxWidth().heightIn(min = 50.dp)) {
            Text(stringResource(R.string.setup_store_key))
        }
        TextButton(onClick = onCreateNew, modifier = Modifier.fillMaxWidth().heightIn(min = 50.dp)) {
            Text(stringResource(R.string.setup_create_identity))
        }
    }
}
