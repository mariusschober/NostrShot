package com.nostrpost.app.widget

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.Context
import android.content.Intent
import android.widget.RemoteViews
import com.nostrpost.app.MainActivity
import com.nostrpost.app.R

const val PHOTO = "com.nostrpost.app.PHOTO"
const val VIDEO = "com.nostrpost.app.VIDEO"

class PhotoWidget : CaptureWidget(PHOTO, R.layout.widget_photo)
class VideoWidget : CaptureWidget(VIDEO, R.layout.widget_video)

abstract class CaptureWidget(private val mode: String, private val layout: Int) : AppWidgetProvider() {
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        manager.updateAppWidget(ids, views(context))
    }

    internal fun views(context: Context): RemoteViews {
        val intent = Intent(context, MainActivity::class.java).setAction(mode)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)
        val launch = PendingIntent.getActivity(context, 0, intent, PendingIntent.FLAG_IMMUTABLE)
        return RemoteViews(context.packageName, layout).apply {
            setOnClickPendingIntent(R.id.capture, launch)
        }
    }
}
