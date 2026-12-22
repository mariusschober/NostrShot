package com.nostrpost.app.ui

import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.spring
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.*
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.LineBreak
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.core.view.WindowCompat
import com.nostrpost.app.R

// The look of the app: calm, flat pages, one bright button, and the night of the icon for the
// moments that matter. Nothing here moves by itself.

private val glow = Color(0xFF7A45F5)
private val violet = Brush.verticalGradient(listOf(Color(0xFF8E5BFF), Color(0xFF5A2BE6)))
private val nightSky = listOf(Color(0xFF4A22B8), Color(0xFF1D0E4F), Color(0xFF0B0520))

/**
 * The page: one colour, and the light of the icon falling in from above.
 *
 * @param isGround a shade deeper, for pages that carry a [Group]
 */
@Composable
fun Modifier.page(isGround: Boolean = false): Modifier {
    val isDark = MaterialTheme.colorScheme.background.luminance() < .5f
    val base = if (isGround && !isDark) Color(0xFFF3F1FA) else MaterialTheme.colorScheme.background
    return drawWithCache {
        fun light(color: Color, x: Float, y: Float, radius: Float) = Brush.radialGradient(
            listOf(color, color.copy(alpha = color.alpha * .45f), color.copy(alpha = 0f)),
            center = Offset(size.width * x, size.width * y), radius = size.width * radius)
        val violet = light(Color(0xFF7A45F5).copy(alpha = if (isDark) .42f else .22f), .9f, -.12f, 1.15f)
        val blue = light(Color(0xFF3F8CFF).copy(alpha = if (isDark) .20f else .16f), .02f, -.2f, .85f)
        onDrawBehind {
            drawRect(base)
            drawRect(blue)
            drawRect(violet)
        }
    }
}

/** A page that scrolls from edge to edge and fades out under the status bar. */
@Composable
fun Modifier.scrollPage(minHeight: Dp = 0.dp): Modifier {
    val top = WindowInsets.statusBars.getTop(LocalDensity.current).toFloat()
    return fillMaxSize().imePadding()
        .graphicsLayer { compositingStrategy = CompositingStrategy.Offscreen }
        .drawWithCache {
            val end = top * 1.3f + 1f
            val fade = Brush.verticalGradient(listOf(Color.Transparent, Color.Black), startY = top * .74f, endY = end)
            onDrawWithContent {
                drawContent()
                drawRect(fade, size = Size(size.width, end), blendMode = BlendMode.DstIn)
            }
        }
        .verticalScroll(rememberScrollState())
        .heightIn(min = minHeight)
        .windowInsetsPadding(WindowInsets.safeDrawing)
}

fun Modifier.night(): Modifier = drawWithCache {
    val sky = Brush.verticalGradient(nightSky)
    val light = Brush.radialGradient(listOf(Color(0x599A3DFF), Color(0x009A3DFF)),
        center = Offset(size.width / 2, size.height * .24f), radius = size.width * .85f)
    onDrawBehind {
        drawRect(sky)
        drawRect(light)
    }
}

/** White status bar icons for as long as a night is on screen. */
@Composable
fun NightBars() {
    val view = LocalView.current
    val window = view.context.findActivity()?.window ?: return
    val isDark = isSystemInDarkTheme()
    DisposableEffect(window, isDark) {
        val bars = WindowCompat.getInsetsController(window, view)
        bars.isAppearanceLightStatusBars = false
        bars.isAppearanceLightNavigationBars = false
        onDispose {
            bars.isAppearanceLightStatusBars = !isDark
            bars.isAppearanceLightNavigationBars = !isDark
        }
    }
}

/** A page about who you are: first run, private keys, backup. [actions] stay at the bottom. */
@Composable
fun NightPage(actions: @Composable ColumnScope.() -> Unit, content: @Composable ColumnScope.() -> Unit) {
    NightBars()
    NostrShotTheme(darkTheme = true) {
        BoxWithConstraints(Modifier.fillMaxSize().night().imePadding()) {
            CompositionLocalProvider(LocalContentColor provides Color.White) {
                // The space that is left over goes above and below the content in equal parts.
                Column(Modifier.scrollPage(maxHeight).padding(horizontal = 28.dp, vertical = 20.dp),
                    verticalArrangement = Arrangement.SpaceBetween, horizontalAlignment = Alignment.CenterHorizontally) {
                    val column = Modifier.widthIn(max = 424.dp).fillMaxWidth()
                    Spacer(Modifier)
                    Column(column, horizontalAlignment = Alignment.CenterHorizontally, content = content)
                    Column(column.padding(top = 28.dp), horizontalAlignment = Alignment.CenterHorizontally, content = actions)
                }
            }
        }
    }
}

@Composable
fun NightTitle(title: String, intro: String) {
    // Lines of about the same length, so that no word stands alone.
    val style = LocalTextStyle.current.copy(textAlign = TextAlign.Center, lineBreak = LineBreak.Heading)
    Text(title, Modifier.semantics { heading() }, fontSize = 32.sp, lineHeight = 38.sp, fontWeight = FontWeight.SemiBold, style = style)
    Spacer(Modifier.height(10.dp))
    Text(intro, fontSize = 17.sp, lineHeight = 25.sp, color = Color.White.copy(alpha = .8f), style = style)
}

/** The one bright button of a screen. */
@Composable
fun ShotButton(
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    enabled: Boolean = true,
    content: @Composable RowScope.() -> Unit
) {
    val interaction = remember { MutableInteractionSource() }
    val isPressed by interaction.collectIsPressedAsState()
    val scale = animateFloatAsState(if (isPressed) .955f else 1f, spring(.68f, 900f), label = "press")
    val colors = MaterialTheme.colorScheme
    val look = if (enabled) Modifier.background(violet, CircleShape).border(1.dp, Color.White.copy(alpha = .22f), CircleShape)
        else Modifier.background(colors.onSurface.copy(alpha = .09f), CircleShape)
    Button(
        onClick = onClick, enabled = enabled, interactionSource = interaction,
        modifier = modifier.heightIn(min = 54.dp)
            .graphicsLayer { scaleX = scale.value; scaleY = scale.value }
            .shadow(if (enabled) 14.dp else 0.dp, CircleShape, ambientColor = glow, spotColor = glow)
            .clip(CircleShape).then(look),
        colors = ButtonDefaults.buttonColors(containerColor = Color.Transparent, contentColor = Color.White,
            disabledContainerColor = Color.Transparent, disabledContentColor = colors.onSurfaceVariant),
        contentPadding = PaddingValues(horizontal = 22.dp, vertical = 12.dp), content = content
    )
}

@Composable
fun ShotButton(label: String, onClick: () -> Unit, enabled: Boolean = true) =
    ShotButton(onClick, Modifier.fillMaxWidth(), enabled) { Text(label, fontSize = 17.sp, fontWeight = FontWeight.SemiBold) }

/** Any other choice on a [NightPage]. */
@Composable
fun NightChoice(label: String, onClick: () -> Unit, enabled: Boolean = true) {
    TextButton(onClick = onClick, enabled = enabled, modifier = Modifier.fillMaxWidth().heightIn(min = 52.dp),
        colors = ButtonDefaults.textButtonColors(contentColor = Color.White)) {
        Text(label, fontSize = 16.sp, fontWeight = FontWeight.Medium)
    }
}

@Composable
fun BackButton(label: String, onClick: () -> Unit, modifier: Modifier = Modifier, enabled: Boolean = true) {
    IconButton(onClick = onClick, enabled = enabled, modifier = modifier.size(48.dp)) {
        Icon(painterResource(R.drawable.ic_back), label)
    }
}

/** The living mark: one light for each relay. */
@Composable
internal fun Lights(
    levels: List<Float>, modifier: Modifier = Modifier, isOut: Boolean = true, isSmall: Boolean = false,
    isDark: Boolean = MaterialTheme.colorScheme.background.luminance() < .5f
) {
    AndroidView(modifier = modifier, factory = { LightsView(it).apply { this.isSmall = isSmall } }, update = {
        it.isDark = isDark
        it.show(levels, isOut)
    })
}

/** The same colours for the same key, so another account is noticed at a glance. */
@Composable
fun KeyDisc(publicId: String, modifier: Modifier = Modifier) {
    val colors = remember(publicId) {
        val hue = (publicId.hashCode() and 0xFFFF) % 360f
        Brush.linearGradient(listOf(Color.hsv(hue, .42f, 1f), Color.hsv((hue + 46) % 360, .82f, .74f)))
    }
    Box(modifier.clip(CircleShape).background(colors))
}

/** A titled block of settings. */
@Composable
fun Group(title: String, content: @Composable ColumnScope.() -> Unit) {
    Column {
        Text(title, Modifier.padding(start = 18.dp, bottom = 8.dp).semantics { heading() },
            style = MaterialTheme.typography.titleSmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        val colors = MaterialTheme.colorScheme
        Surface(Modifier.fillMaxWidth(), shape = RoundedCornerShape(26.dp),
            color = if (colors.background.luminance() < .5f) colors.surfaceContainer else Color.White) {
            Column(Modifier.padding(vertical = 8.dp), content = content)
        }
    }
}

/** One line of a [Group]: what it is, a word on it, and what can be done. */
@Composable
fun Line(
    title: String, detail: String? = null, color: Color = MaterialTheme.colorScheme.onSurface,
    onClick: (() -> Unit)? = null, trailing: (@Composable () -> Unit)? = null
) {
    Row((if (onClick == null) Modifier else Modifier.clickable(onClick = onClick)).fillMaxWidth().heightIn(min = 52.dp)
        .padding(start = 18.dp, end = if (trailing == null) 18.dp else 12.dp, top = 4.dp, bottom = 4.dp),
        verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.weight(1f).padding(end = 10.dp)) {
            Text(title, style = MaterialTheme.typography.bodyLarge, color = color)
            if (detail != null) Text(detail, style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
        trailing?.invoke()
    }
}

@Composable
fun Note(text: String, color: Color = MaterialTheme.colorScheme.onSurfaceVariant) {
    Text(text, Modifier.padding(horizontal = 18.dp, vertical = 6.dp), style = MaterialTheme.typography.bodySmall, color = color)
}
