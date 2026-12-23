package com.nostrpost.app.settings

import android.content.ClipboardManager
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.autofill.ContentType
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalAutofillManager
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.contentType
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.input.VisualTransformation
import androidx.compose.ui.unit.dp
import com.nostrpost.app.R
import com.nostrpost.app.ui.*

@Composable
fun ImportScreen(
    onImport: (String) -> Unit,
    onBack: () -> Unit,
    error: String? = null
) {
    var input by remember { mutableStateOf("") }
    var show by remember { mutableStateOf(false) }
    val trimmed = input.trim()
    val isValid = trimmed.isNotEmpty() && (
        trimmed.startsWith("nsec1", ignoreCase = true) || trimmed.matches(Regex("[0-9a-fA-F]{64}"))
    )
    // A password manager may fill the key in, but it is never asked to save it from here.
    val autofill = LocalAutofillManager.current
    DisposableEffect(autofill) { onDispose { autofill?.cancel() } }
    val context = LocalContext.current

    NightPage(actions = {
        ShotButton(stringResource(R.string.import_button), enabled = isValid, onClick = { onImport(trimmed) })
        NightChoice(stringResource(R.string.action_back), onBack)
    }) {
        NightTitle(stringResource(R.string.import_title), stringResource(R.string.import_intro))
        Spacer(Modifier.height(28.dp))
        OutlinedTextField(
            value = input,
            onValueChange = { input = it },
            modifier = Modifier.fillMaxWidth().semantics { contentType = ContentType.Password },
            placeholder = { Text(stringResource(R.string.import_placeholder)) },
            visualTransformation = if (show) VisualTransformation.None else PasswordVisualTransformation(),
            keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Password, autoCorrectEnabled = false),
            shape = RoundedCornerShape(24.dp),
            colors = OutlinedTextFieldDefaults.colors(unfocusedBorderColor = Color.White.copy(alpha = .35f)),
            trailingIcon = {
                TextButton(onClick = {
                    if (input.isNotEmpty()) show = !show
                    else context.getSystemService(ClipboardManager::class.java)?.primaryClip
                        ?.takeIf { it.itemCount > 0 }?.getItemAt(0)?.text?.let { input = it.toString().trim() }
                }) {
                    Text(stringResource(when {
                        input.isEmpty() -> R.string.action_paste
                        show -> R.string.action_hide
                        else -> R.string.action_show
                    }))
                }
            },
            isError = error != null,
            supportingText = if (error == null) null else ({ Text(error) }),
            singleLine = false,
            minLines = 2
        )
    }
}
