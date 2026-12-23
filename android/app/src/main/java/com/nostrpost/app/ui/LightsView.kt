package com.nostrpost.app.ui

import android.animation.ValueAnimator
import android.content.Context
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.Shader
import android.view.View
import kotlin.math.abs
import kotlin.math.min

/** A value that swings to its goal, can be sent elsewhere on the way, and then rests. */
internal class Spring(value: Float, private val stiffness: Float, private val damping: Float) {
    var value = value
        private set
    var goal = value
        private set
    private var speed = 0f
    private var wait = 0f
    val isResting get() = value == goal && speed == 0f

    fun aim(at: Float, after: Float = 0f) {
        if (at == goal) return
        goal = at
        wait = after
    }

    fun jump(to: Float) {
        goal = to
        value = to
        speed = 0f
        wait = 0f
    }

    fun move(seconds: Float) {
        if (isResting) return
        val waited = min(wait, seconds)
        wait -= waited
        var left = seconds - waited
        while (left > 0) {
            val dt = min(left, .004f)
            speed += ((goal - value) * stiffness - speed * damping) * dt
            value += speed * dt
            left -= dt
        }
        if (wait <= 0 && abs(goal - value) < .002f && abs(speed) < .02f) jump(goal)
    }
}

/**
 * The mark as something alive: one point, and one light for each relay.
 *
 * It draws only while a light changes. A resting mark costs nothing.
 */
internal class LightsView(context: Context) : View(context) {
    /** Stronger strokes for sizes below 28 dp. */
    var isSmall = false
    /** Pale lights on a dark ground, or saturated ones on a light ground. */
    var isDark = true
        set(value) {
            if (field == value) return
            field = value
            shaders = emptyList()
            invalidate()
        }

    private class Beam(isOut: Boolean) {
        val bright = Spring(0f, 200f, 28f)
        val reach = Spring(if (isOut) 1f else TUCKED, 420f, 24f)
    }

    private var beams = emptyList<Beam>()
    private var shaders = emptyList<Shader>()
    private var cut = ShotMark.small
    private var wasOut = false
    private var last = 0L
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG)

    init {
        importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_NO
    }

    /**
     * @param levels brightness of each light, from 0 to 1
     * @param isOut false keeps the lights close to the point, ready to go. Small marks stay
     *   spread out and unlit instead, because a lone point looks like a speck.
     */
    fun show(levels: List<Float>, isOut: Boolean = true) {
        val shared = ShotMark.share(levels).map { it.average().toFloat() }
        if (shared.size != beams.size) {
            cut = ShotMark.fan(shared.size, isSmall)
            shaders = emptyList()
            beams = shared.map { Beam(isOut || isSmall) }
        }
        val moves = ValueAnimator.areAnimatorsEnabled() && isAttachedToWindow
        shared.forEachIndexed { i, level ->
            val beam = beams[i]
            val goal = if (isOut) level.coerceIn(0f, 1f) else 0f
            val length = if (isOut || isSmall) 1f else TUCKED
            if (moves) {
                val after = if (isOut && !wasOut) i * .018f else 0f
                beam.bright.aim(goal, after)
                beam.reach.aim(length, after)
            } else {
                beam.bright.jump(goal)
                beam.reach.jump(length)
            }
        }
        wasOut = isOut
        last = 0
        invalidate()
    }

    override fun onDraw(canvas: Canvas) {
        val now = drawingTime
        val seconds = if (last == 0L) 0f else min(now - last, 64) / 1000f
        last = now
        if (shaders.isEmpty()) shaders = cut.lights.map(::shader)

        val bounds = cut.bounds
        val scale = min(width / bounds.width(), height / bounds.height()) * .92f // room to overshoot
        canvas.save()
        canvas.translate(width / 2f, height / 2f)
        canvas.scale(scale, scale)
        canvas.translate(-bounds.centerX(), -bounds.centerY())
        var isMoving = false
        cut.lights.forEachIndexed { i, light ->
            val beam = beams.getOrNull(i) ?: return@forEachIndexed
            beam.bright.move(seconds)
            beam.reach.move(seconds)
            if (!beam.bright.isResting || !beam.reach.isResting) isMoving = true
            canvas.save()
            canvas.scale(beam.reach.value, beam.reach.value)
            paint.shader = null
            paint.color = if (isDark) 0x33FFFFFF else 0x2B2A1670
            canvas.drawPath(light.path, paint)
            val level = beam.bright.value.coerceIn(0f, 1f)
            if (level > 0) {
                paint.shader = shaders[i]
                paint.alpha = (level * 255).toInt()
                canvas.drawPath(light.path, paint)
            }
            canvas.restore()
        }
        paint.shader = null
        paint.color = if (isDark) Color.WHITE else 0xFF3B1FA3.toInt()
        canvas.drawCircle(0f, 0f, cut.origin, paint)
        canvas.restore()
        if (isMoving) postInvalidateOnAnimation() else last = 0
    }

    private fun shader(light: ShotMark.Light) = LinearGradient(
        light.from.x, light.from.y, light.to.x, light.to.y,
        if (isDark) light.tail else light.tail and 0x8CFFFFFF.toInt(), if (isDark) light.body else light.tail,
        Shader.TileMode.CLAMP)

    private companion object {
        const val TUCKED = .2f
    }
}
