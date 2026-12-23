package com.nostrpost.app.composer

import android.animation.ValueAnimator
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BlurMaskFilter
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RectF
import android.graphics.Shader
import android.graphics.SweepGradient
import android.graphics.Typeface
import android.net.Uri
import android.os.Build
import android.os.SystemClock
import android.view.Gravity
import android.view.HapticFeedbackConstants
import android.view.View
import android.view.accessibility.AccessibilityManager
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.Space
import android.widget.TextView
import android.widget.Toast
import androidx.core.view.isGone
import androidx.core.view.isVisible
import com.nostrpost.app.R
import com.nostrpost.app.ui.ShotMark
import com.nostrpost.app.ui.Spring
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sin

/** Short and crisp, like a shutter. */
internal fun View.shotHaptic() {
    performHapticFeedback(if (Build.VERSION.SDK_INT >= 34) HapticFeedbackConstants.GESTURE_THRESHOLD_ACTIVATE
        else HapticFeedbackConstants.VIRTUAL_KEY)
}

/** What a light looks like at its brightest. It is drawn once, away from the main thread. */
internal class ShotArt private constructor(val light: ShotMark.Light) {
    // It ends at the very tip. A gradient that stops earlier shows as a line.
    val shader = LinearGradient(light.from.x, light.from.y, light.to.x * 1.32f, light.to.y * 1.32f,
        intArrayOf(light.tail and 0xD9FFFFFF.toInt(), light.tail, light.body, Color.WHITE),
        floatArrayOf(0f, .36f, .68f, 1f), Shader.TileMode.CLAMP)
    /** The glow around the light. It is blurred, so a small picture is enough. */
    val glow: Bitmap
    val glowArea = RectF()

    init {
        @Suppress("DEPRECATION")
        light.path.computeBounds(glowArea, true)
        glowArea.inset(-BLUR * 2.2f, -BLUR * 2.2f)
        glow = Bitmap.createBitmap(glowArea.width().toInt(), glowArea.height().toInt(), Bitmap.Config.ARGB_8888)
        glowArea.right = glowArea.left + glow.width
        glowArea.bottom = glowArea.top + glow.height
        Canvas(glow).apply {
            translate(-glowArea.left, -glowArea.top)
            drawPath(light.path, Paint(Paint.ANTI_ALIAS_FLAG).apply {
                color = light.tail
                maskFilter = BlurMaskFilter(BLUR, BlurMaskFilter.Blur.NORMAL)
            })
        }
    }

    companion object {
        private const val BLUR = 15f
        private var count = 0
        private var art = emptyList<ShotArt>()

        /** The lights for so many relays. Call it early, so that nothing is left to do when it counts. */
        @Synchronized fun of(relays: Int): List<ShotArt> {
            val wanted = relays.coerceIn(1, ShotMark.MOST)
            if (wanted != count) {
                art = ShotMark.fan(wanted).lights.map(::ShotArt)
                count = wanted
            }
            return art
        }
    }
}

/**
 * The moment of posting. The night of the app icon opens out of the Publish button, the point flies
 * to its place and sends sparks to every relay. A light burns once its relay has the note. If nobody
 * takes it, everything goes back into the button.
 */
private class ShotView(context: Context, private val corner: Float, private val onClosed: () -> Unit) : View(context) {
    private class Beam(val art: ShotArt, isOut: Boolean) {
        val reach = Spring(if (isOut) 1f else 0f, 330f, 21f)
        val bright = Spring(0f, 260f, 26f)
        val flare = Spring(0f, 60f, 12f)
        var isWaiting = true
    }

    /** Where the mark stands. */
    val stage = RectF()
    private var fromX = 0f
    private var fromY = 0f
    private var cut = ShotMark.full
    private var beams = emptyList<Beam>()
    private var night: Shader? = null
    private val spread = Spring(0f, 190f, 27f)
    /** 1 while the point waits in its ring for the upload, and how far the ring is filled. */
    private val load = Spring(0f, 170f, 25f)
    private val fill = Spring(0f, 90f, 19f)
    private val ring = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.STROKE
        strokeCap = Paint.Cap.ROUND
    }
    private val ringColors = SweepGradient(0f, 0f, intArrayOf(0xFF8A3DFF.toInt(), 0xFFB835FF.toInt(),
        0xFFF03BD0.toInt(), 0xFFFFC4F1.toInt(), Color.WHITE), null)
    private var isLoading = false
    private var isOpen = false
    private var isClosing = false
    private var last = 0L
    private var began = 0L
    private val frame = Path()
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG or Paint.DITHER_FLAG)

    init {
        importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_NO
    }

    fun open(x: Float, y: Float) {
        fromX = x
        fromY = y
        isOpen = true
        isClosing = false
        began = SystemClock.uptimeMillis()
        if (ValueAnimator.areAnimatorsEnabled()) spread.aim(1f) else spread.jump(1f)
        if (!isLoading) beams.forEachIndexed(::send)
        redraw()
    }

    /**
     * A note with a photo cannot leave before the photo has its place. Until then the point waits in
     * a ring, and no light goes out.
     *
     * @param percent of the upload, or null once the note itself may leave
     */
    fun load(percent: Int?) {
        if (percent == null && !isLoading) return
        val moves = ValueAnimator.areAnimatorsEnabled()
        if (percent != null) {
            if (!isLoading) {
                load.jump(1f)
                fill.jump(0f)
            }
            if (moves) fill.aim(percent / 100f) else fill.jump(percent / 100f)
        } else {
            if (moves) load.aim(0f) else load.jump(0f)
            if (isOpen) beams.forEachIndexed(::send)
        }
        isLoading = percent != null
        redraw()
    }

    private fun send(index: Int, beam: Beam) {
        // The leader goes first, its neighbours follow.
        if (ValueAnimator.areAnimatorsEnabled()) beam.reach.aim(1f, .12f + abs(index - beams.size / 2) * .03f)
        else beam.reach.jump(1f)
    }

    fun show(lights: List<RelayLight>) {
        val groups = ShotMark.share(lights.ifEmpty { listOf(RelayLight.WAITING) })
        if (groups.size != beams.size) {
            val isOut = beams.isNotEmpty()
            cut = ShotMark.fan(groups.size)
            beams = ShotArt.of(groups.size).map { Beam(it, isOut) }
            if (isOpen && !isLoading) beams.forEachIndexed(::send)
        }
        val moves = ValueAnimator.areAnimatorsEnabled()
        groups.forEachIndexed { i, group ->
            val beam = beams[i]
            val level = group.count { it == RelayLight.ACCEPTED }.toFloat() / group.size
            beam.isWaiting = moves && group.any { it == RelayLight.WAITING }
            if (!moves) beam.bright.jump(level)
            else if (level != beam.bright.goal) {
                if (level > beam.bright.goal) {
                    beam.flare.jump(1f)
                    beam.flare.aim(0f)
                }
                beam.bright.aim(level)
            }
        }
        redraw()
    }

    fun close() {
        isOpen = false
        isClosing = true
        isLoading = false
        load.aim(0f)
        for (beam in beams) {
            beam.isWaiting = false
            beam.reach.aim(0f)
            beam.bright.aim(0f)
        }
        if (ValueAnimator.areAnimatorsEnabled()) spread.aim(0f) else spread.jump(0f)
        redraw()
    }

    private fun redraw() {
        last = 0
        invalidate()
    }

    override fun onSizeChanged(w: Int, h: Int, oldw: Int, oldh: Int) {
        night = LinearGradient(0f, 0f, 0f, h.toFloat(), NIGHT_TOP, NIGHT_BOTTOM, Shader.TileMode.CLAMP)
        frame.reset()
        frame.addRoundRect(0f, 0f, w.toFloat(), h.toFloat(), corner, corner, Path.Direction.CW)
    }

    override fun onDraw(canvas: Canvas) {
        val now = SystemClock.uptimeMillis()
        val seconds = if (last == 0L) 0f else min(now - last, 48) / 1000f
        last = now
        spread.move(seconds)
        load.move(seconds)
        fill.move(seconds)
        val progress = spread.value.coerceIn(0f, 1f)
        if (!isOpen && progress < .004f) {
            spread.jump(0f)
            if (isClosing) post(onClosed)
            isClosing = false
            return
        }
        canvas.save()
        if (corner > 0) canvas.clipPath(frame)
        paint.shader = night
        paint.alpha = 255
        if (progress >= 1f) canvas.drawPaint(paint)
        else {
            val far = hypot(max(fromX, width - fromX), max(fromY, height - fromY)) * progress
            canvas.drawCircle(fromX, fromY, far, paint)
            // The violet of the button darkens into the night while it spreads.
            paint.shader = null
            paint.color = 0xFF7A45F5.toInt()
            paint.alpha = (255 * (1 - progress * 1.5f)).toInt().coerceIn(0, 255)
            canvas.drawCircle(fromX, fromY, far, paint)
        }

        val bounds = cut.bounds
        val scale = min(stage.width() / bounds.width(), stage.height() / bounds.height())
        val wait = load.value.coerceAtLeast(0f)
        val homeX = stage.centerX() - bounds.centerX() * scale * (1 - wait)
        val homeY = stage.centerY() - bounds.centerY() * scale * (1 - wait)
        // The point leaves the button at once and arrives before the night is complete.
        val travel = 1 - (1 - min(progress * 1.25f, 1f)).let { it * it * it }
        canvas.translate(fromX + (homeX - fromX) * travel, fromY + (homeY - fromY) * travel)
        if (wait > .01f) drawRing(canvas, wait)
        canvas.scale(scale, scale)
        var isMoving = !spread.isResting || !load.isResting || !fill.isResting
        for (i in beams.indices) if (draw(canvas, beams[i], i, now, seconds)) isMoving = true
        paint.shader = null
        paint.color = Color.WHITE
        canvas.drawCircle(0f, 0f, cut.origin * min(1f, progress * 3) * (1 + wait), paint)
        canvas.restore()
        if (isMoving) postInvalidateOnAnimation() else last = 0
    }

    private fun drawRing(canvas: Canvas, size: Float) {
        val radius = stage.width() * .3f * size
        ring.strokeWidth = stage.width() * .036f * size
        ring.shader = null
        ring.color = 0x30FFFFFF
        canvas.drawCircle(0f, 0f, radius, ring)
        if (fill.value < .004f) return
        ring.shader = ringColors
        ring.alpha = 255
        canvas.save()
        canvas.rotate(-94f) // so that the round start does not reach back into the white end
        canvas.drawArc(-radius, -radius, radius, radius, 4f, 360 * fill.value.coerceAtMost(1f), false, ring)
        canvas.restore()
    }

    /** Returns whether this light needs another frame. */
    private fun draw(canvas: Canvas, beam: Beam, index: Int, now: Long, seconds: Float): Boolean {
        beam.reach.move(seconds)
        beam.bright.move(seconds)
        beam.flare.move(seconds)
        val length = beam.reach.value
        val level = beam.bright.value.coerceIn(0f, 1f)
        val light = beam.art.light
        if (length > .01f) {
            canvas.save()
            canvas.scale(length, length)
            paint.shader = null
            if (level > 0) {
                paint.color = Color.BLACK
                paint.alpha = (255 * min(1f, level * .6f + beam.flare.value.coerceAtLeast(0f) * .4f)).toInt()
                canvas.drawBitmap(beam.art.glow, null, beam.art.glowArea, paint)
            }
            paint.color = 0x38FFFFFF
            canvas.drawPath(light.path, paint)
            if (level > 0) {
                paint.shader = beam.art.shader
                paint.alpha = (level * 255).toInt()
                canvas.drawPath(light.path, paint)
            }
            if (beam.isWaiting) spark(canvas, light, ((now - began) / 900f + index * .37f) % 1f)
            canvas.restore()
        }
        return beam.isWaiting && !isLoading || !beam.reach.isResting || !beam.bright.isResting || !beam.flare.isResting
    }

    /** One try on its way to a relay that has not answered yet. */
    private fun spark(canvas: Canvas, light: ShotMark.Light, time: Float) {
        val t = (time * time * (3 - 2 * time)).toDouble()
        val at = light.point(t)
        paint.shader = null
        paint.color = Color.WHITE
        paint.alpha = (235 * sin(PI * time)).toInt()
        canvas.drawCircle(at.x.toFloat(), -at.y.toFloat(), (light.radius(t) * .55 + 1).toFloat(), paint)
    }

    private companion object {
        const val NIGHT_TOP = 0xFF4A22B8.toInt()
        const val NIGHT_BOTTOM = 0xFF0B0520.toInt()
    }
}

/**
 * The whole scene: the shot, what is happening in words, and the link to the note.
 *
 * It covers the full editor, or only the card of the quick editor. The editor stays underneath, so
 * a note that nobody took is still there, unchanged.
 */
internal class ShotScene(
    context: Context,
    private val isCard: Boolean,
    /** A low card has no space for the link to the note. */
    private val hasRoom: Boolean = true,
    private val onDone: () -> Unit,
    onCancelUpload: () -> Unit,
    onClosed: () -> Unit
) : FrameLayout(context) {
    private val dp = resources.displayMetrics.density
    private val shot = ShotView(context, if (isCard) 30 * dp else 0f, onClosed)
    private val stage = Space(context)
    private val title = words(if (isCard) 20f else 30f, Color.WHITE).apply {
        typeface = Typeface.create("sans-serif-medium", Typeface.NORMAL)
        accessibilityLiveRegion = ACCESSIBILITY_LIVE_REGION_POLITE
    }
    private val detail = words(if (isCard) 14f else 17f, 0xD0FFFFFF.toInt())
    private val copy = button(R.string.action_copy_link, ::copyLink)
    private val view = button(R.string.action_open, ::openLink)
    private val save = button(R.string.retry_save) { onDone() }
    private val stop = button(R.string.action_cancel, onCancelUpload)
    private val actions = LinearLayout(context).apply { gravity = Gravity.CENTER }
    private val column = LinearLayout(context).apply {
        orientation = LinearLayout.VERTICAL
        gravity = Gravity.CENTER
    }

    private var isOpen = false
    private var postedAt = 0L
    private var accepted = 0
    private var note: PublishedNote? = null
    private var isLeaving = false
    private var hadAll = false
    private val leave = Runnable { onDone() }

    init {
        isClickable = true // Nothing underneath may be touched.
        addView(shot, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
        column.addView(stage, LinearLayout.LayoutParams(0, 0))
        column.addView(title, row(if (isCard) 10 else 34))
        column.addView(detail, row(if (isCard) 1 else 6))
        for (button in listOf(copy, view, save, stop)) actions.addView(button, LinearLayout.LayoutParams(
            LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT).apply { setMargins((5 * dp).toInt(), 0, (5 * dp).toInt(), 0) })
        column.addView(actions, row(if (isCard) 6 else 30))
        column.alpha = 0f
        addView(column, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
        setOnClickListener {
            // The second half of a double tap on Publish must not close what it opened.
            if (note != null && !save.isVisible && SystemClock.uptimeMillis() - postedAt > 700) onDone()
        }
    }

    private fun row(space: Int) = LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT)
        .apply { topMargin = (space * dp).toInt() }

    private fun words(size: Float, ink: Int) = TextView(context).apply {
        textSize = size
        setTextColor(ink)
        gravity = Gravity.CENTER
        setPadding((20 * dp).toInt(), 0, (20 * dp).toInt(), 0)
    }

    private fun button(label: Int, action: () -> Unit) = words(16f, Color.WHITE).apply {
        setText(label)
        typeface = Typeface.create("sans-serif-medium", Typeface.NORMAL)
        setBackgroundResource(R.drawable.scene_button)
        minHeight = (50 * dp).toInt()
        minWidth = (104 * dp).toInt()
        isFocusable = true
        setOnClickListener { action() }
    }

    override fun onMeasure(widthSpec: Int, heightSpec: Int) {
        if (isCard && MeasureSpec.getMode(heightSpec) != MeasureSpec.EXACTLY) {
            // The card keeps the height of its editor. It asks again once that is known.
            setMeasuredDimension(MeasureSpec.getSize(widthSpec), 0)
            return
        }
        val w = MeasureSpec.getSize(widthSpec)
        val h = MeasureSpec.getSize(heightSpec)
        val side = if (isCard) min(w * .4f, (h - (if (actions.isGone) 70 else 125) * dp) * .9f).coerceAtLeast(0f)
            else minOf(w * .62f, h * .36f, 290 * dp)
        stage.layoutParams.width = side.toInt()
        stage.layoutParams.height = side.toInt()
        super.onMeasure(widthSpec, heightSpec)
    }

    override fun onLayout(changed: Boolean, left: Int, top: Int, right: Int, bottom: Int) {
        super.onLayout(changed, left, top, right, bottom)
        shot.stage.set(stage.left.toFloat(), stage.top.toFloat(), stage.right.toFloat(), stage.bottom.toFloat())
        shot.invalidate()
    }

    /** @param x and [y]: the middle of the Publish button in this view. */
    fun render(state: ComposerState, x: Float, y: Float) {
        if (!state.isPublishing && !state.showSuccess) {
            if (isOpen) close(state)
            return
        }
        val percent = if (state.isPublishing && state.media != null && !state.uploaded) state.uploadPercent ?: 0 else null
        shot.show(state.lights)
        shot.load(percent)
        if (!isOpen) {
            isOpen = true
            postedAt = 0
            accepted = 0
            note = null
            isLeaving = false
            hadAll = false
            shot.open(x, y)
            column.animate().alpha(1f).setStartDelay(130).setDuration(200)
        }
        if (state.accepted > accepted) {
            accepted = state.accepted
            performHapticFeedback(HapticFeedbackConstants.CLOCK_TICK)
        }
        val total = state.lights.size
        // Said once. Nobody wants to hear every percent.
        title.accessibilityLiveRegion = if (percent == null || percent == 0) ACCESSIBILITY_LIVE_REGION_POLITE
            else ACCESSIBILITY_LIVE_REGION_NONE
        title.show(when {
            state.showSuccess -> context.getString(R.string.status_published)
            percent != null -> context.getString(R.string.status_uploading, percent)
            else -> context.getString(R.string.status_sending)
        })
        val isUnsaved = state.showSuccess && state.errorMessage != null
        detail.show(when {
            isUnsaved -> context.getString(R.string.failed_clear)
            percent != null -> context.getString(R.string.status_uploading_to, state.uploadServer?.destination.orEmpty())
            else -> resources.getQuantityString(R.plurals.relays_accepted, total, state.accepted, total)
        })
        actions.visibility = when {
            isUnsaved || percent != null -> VISIBLE
            !hasRoom -> GONE
            state.showSuccess -> VISIBLE
            else -> INVISIBLE // The space is there from the start, so nothing jumps when the link arrives.
        }
        copy.isVisible = !isUnsaved && percent == null
        view.isVisible = !isUnsaved && percent == null
        stop.isVisible = percent != null
        save.isVisible = isUnsaved
        if (state.showSuccess && note == null) {
            note = state.publishedNote
            postedAt = SystemClock.uptimeMillis()
            performHapticFeedback(if (Build.VERSION.SDK_INT >= 30) HapticFeedbackConstants.CONFIRM
                else HapticFeedbackConstants.VIRTUAL_KEY)
        }
        // It closes by itself, but only once the sent text is out of the stored draft. It waits a
        // moment for the last lights, and not for a relay that never answers.
        if (state.showSuccess && state.saved && !isUnsaved) {
            val hasAll = state.lights.none { it == RelayLight.WAITING }
            val seen = (SystemClock.uptimeMillis() - postedAt).toInt()
            if (!isLeaving) stayFor(if (hasAll) 1400 else 2400)
            else if (hasAll && !hadAll) stayFor(max(900, 1400 - seen))
            hadAll = hasAll
        }
    }

    private fun stayFor(millis: Int) {
        removeCallbacks(leave)
        isLeaving = true
        val time = if (Build.VERSION.SDK_INT < 29) millis
            else context.getSystemService(AccessibilityManager::class.java)?.getRecommendedTimeoutMillis(millis,
                AccessibilityManager.FLAG_CONTENT_TEXT or AccessibilityManager.FLAG_CONTENT_CONTROLS) ?: millis
        postDelayed(leave, time.toLong())
    }

    private fun close(state: ComposerState) {
        isOpen = false
        isLeaving = false
        removeCallbacks(leave)
        column.animate().alpha(0f).setStartDelay(0).setDuration(90)
        if (state.errorMessage != null) {
            if (Build.VERSION.SDK_INT >= 30) performHapticFeedback(HapticFeedbackConstants.REJECT)
        } else if (state.publishedNote != null && note == null) {
            // Text shared from another app is already waiting in the editor, so say it in passing.
            Toast.makeText(context, R.string.status_published, Toast.LENGTH_SHORT).show()
        }
        shot.close()
    }

    override fun onDetachedFromWindow() {
        removeCallbacks(leave)
        super.onDetachedFromWindow()
    }

    private fun TextView.show(text: String) {
        if (this.text.toString() != text) this.text = text
    }

    private fun copyLink() {
        val link = note?.url ?: return
        context.getSystemService(ClipboardManager::class.java)
            ?.setPrimaryClip(ClipData.newPlainText(context.getString(R.string.app_name), link))
        copy.setText(R.string.copied_link)
        stayFor(1000)
    }

    private fun openLink() {
        val link = note?.url ?: return
        try {
            context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(link)).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
            stayFor(300)
        } catch (_: Exception) {
            Toast.makeText(context, R.string.no_app_for_link, Toast.LENGTH_SHORT).show()
        }
    }
}
