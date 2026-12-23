package com.nostrpost.app.ui

import android.os.Build
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.material3.*
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.sp

private val lightScheme = lightColorScheme(
    primary = Color(0xFF6334EE),
    onPrimary = Color.White,
    primaryContainer = Color(0xFFE9E0FF),
    onPrimaryContainer = Color(0xFF22105C),
    background = Color(0xFFFBFAFF),
    surface = Color(0xFFFBFAFF),
    onSurface = Color(0xFF17131F),
    surfaceVariant = Color(0xFFECE8F6),
    onSurfaceVariant = Color(0xFF635D74),
    surfaceContainerLow = Color(0xFFF3F0FB),
    surfaceContainer = Color(0xFFF3F0FB),
    surfaceContainerHigh = Color(0xFFF6F3FD),
    surfaceContainerHighest = Color(0xFFE8E3F4),
    outline = Color(0xFF857E97),
    outlineVariant = Color(0xFFE2DCF0),
    error = Color(0xFFC2264D),
    errorContainer = Color(0xFFFFE4EA),
    onErrorContainer = Color(0xFF5C0F26)
)
private val darkScheme = darkColorScheme(
    primary = Color(0xFFBBA2FF),
    onPrimary = Color(0xFF22105C),
    primaryContainer = Color(0xFF3B2391),
    onPrimaryContainer = Color(0xFFE9E0FF),
    background = Color(0xFF0C0A14),
    surface = Color(0xFF0C0A14),
    onSurface = Color(0xFFEFEBF9),
    surfaceVariant = Color(0xFF2A2438),
    onSurfaceVariant = Color(0xFFB0A8C5),
    surfaceContainerLow = Color(0xFF171322),
    surfaceContainer = Color(0xFF1B1628),
    surfaceContainerHigh = Color(0xFF1F1A2E),
    surfaceContainerHighest = Color(0xFF2C2540),
    outline = Color(0xFF857D9C),
    outlineVariant = Color(0xFF2C2540),
    error = Color(0xFFFF9FB2),
    onError = Color(0xFF5C0F26),
    errorContainer = Color(0xFF4A1828),
    onErrorContainer = Color(0xFFFFDCE3)
)

/** The system font without the extra space Material puts between letters. */
private val type = Typography().run {
    copy(
        headlineMedium = headlineMedium.copy(letterSpacing = (-.4).sp),
        bodyLarge = bodyLarge.copy(letterSpacing = 0.sp),
        bodyMedium = bodyMedium.copy(letterSpacing = 0.sp),
        bodySmall = bodySmall.copy(fontSize = 13.sp, lineHeight = 18.sp, letterSpacing = 0.sp),
        titleSmall = titleSmall.copy(letterSpacing = 0.sp),
        labelLarge = labelLarge.copy(letterSpacing = 0.sp),
        labelMedium = labelMedium.copy(letterSpacing = 0.sp)
    )
}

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
    MaterialTheme(colorScheme = colorScheme, typography = type, content = content)
}
