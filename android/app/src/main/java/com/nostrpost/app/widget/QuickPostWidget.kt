package com.nostrpost.app.widget

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.util.SizeF
import android.widget.RemoteViews
import com.nostrpost.app.MainActivity
import com.nostrpost.app.R
import com.nostrpost.app.storage.Preferences
import kotlinx.coroutines.*
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock

/** Never send note text, author information or a publish action to the launcher. */
class QuickPostWidgetReceiver : AppWidgetProvider() {
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) =
        updateAsync(context, manager, ids)

    override fun onAppWidgetOptionsChanged(
        context: Context, manager: AppWidgetManager, id: Int, options: Bundle
    ) = updateAsync(context, manager, intArrayOf(id))

    private fun updateAsync(context: Context, manager: AppWidgetManager, ids: IntArray) {
        val pending = goAsync()
        val app = context.applicationContext
        CoroutineScope(Dispatchers.IO).launch {
            try {
                withTimeoutOrNull(7000) { refresh(app, manager, ids) }
            } finally {
                pending?.finish()
            }
        }
    }

    private fun responsive(context: Context, options: Bundle, draft: Boolean): RemoteViews {
        if (Build.VERSION.SDK_INT >= 31) {
            @Suppress("DEPRECATION")
            val sizes = options.getParcelableArrayList<SizeF>(AppWidgetManager.OPTION_APPWIDGET_SIZES)
            if (!sizes.isNullOrEmpty()) {
                // Android selects the largest fitting layout, including on orientation changes.
                return RemoteViews(mapOf(
                    SizeF(40f, 40f) to views(context, draft = draft),
                    SizeF(106f, 40f) to views(context, 106, 48, draft),
                    SizeF(210f, 46f) to views(context, 210, 48, draft),
                    SizeF(210f, 105f) to views(context, 210, 105, draft)
                ))
            }
        }
        // Older launchers give the portrait and landscape bounds instead of a size list.
        val w = options.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH, 56)
        val h = options.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT, 56)
        val portrait = views(context, w, options.getInt(AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT, h), draft)
        val landscape = views(context, options.getInt(AppWidgetManager.OPTION_APPWIDGET_MAX_WIDTH, w), h, draft)
        return RemoteViews(landscape, portrait)
    }

    internal fun views(context: Context, width: Int = 56, height: Int = 56, draft: Boolean = false): RemoteViews {
        val layout = when {
            width >= 210 && height >= 105 -> R.layout.widget_card
            width >= 210 -> R.layout.widget_bar
            width >= 106 -> R.layout.widget_pill
            else -> R.layout.widget_preview
        }
        val intent = Intent(context, MainActivity::class.java).apply {
            action = Intent.ACTION_VIEW
            putExtra("quick_compose", true)
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_NO_ANIMATION
        }
        val open = PendingIntent.getActivity(context, 0, intent,
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        return RemoteViews(context.packageName, layout).apply {
            setOnClickPendingIntent(R.id.quick_post, open)
            setContentDescription(R.id.quick_post, context.getString(
                if (draft) R.string.widget_continue else R.string.cd_new_post))
            // Launchers may reapply actions onto an existing row. Reset both states explicitly.
            if (layout != R.layout.widget_preview) {
                val prompt = when {
                    layout == R.layout.widget_pill -> if (draft) R.string.widget_resume else R.string.widget_short
                    draft && layout == R.layout.widget_card -> R.string.widget_writing
                    draft -> R.string.widget_continue
                    else -> R.string.composer_hint
                }
                setTextViewText(R.id.prompt, context.getString(prompt))
                if (layout == R.layout.widget_card) {
                    setTextViewText(R.id.widget_status, context.getString(
                        if (draft) R.string.draft_saved else R.string.app_name))
                    setTextViewText(R.id.widget_action, context.getString(
                        if (draft) R.string.widget_review else R.string.widget_short))
                }
            }
        }
    }

    companion object {
        private val updates = Mutex()
        private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
        fun draftChanged(context: Context) {
            val app = context.applicationContext
            scope.launch {
                try {
                    refreshInstalled(app)
                } catch (_: RuntimeException) {
                    // Android may be restarting the launcher.
                }
            }
        }

        private suspend fun refreshInstalled(context: Context) {
            val manager = AppWidgetManager.getInstance(context) ?: return
            val ids = manager.getAppWidgetIds(ComponentName(context, QuickPostWidgetReceiver::class.java))
            if (ids.isNotEmpty()) refresh(context, manager, ids)
        }

        private suspend fun refresh(app: Context, manager: AppWidgetManager, ids: IntArray) {
            try {
                updates.withLock {
                    val draft = Preferences(app).getDraftOnce().isNotBlank()
                    val receiver = QuickPostWidgetReceiver()
                    for (id in ids) {
                        val options = manager.getAppWidgetOptions(id)
                        manager.updateAppWidget(id, receiver.responsive(app, options, draft))
                    }
                }
            } catch (e: CancellationException) {
                throw e
            } catch (_: RuntimeException) {
                // The host may disappear during a resize. Never fail a draft save.
            }
        }
    }
}
