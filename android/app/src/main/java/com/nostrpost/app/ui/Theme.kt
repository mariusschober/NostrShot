package com.nostrpost.app.ui

import android.os.Build
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.material3.*
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext

private val lightScheme = lightColorScheme(
    primary = Color(0xFF5938DF),
    onPrimary = Color.White,
    primaryContainer = Color(0xFFE8E0FF),
    onPrimaryContainer = Color(0xFF21005D),
    background = Color(0xFFFCFBFF),
    surface = Color(0xFFFCFBFF),
    surfaceVariant = Color(0xFFE7E0EC),
    onSurface = Color(0xFF1C1B1F),
    surfaceContainerLow = Color(0xFFF3F1FB),
    onSurfaceVariant = Color(0xFF615D71),
    outline = Color(0xFF79747E)
)
private val darkScheme = darkColorScheme(
    primary = Color(0xFFD0BCFF),
    onPrimary = Color(0xFF381E72),
    primaryContainer = Color(0xFF4F378B),
    onPrimaryContainer = Color(0xFFE8DEF8),
    background = Color(0xFF121118),
    surface = Color(0xFF121118),
    surfaceVariant = Color(0xFF49454F),
    onSurface = Color(0xFFE6E0E9),
    surfaceContainerLow = Color(0xFF201E29),
    onSurfaceVariant = Color(0xFFC7C2D6),
    outline = Color(0xFF938F99)
)

@Composable
fun NostrShotTheme(
    darkTheme: Boolean = isSystemInDarkTheme(),
    dynamicColor: Boolean = false,
    content: @Composable () -> Unit
) {
    val context = LocalContext.current
    val colorScheme = when {
        dynamicColor && Build.VERSION.SDK_INT >= Build.VERSION_CODES.S -> {
            if (darkTheme) dynamicDarkColorScheme(context) else dynamicLightColorScheme(context)
        }
        darkTheme -> darkScheme
        else -> lightScheme
    }
    MaterialTheme(colorScheme = colorScheme, content = content)
}
