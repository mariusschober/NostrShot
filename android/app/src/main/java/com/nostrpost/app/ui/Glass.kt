package com.nostrpost.app.ui

import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.spring
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.graphics.*
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.unit.dp

// Render the diffuse lighting once at low resolution. A single filtered texture
// replaces four full-display gradient passes on every keyboard/selection frame.
private fun lightMap(dark: Boolean): ImageBitmap {
    val w = 96
    val h = 156
    val bitmap = android.graphics.Bitmap.createBitmap(w, h, android.graphics.Bitmap.Config.ARGB_8888)
    val canvas = android.graphics.Canvas(bitmap)
    canvas.drawColor(if (dark) 0xFF101017.toInt() else 0xFFFCFBFF.toInt())
    val paint = android.graphics.Paint(android.graphics.Paint.DITHER_FLAG)
    fun pool(x: Float, y: Float, radius: Float, color: Int) {
        paint.shader = android.graphics.RadialGradient(w*x, h*y, w*radius, color,
            color and 0xffffff, android.graphics.Shader.TileMode.CLAMP)
        canvas.drawPaint(paint)
    }
    pool(.04f, -.06f, .90f, if (dark) 0x754E37A1 else 0x90C4B7FF.toInt())
    pool(1.05f, .17f, .67f, if (dark) 0x502F6498 else 0x887DCAFF.toInt())
    pool(.87f, .93f, .95f, if (dark) 0x704638AB else 0x968CA2FF.toInt())
    pool(.03f, 1.07f, .70f, if (dark) 0x536E3C86 else 0x99E9C0FA.toInt())
    return bitmap.asImageBitmap()
}

private val midnight by lazy { lightMap(true) }
private val daylight by lazy { lightMap(false) }

@Composable
fun Modifier.ambientLight(): Modifier {
    val map = if (MaterialTheme.colorScheme.surface.luminance() < .5f) midnight else daylight
    return this.drawBehind {
        drawImage(map, dstSize = androidx.compose.ui.unit.IntSize(size.width.toInt(), size.height.toInt()))
    }
}

@Composable
fun Modifier.glass(shape: Shape = CircleShape, accent: Boolean = false): Modifier {
    val dark = MaterialTheme.colorScheme.surface.luminance() < .5f
    val fill = remember(dark, accent) {
        Brush.linearGradient(when {
            accent -> listOf(Color(0xFF8967FF), Color(0xFF6844F6), Color(0xFF4535D9))
            dark -> listOf(Color(0x542B3145), Color(0x79373853), Color(0x7035354B))
            else -> listOf(Color(0xEFFFFFFF), Color(0x92FFFFFF), Color(0xCAFFFFFF))
        })
    }
    val rim = remember(dark, accent) {
        val light = if (!dark && !accent) 1f else .46f
        Brush.linearGradient(listOf(Color.White.copy(alpha = light), Color.White.copy(alpha = .09f),
            Color.White.copy(alpha = light * .56f), Color.White.copy(alpha = .12f)))
    }
    return this
        .clip(shape).background(fill).drawWithCache {
            val sheen = Brush.verticalGradient(listOf(Color.White.copy(alpha = if (accent) .22f else .09f),
                Color.Transparent), endY = 22.dp.toPx())
            onDrawBehind { drawRect(sheen) }
        }.border(1.dp, rim, shape)
}

@Composable
fun GlassPanel(modifier: Modifier = Modifier, content: @Composable () -> Unit) {
    Box(modifier.glass(RoundedCornerShape(28.dp))) { content() }
}

@Composable
fun GlassAction(
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    enabled: Boolean = true,
    content: @Composable RowScope.() -> Unit
) {
    val interaction = remember { MutableInteractionSource() }
    val pressed by interaction.collectIsPressedAsState()
    val scale = animateFloatAsState(if (pressed) .955f else 1f,
        spring(dampingRatio = .72f, stiffness = 840f), label = "press")
    Button(
        onClick = onClick, enabled = enabled, interactionSource = interaction,
        modifier = modifier.graphicsLayer { scaleX = scale.value; scaleY = scale.value }
            .glass(accent = enabled),
        colors = ButtonDefaults.buttonColors(containerColor = Color.Transparent, contentColor = Color.White,
            disabledContainerColor = Color.Transparent, disabledContentColor = MaterialTheme.colorScheme.onSurfaceVariant),
        contentPadding = PaddingValues(horizontal = 18.dp, vertical = 10.dp), content = content
    )
}

// A stable, account-specific wave motif gives the author a recognizable visual cue.
@Composable
fun IdentityMark(publicId: String, modifier: Modifier = Modifier) {
    val hue = remember(publicId) { 203f + (publicId.hashCode() and 63) }
    Canvas(modifier.clip(CircleShape)) {
        val d = size.minDimension
        drawCircle(Brush.linearGradient(listOf(Color.hsv(hue, .45f, 1f),
            Color.hsv(hue + 29f, .76f, .98f), Color.hsv(hue + 54f, .96f, .55f))))
        repeat(7) { i ->
            val y = d * (.32f + .085f*i)
            val curve = Path().apply {
                moveTo(-d*.1f, y)
                cubicTo(d*.32f, y-d*.56f, d*.54f, y+d*.48f, d*1.12f, y-d*.27f)
            }
            drawPath(curve, Color.White.copy(alpha = .95f - i*.085f), style = Stroke(d*.027f))
        }
        drawCircle(Color.White.copy(alpha = .40f), radius = d*.485f, style = Stroke(d*.03f))
    }
}
