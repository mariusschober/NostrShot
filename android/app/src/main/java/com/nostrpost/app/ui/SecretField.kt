package com.nostrpost.app.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import com.nostrpost.app.R
import com.nostrpost.app.security.SecretClip

/**
 * A private key that stays hidden until its owner wants to see it.
 *
 * It cannot be selected: the only way to the clipboard is the button, which marks it as a secret
 * and takes it off again. [secret] is asked for each time, so no copy outlives the need for one.
 */
@Composable
fun SecretField(secret: () -> String) {
    val context = LocalContext.current
    val label = stringResource(R.string.backup_title)
    val hidden = stringResource(R.string.secret_hidden)
    var isShown by remember { mutableStateOf(false) }
    var isCopied by remember { mutableStateOf(false) }
    Column(Modifier.fillMaxWidth().background(Color.White.copy(alpha = .10f), RoundedCornerShape(24.dp))
        .padding(start = 20.dp, top = 18.dp, end = 20.dp, bottom = 8.dp)) {
        val style = MaterialTheme.typography.bodyLarge.copy(fontFamily = FontFamily.Monospace, lineHeight = 24.sp)
        if (isShown) Text(secret(), style = style)
        else Text("nsec1" + "•".repeat(40), Modifier.clearAndSetSemantics { contentDescription = hidden },
            style = style, maxLines = 1, overflow = TextOverflow.Clip)
        Row(Modifier.padding(top = 6.dp).offset(x = (-12).dp)) {
            val colors = ButtonDefaults.textButtonColors(contentColor = Color.White)
            TextButton(colors = colors, onClick = {
                SecretClip.copy(context, label, secret())
                isCopied = true
            }) { Text(stringResource(if (isCopied) R.string.action_copied else R.string.action_copy), fontWeight = FontWeight.SemiBold) }
            TextButton(colors = colors, onClick = { isShown = !isShown }) {
                Text(stringResource(if (isShown) R.string.action_hide else R.string.action_show), fontWeight = FontWeight.SemiBold)
            }
        }
        if (isCopied) Text(stringResource(R.string.secret_clip), Modifier.padding(bottom = 10.dp),
            style = MaterialTheme.typography.bodySmall, color = Color.White.copy(alpha = .75f))
    }
}
