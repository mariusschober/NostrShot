package com.nostrpost.app.composer

import android.graphics.Color
import android.graphics.drawable.ColorDrawable
import android.view.HapticFeedbackConstants
import android.view.View
import android.view.WindowManager
import android.view.accessibility.AccessibilityManager
import android.widget.EditText
import android.widget.TextView
import androidx.activity.ComponentActivity
import androidx.core.view.ViewCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import androidx.core.view.isVisible
import androidx.core.widget.doAfterTextChanged
import com.nostrpost.app.R
import com.nostrpost.app.nostr.Bech32

/** A native input surface for quick entry. The full editor owns the same ViewModel. */
internal class QuickEditor(
    private val host: ComponentActivity,
    private val model: ComposerViewModel,
    private val expand: () -> Unit,
    private val launch: (String?) -> Unit
) {
    private val root = host.layoutInflater.inflate(R.layout.quick_editor, null)
    private val editor = root.findViewById<EditText>(R.id.quick_text)
    private val send = root.findViewById<TextView>(R.id.quick_publish)
    private val status = root.findViewById<TextView>(R.id.quick_status)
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
    private var author: String? = null
    private var syncing = false
    private var ready = false
    private val complete = Runnable {
        if (root.isAttachedToWindow && model.state.value.showSuccess) model.onDoneAfterPublish()
    }

    init {
        host.window.setBackgroundDrawable(ColorDrawable(Color.TRANSPARENT))
        host.window.setSoftInputMode(inputMode or WindowManager.LayoutParams.SOFT_INPUT_STATE_ALWAYS_VISIBLE)
        val sheet = root.findViewById<View>(R.id.quick_sheet)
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
        editor.filters = arrayOf(android.text.InputFilter { _, _, _, dest, start, end ->
            if (!syncing && model.state.value.isPublishing) dest.subSequence(start, end) else null
        })
        editor.doAfterTextChanged { if (!syncing) model.onContentChange(it.toString()) }
        send.setOnClickListener {
            val state = model.state.value
            it.performHapticFeedback(HapticFeedbackConstants.KEYBOARD_TAP)
            when {
                state.showSuccess -> model.onDoneAfterPublish()
                state.errorMessage != null && state.errorAction == ComposerErrorAction.OPEN_SETTINGS -> expand()
                else -> model.onPublishClicked()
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
    }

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
        root.removeCallbacks(complete)
        host.window.setSoftInputMode(inputMode)
    }

    fun render(state: ComposerState) {
        if (!state.loaded || !state.isSetup) return
        val success = state.showSuccess
        val busy = state.isPublishing
        mediaButtons.forEach { it.isEnabled = !busy && !success }
        val first = !ready
        if (!android.text.TextUtils.equals(editor.text, state.content)) {
            syncing = true
            editor.setText(state.content)
            editor.setSelection(state.content.length)
            syncing = false
        }
        if (author != state.pubkey) {
            author = state.pubkey
            identity.text = author?.let { runCatching { Bech32.toNpub(it) }.getOrNull() }
                ?.let { it.take(10) + "…" + it.takeLast(5) } ?: host.getString(R.string.app_name)
        }
        // Preserve the keyboard and sheet position across a failed delivery. While awaiting
        // a signature/receipt, reject edits to the exact text that was approved.
        editor.isEnabled = !success
        editor.isVisible = !success
        close.isEnabled = !busy
        val settings = state.errorMessage != null && state.errorAction == ComposerErrorAction.OPEN_SETTINGS
        val failedClear = success && state.errorMessage != null
        error.isVisible = state.errorMessage != null
        error.text = if (failedClear) host.getString(R.string.failed_clear) else state.errorMessage
        val n = state.relays.size
        audience.text = if (success) host.getString(R.string.status_published)
            else host.resources.getQuantityString(R.plurals.public_relays, n, n)
        val draft = when {
            state.saved -> R.string.draft_saved
            state.errorMessage != null -> R.string.draft_unsaved
            else -> R.string.draft_saving
        }
        status.isVisible = success || state.content.isNotEmpty()
        status.text = if (success) host.getString(R.string.published_on, state.publishedNote?.relayHost.orEmpty())
            else host.getString(R.string.draft_info, host.getString(draft), state.content.codePointCount(0, state.content.length))
        send.setText(when {
            failedClear -> R.string.retry_save
            success -> R.string.action_done
            busy -> R.string.action_publishing
            settings -> R.string.action_open
            state.errorMessage != null && state.errorAction == ComposerErrorAction.RETRY -> R.string.action_retry
            else -> R.string.action_publish
        })
        send.isEnabled = !busy && (success || settings || state.content.isNotBlank())
        send.alpha = if (send.isEnabled || busy) 1f else .5f
        val icon = if (success || busy || settings) null else glyph
        if (send.compoundDrawablesRelative[2] !== icon) send.setCompoundDrawablesRelative(null, null, icon, null)
        root.removeCallbacks(complete)
        if (success && state.saved) {
            val timeout = if (android.os.Build.VERSION.SDK_INT >= 29) {
                host.getSystemService(AccessibilityManager::class.java)?.getRecommendedTimeoutMillis(
                    1100, AccessibilityManager.FLAG_CONTENT_TEXT or AccessibilityManager.FLAG_CONTENT_CONTROLS)
            } else null
            root.postDelayed(complete, timeout?.toLong() ?: 1100L)
        }
        if (first) {
            ready = true
            focus()
            editor.post { if (editor.isAttachedToWindow && editor.hasFocus()) host.reportFullyDrawn() }
        }
    }
}
