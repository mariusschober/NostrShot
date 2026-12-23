package com.nostrpost.app.composer

import android.graphics.Color
import android.graphics.Rect
import android.graphics.drawable.ColorDrawable
import android.view.View
import android.view.ViewGroup
import android.view.WindowManager
import android.widget.EditText
import android.widget.FrameLayout
import android.widget.TextView
import androidx.activity.ComponentActivity
import androidx.core.view.ViewCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import androidx.core.view.isVisible
import androidx.core.widget.doAfterTextChanged
import androidx.lifecycle.lifecycleScope
import com.nostrpost.app.R
import com.nostrpost.app.nostr.Bech32
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/** A native input surface for quick entry. The full editor owns the same ViewModel. */
internal class QuickEditor(
    private val host: ComponentActivity,
    private val model: ComposerViewModel,
    private val expand: () -> Unit,
    private val launch: (String?) -> Unit,
    /** False while another app covers the button. */
    private val mayPublish: () -> Boolean
) {
    private val root = host.layoutInflater.inflate(R.layout.quick_editor, null)
    private val sheet = root.findViewById<FrameLayout>(R.id.quick_sheet)
    private val content = sheet.getChildAt(0)
    private val editor = root.findViewById<EditText>(R.id.quick_text)
    private val send = root.findViewById<TextView>(R.id.quick_publish)
    private val audience = root.findViewById<TextView>(R.id.quick_audience)
    private val identity = root.findViewById<TextView>(R.id.quick_identity)
    private val error = root.findViewById<TextView>(R.id.quick_error)
    private val close = root.findViewById<View>(R.id.quick_close)
    private val mediaButtons = listOf(
        R.id.quick_photo to com.nostrpost.app.widget.PHOTO,
        R.id.quick_video to com.nostrpost.app.widget.VIDEO,
        R.id.quick_gallery to null
    ).map { (id, mode) ->
        root.findViewById<View>(id).apply {
            isEnabled = false
            setOnClickListener { launch(mode) }
        }
    }
    private val header = root.findViewById<View>(R.id.quick_header)
    private val glyph = host.getDrawable(R.drawable.ic_shot)!!.mutate()
    private val inputMode = host.window.attributes.softInputMode
    private val bars = WindowInsetsControllerCompat(host.window, root)
    private val hadDarkIcons = bars.isAppearanceLightStatusBars
    private var scene: ShotScene? = null
    private var author: String? = null
    private var syncing = false
    private var ready = false

    init {
        host.window.setBackgroundDrawable(ColorDrawable(Color.TRANSPARENT))
        host.window.setSoftInputMode(inputMode or WindowManager.LayoutParams.SOFT_INPUT_STATE_ALWAYS_VISIBLE)
        darkIcons(false) // What is behind the card is dimmed, so the clock has to be white.
        val density = host.resources.displayMetrics.density
        ViewCompat.setOnApplyWindowInsetsListener(root) { view, windowInsets ->
            val inset = windowInsets.getInsets(WindowInsetsCompat.Type.systemBars() or
                WindowInsetsCompat.Type.displayCutout() or WindowInsetsCompat.Type.ime())
            view.setPadding(inset.left, inset.top, inset.right, inset.bottom)
            windowInsets
        }
        root.addOnLayoutChangeListener { v, _, _, _, _, _, _, _, _ ->
            val usable = v.width - v.paddingLeft - v.paddingRight
            val width = if (usable > 620 * density) (600 * density).toInt() else -1
            if (sheet.layoutParams.width != width) {
                sheet.layoutParams = sheet.layoutParams.apply { this.width = width }
            }
            header.isVisible = v.height - v.paddingTop - v.paddingBottom > 170 * density
        }
        editor.isEnabled = false
        // While the note is on its way, reject edits to the exact text that was approved.
        editor.filters = arrayOf(android.text.InputFilter { _, _, _, dest, start, end ->
            if (!syncing && model.state.value.let { it.isPublishing || it.showSuccess }) dest.subSequence(start, end) else null
        })
        editor.doAfterTextChanged { if (!syncing) model.onContentChange(it.toString()) }
        send.setOnClickListener {
            when (problem(model.state.value)) {
                ComposerErrorAction.OPEN_SETTINGS -> expand()
                ComposerErrorAction.REMOVE_KEY -> model.removeKey()
                else -> if (mayPublish()) {
                    it.shotHaptic()
                    model.onPublishClicked()
                }
            }
        }
        root.findViewById<View>(R.id.quick_expand).setOnClickListener { expand() }
        close.setOnClickListener { dismiss() }
        root.setOnClickListener { dismiss() }
        val size = (19 * density).toInt()
        glyph.setBounds(0, 0, size, size)
        send.setCompoundDrawablesRelative(null, null, glyph, null)
        send.isEnabled = false
        send.alpha = .5f
        host.setContentView(root)
        // Drawing the lights takes a few frames, so it happens while there is time.
        host.lifecycleScope.launch {
            model.state.map { it.relays.size }.distinctUntilChanged().collect { withContext(Dispatchers.Default) { ShotArt.of(it) } }
        }
    }

    private fun problem(state: ComposerState) = state.errorAction.takeIf { state.errorMessage != null }

    fun dismiss() {
        val state = model.state.value
        when {
            state.isPublishing -> return
            state.showSuccess -> model.onDoneAfterPublish()
            else -> host.moveTaskToBack(true)
        }
    }

    fun focus() {
        if (!editor.isEnabled) return
        editor.requestFocus()
        WindowInsetsControllerCompat(host.window, editor).show(WindowInsetsCompat.Type.ime())
    }

    fun detach() {
        host.window.setSoftInputMode(inputMode)
        darkIcons(hadDarkIcons)
    }

    private fun darkIcons(isDark: Boolean) {
        bars.isAppearanceLightStatusBars = isDark
        bars.isAppearanceLightNavigationBars = isDark
    }

    fun render(state: ComposerState) {
        if (!state.loaded || !state.isSetup) return
        val busy = state.isPublishing || state.showSuccess
        mediaButtons.forEach { it.isEnabled = !busy }
        val first = !ready
        // After a success the card keeps its size: the scene covers it until the app closes.
        if (!state.showSuccess && !android.text.TextUtils.equals(editor.text, state.content)) {
            syncing = true
            editor.setText(state.content)
            editor.setSelection(state.content.length)
            syncing = false
        }
        if (author != state.pubkey) {
            author = state.pubkey
            identity.text = author?.let { runCatching { Bech32.toNpub(it) }.getOrNull() }?.let(::shortKey)
                ?: host.getString(R.string.app_name)
        }
        // The keyboard and the card stay where they are, also when the delivery fails.
        editor.isEnabled = true
        close.isEnabled = !busy
        val problem = problem(state)
        error.isVisible = problem != null && !state.showSuccess
        error.text = state.errorMessage
        val n = state.relays.size
        audience.text = host.resources.getQuantityString(R.plurals.public_relays, n, n)
        send.setText(when {
            busy -> R.string.action_publishing
            problem == ComposerErrorAction.OPEN_SETTINGS -> R.string.action_settings
            problem == ComposerErrorAction.REMOVE_KEY -> R.string.remove_key
            problem == ComposerErrorAction.RETRY -> R.string.action_retry
            else -> R.string.action_publish
        })
        send.isEnabled = !busy && (problem == ComposerErrorAction.OPEN_SETTINGS || state.content.isNotBlank())
        send.alpha = if (send.isEnabled || busy) 1f else .5f
        val icon = if (busy || problem == ComposerErrorAction.OPEN_SETTINGS || problem == ComposerErrorAction.REMOVE_KEY) null else glyph
        if (send.compoundDrawablesRelative[2] !== icon) send.setCompoundDrawablesRelative(null, null, icon, null)
        shoot(state, busy)
        if (first) {
            ready = true
            focus()
            editor.post { if (editor.isAttachedToWindow && editor.hasFocus()) host.reportFullyDrawn() }
        }
    }

    private fun shoot(state: ComposerState, busy: Boolean) {
        if (busy && scene == null) {
            scene = ShotScene(host, isCard = true, hasRoom = sheet.height > 215 * host.resources.displayMetrics.density,
                onDone = model::onDoneAfterPublish, onCancelUpload = model::cancelUpload, onClosed = ::closed)
            sheet.addView(scene, ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT)
            content.importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS
        }
        val button = Rect(0, 0, send.width, send.height)
        sheet.offsetDescendantRectToMyCoords(send, button)
        scene?.render(state, button.exactCenterX(), button.exactCenterY())
    }

    private fun closed() {
        sheet.removeView(scene)
        scene = null
        content.importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_AUTO
    }
}
