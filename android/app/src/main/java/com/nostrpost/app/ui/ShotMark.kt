package com.nostrpost.app.ui

import android.graphics.Path
import android.graphics.PointF
import android.graphics.RectF
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.roundToInt
import kotlin.math.sin

/**
 * One point sends out many independent lights: you, and the relays you chose.
 *
 * These are the numbers of `mac/Sources/NostrBar/UI/ShotMark.swift`, from which the app icon is
 * drawn too. A test keeps the two files in step. The point lies at zero and y counts downwards.
 */
internal object ShotMark {
    /** A light leaves the point at [angle] degrees (0 = right, 90 = up). */
    class Light(
        val angle: Double, val length: Double, val bend: Double, val width: Double,
        /** Saturated tail and pale body. The tip is always white. */
        tail: Int, body: Int,
        val start: Double = 14.0, val tailWidth: Double = .5, val nose: Double = 3.0
    ) {
        val tail = tail or OPAQUE
        val body = body or OPAQUE
        private val turn = Math.toRadians(angle)
        private val first = P(cos(turn) * start, sin(turn) * start)
        private val last = P(cos(turn) * length, sin(turn) * length)
        private val middle = ((length - start) * .52).let {
            P(first.x + it * cos(turn) + bend * sin(turn), first.y + it * sin(turn) - bend * cos(turn))
        }
        val from = PointF(first.x.toFloat(), -first.y.toFloat())
        val to = PointF(last.x.toFloat(), -last.y.toFloat())
        val path: Path = outline(this)

        /** The bent line this light follows, from its tail (0) to its tip (1). */
        fun point(t: Double) = (1 - t).let { u ->
            P(u * u * first.x + 2 * u * t * middle.x + t * t * last.x, u * u * first.y + 2 * u * t * middle.y + t * t * last.y)
        }

        fun direction(t: Double): P {
            val dx = 2 * (1 - t) * (middle.x - first.x) + 2 * t * (last.x - middle.x)
            val dy = 2 * (1 - t) * (middle.y - first.y) + 2 * t * (last.y - middle.y)
            val length = max(hypot(dx, dy), 1e-6)
            return P(dx / length, dy / length)
        }

        fun radius(t: Double) = (tailWidth + (width - tailWidth) * (t * t * (3 - 2 * t)).pow(1.25)) / 2
    }

    /** A place in the space of the Mac definition, where y counts upwards. */
    class P(val x: Double, val y: Double)

    /** A drawable version of the mark. Its outlines are built once and reused. */
    class Cut(val origin: Float, val lights: List<Light>) {
        val bounds = RectF(-origin, -origin, origin, origin).apply {
            val each = RectF()
            for (light in lights) {
                @Suppress("DEPRECATION")
                light.path.computeBounds(each, true)
                union(each)
            }
        }
    }

    private const val OPAQUE = 0xFF shl 24

    /** The full mark, for 24 dp and up. */
    val full = Cut(6.6f, listOf(
        Light(86.0, 50.0, -5.0, 8.5, 0x5B4BFF, 0xBDB6FF),
        Light(68.0, 72.0, -7.0, 11.0, 0x8A3DFF, 0xD6BCFF),
        Light(47.0, 122.0, -7.0, 16.0, 0xB835FF, 0xEDBEFF),
        Light(29.0, 78.0, -6.0, 11.0, 0xF03BD0, 0xFFC4F1),
        Light(10.0, 54.0, -4.0, 8.5, 0x3E7BFF, 0xB9DCFF)
    ))

    /** Fewer, stronger lights that stay separate at the size of a letter. */
    val small = Cut(11f, listOf(
        Light(73.0, 84.0, -8.0, 18.0, 0x8A3DFF, 0xD6BCFF, 24.0, 5.0, 1.6),
        Light(45.0, 122.0, -8.0, 21.0, 0xB835FF, 0xEDBEFF, 24.0, 5.0, 1.6),
        Light(17.0, 86.0, -6.0, 18.0, 0x3E7BFF, 0xB9DCFF, 24.0, 5.0, 1.6)
    ))

    /** The most lights that still read as single ones. */
    const val MOST = 12
    private val palette = listOf(0x5B4BFF to 0xBDB6FF, 0x8A3DFF to 0xD6BCFF, 0xB835FF to 0xEDBEFF,
        0xF03BD0 to 0xFFC4F1, 0x3E7BFF to 0xB9DCFF)
    private val fans = arrayOfNulls<Cut>(2 * MOST)

    /** The mark with one light for each relay. Five relays give the app icon. */
    @Synchronized fun fan(count: Int, small: Boolean = false): Cut {
        val lights = count.coerceIn(1, MOST)
        val slot = lights - 1 + if (small) MOST else 0
        return fans[slot] ?: makeFan(lights, small).also { fans[slot] = it }
    }

    /** One group for each light. Above [MOST] relays, neighbours share one. */
    fun <T> share(all: List<T>): List<List<T>> = if (all.size <= MOST) all.map(::listOf)
        else List(MOST) { all.subList(it * all.size / MOST, (it + 1) * all.size / MOST) }

    private fun makeFan(count: Int, small: Boolean): Cut {
        if (count == 5 && !small) return full
        if (count == 3 && small) return this.small
        val leader = count / 2
        // Two lights across the whole quarter would look like the hands of a clock.
        val first = if (count == 2) 74.0 else if (small) 80.0 else 88.0
        val last = if (count == 2) 38.0 else if (small) 12.0 else 8.0
        val step = if (count == 1) 0.0 else (first - last) / (count - 1)
        return Cut(if (small) 11f else 6.6f, List(count) { index ->
            val distance = abs(index - leader)
            // Neighbours alternate in length, so that many lights still read as single ones.
            val length = if (distance == 0) 122.0
                else max(54.0, 94.0 - 9 * distance) + if (distance % 2 == 0) 9 else -9
            val room = if (step == 0.0) 21.0 else Math.toRadians(step) * length * .72
            val place = if (count == 1) .5 else if (count == 2) .25 + .5 * index else index.toDouble() / (count - 1)
            val (tail, body) = palette[(place * 4).roundToInt()]
            val width = if (distance == 0) { if (small) 21.0 else 16.0 } else if (small) 18.0 else 11.0
            Light(if (count == 1) 47.0 else first - step * index, length, -5.5, min(width, room), tail, body,
                if (small) 24.0 else 14.0, if (small) 4.0 else .5, if (small) 1.6 else 3.0)
        })
    }

    /** A stroke that widens along a bent line and ends in a streamlined nose. */
    private fun outline(light: Light): Path {
        /** One edge of the stroke; [side] is 1 or -1. */
        fun edge(t: Double, side: Int): P {
            val center = light.point(t)
            val along = light.direction(t)
            val radius = light.radius(t)
            return P(center.x - side * along.y * radius, center.y + side * along.x * radius)
        }
        fun slope(t: Double, side: Int): P {
            val a = max(t - 1e-4, 0.0)
            val b = min(t + 1e-4, 1.0)
            val p = edge(a, side)
            val q = edge(b, side)
            return P((q.x - p.x) / (b - a), (q.y - p.y) / (b - a))
        }

        val path = Path()
        fun curve(a: P, b: P, c: P) = path.cubicTo(a.x.toFloat(), -a.y.toFloat(), b.x.toFloat(), -b.y.toFloat(),
            c.x.toFloat(), -c.y.toFloat())
        fun follow(side: Int, a: Double, b: Double) {
            val p = edge(a, side)
            val q = edge(b, side)
            val s = slope(a, side)
            val e = slope(b, side)
            val k = (b - a) / 3
            curve(P(p.x + s.x * k, p.y + s.y * k), P(q.x - e.x * k, q.y - e.y * k), q)
        }
        /** Half an ellipse around the end at [t], stretched along the stroke. */
        fun cap(t: Double, a: P, b: P, stretch: Double) {
            val center = light.point(t)
            val along = light.direction(t)
            val u = P(along.x * light.radius(t) * stretch, along.y * light.radius(t) * stretch)
            val v = P(a.x - center.x, a.y - center.y)
            val top = P(center.x + u.x, center.y + u.y)
            val k = .5523
            curve(P(a.x + u.x * k, a.y + u.y * k), P(top.x + v.x * k, top.y + v.y * k), top)
            curve(P(top.x - v.x * k, top.y - v.y * k), P(b.x + u.x * k, b.y + u.y * k), b)
        }

        val steps = 5
        edge(0.0, 1).let { path.moveTo(it.x.toFloat(), -it.y.toFloat()) }
        for (i in 0 until steps) follow(1, i.toDouble() / steps, (i + 1.0) / steps)
        cap(1.0, edge(1.0, 1), edge(1.0, -1), light.nose)
        for (i in steps downTo 1) follow(-1, i.toDouble() / steps, (i - 1.0) / steps)
        cap(0.0, edge(0.0, -1), edge(0.0, 1), -1.0)
        path.close()
        return path
    }
}
