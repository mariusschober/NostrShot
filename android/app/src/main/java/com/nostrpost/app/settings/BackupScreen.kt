package com.nostrpost.app.settings

import androidx.compose.foundation.layout.*
import androidx.compose.material3.Icon
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import com.nostrpost.app.R
import com.nostrpost.app.ui.*

/** Shows the stored key to its owner. Only reached after the phone's screen lock said yes. */
@Composable
fun BackupScreen(nsec: String, onDone: () -> Unit) {
    SecureWindow()
    NightPage(actions = { ShotButton(stringResource(R.string.action_done), onDone) }) {
        Icon(painterResource(R.drawable.ic_lock), null, Modifier.size(52.dp))
        Spacer(Modifier.height(20.dp))
        NightTitle(stringResource(R.string.backup_title), stringResource(R.string.backup_intro))
        Spacer(Modifier.height(28.dp))
        SecretField { nsec }
    }
}
