package com.nostrpost.app.settings

import androidx.compose.foundation.layout.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.nostrpost.app.R
import com.nostrpost.app.ui.*
import kotlinx.coroutines.delay

/** First installed signer's display label, or empty when none/unknown. */
internal fun firstSignerLabel(labels: List<String>): String =
    labels.firstOrNull()?.trim().orEmpty()

/** @param onConnectSigner gets the position of the chosen signer in [signerLabels] */
@Composable
fun SetupScreen(
    hasSigner: Boolean,
    signerLabels: List<String>,
    onConnectSigner: (Int) -> Unit,
    onUseLocal: () -> Unit,
    onCreateNew: () -> Unit,
    onInstallAmber: () -> Unit
) {
    var isOut by remember { mutableStateOf(false) }
    LaunchedEffect(Unit) {
        delay(250)
        isOut = true
    }
    NightPage(actions = {
        if (hasSigner) {
            // Someone with a signer has chosen where their key lives. That comes first.
            signerLabels.ifEmpty { listOf("") }.forEachIndexed { i, name ->
                val label = if (name.isBlank()) stringResource(R.string.setup_connect_unknown)
                    else stringResource(R.string.setup_connect, name.trim())
                if (i == 0) ShotButton(label, onClick = { onConnectSigner(i) })
                else NightChoice(label, onClick = { onConnectSigner(i) })
            }
            Hint(stringResource(R.string.setup_signer_help))
            NightChoice(stringResource(R.string.setup_create_identity), onCreateNew)
        } else ShotButton(stringResource(R.string.setup_create_identity), onCreateNew)
        NightChoice(stringResource(R.string.setup_store_key), onUseLocal)
        if (!hasSigner) {
            Hint(stringResource(R.string.setup_install_signer))
            NightChoice(stringResource(R.string.setup_learn_signers), onInstallAmber)
        }
    }) {
        Lights(List(5) { 1f }, Modifier.size(208.dp), isOut = isOut, isDark = true)
        Spacer(Modifier.height(28.dp))
        NightTitle(stringResource(R.string.setup_title), stringResource(R.string.setup_intro))
    }
}

@Composable
private fun Hint(text: String) {
    Text(text, Modifier.padding(top = 10.dp), fontSize = 14.sp, lineHeight = 20.sp,
        color = Color.White.copy(alpha = .7f), textAlign = TextAlign.Center)
}
