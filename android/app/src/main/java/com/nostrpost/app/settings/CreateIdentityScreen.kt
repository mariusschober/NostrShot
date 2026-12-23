package com.nostrpost.app.settings

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.selection.toggleable
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel
import com.nostrpost.app.R
import com.nostrpost.app.composer.shortKey
import com.nostrpost.app.ui.*
import kotlinx.coroutines.flow.filterNotNull

/** Generates a new identity and lets its owner save the key before anything is stored. */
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
    val saving by viewModel.saving.collectAsStateWithLifecycle()
    var isSaved by remember { mutableStateOf(false) }

    // System back must abandon the generated identity, not just leave the route (which would keep
    // the nsec alive in the activity-scoped ViewModel). This is the only BackHandler for the route.
    // While a save is in flight the ViewModel owns a copy of the key, so back must not discard it.
    BackHandler { if (!saving) viewModel.discardAndBack(onBack) }

    // A new key is ready before the first frame shows its public name.
    var isReady by remember { mutableStateOf(false) }
    LaunchedEffect(viewModel) {
        viewModel.prepare()
        isReady = true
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

    NightPage(actions = {
        Row(Modifier.fillMaxWidth().toggleable(isSaved, enabled = !saving, role = Role.Checkbox) { isSaved = it }
            .heightIn(min = 52.dp), verticalAlignment = Alignment.CenterVertically) {
            Checkbox(isSaved, onCheckedChange = null)
            Text(stringResource(R.string.create_stored), Modifier.padding(start = 14.dp), fontSize = 16.sp)
        }
        Spacer(Modifier.height(12.dp))
        ShotButton(stringResource(R.string.create_button), enabled = isSaved && !saving, onClick = {
            viewModel.goToConfirmStep()
            viewModel.confirm(onStore)
        })
        NightChoice(stringResource(R.string.action_back), enabled = !saving, onClick = { viewModel.discardAndBack(onBack) })
    }) {
        val npub = if (isReady) viewModel.npub() else ""
        KeyDisc(npub, Modifier.size(76.dp))
        Text(if (npub.isEmpty()) "" else shortKey(npub), Modifier.padding(top = 12.dp), fontSize = 14.sp,
            color = Color.White.copy(alpha = .7f))
        Spacer(Modifier.height(16.dp))
        NightTitle(stringResource(R.string.create_backup_title), stringResource(R.string.create_backup_intro))
        Spacer(Modifier.height(24.dp))
        SecretField(viewModel::nsec)
    }
}
