package com.nostrpost.app.settings

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material3.*
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.nostrpost.app.R
import com.nostrpost.app.nostr.Bech32
import com.nostrpost.app.ui.*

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
    NightPage(actions = {
        ShotButton(stringResource(R.string.confirm_button), onConfirm, enabled = !saving)
        NightChoice(stringResource(R.string.action_back), onBack, enabled = !saving)
    }) {
        KeyDisc(npub, Modifier.size(76.dp))
        Spacer(Modifier.height(20.dp))
        NightTitle(stringResource(R.string.confirm_title), stringResource(R.string.confirm_intro))
        Spacer(Modifier.height(24.dp))
        SelectionContainer {
            Text(npub, Modifier.fillMaxWidth().background(Color.White.copy(alpha = .10f), RoundedCornerShape(24.dp))
                .padding(20.dp), style = MaterialTheme.typography.bodyMedium.copy(fontFamily = FontFamily.Monospace, lineHeight = 22.sp))
        }
    }
}
