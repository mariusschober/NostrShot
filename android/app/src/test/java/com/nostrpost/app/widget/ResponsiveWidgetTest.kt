package com.nostrpost.app.widget

import android.app.Application
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.Shader
import android.view.View
import android.widget.FrameLayout
import android.widget.RemoteViews
import android.widget.TextView
import androidx.test.core.app.ApplicationProvider
import com.nostrpost.app.MainActivity
import com.nostrpost.app.R
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

@GraphicsMode(GraphicsMode.Mode.NATIVE)
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], qualifiers = "xhdpi")
class ResponsiveWidgetTest {
    private val app = ApplicationProvider.getApplicationContext<Application>()
    private val receiver = QuickPostWidgetReceiver()

    @Test fun everyLayoutOpensOnlyTheEditorAndClearsOldDraftLabels() {
        for ((width, height) in listOf(56 to 56, 128 to 56, 240 to 56, 240 to 112)) {
            val view = receiver.views(app, width, height, true).apply(app, FrameLayout(app))
            assertEquals("Continue draft", view.contentDescription)
            assertTrue(view.performClick())
            val intent = shadowOf(app).nextStartedActivity
            assertEquals(MainActivity::class.java.name, intent.component?.className)
            assertEquals(setOf("quick_compose"), intent.extras!!.keySet())
            assertTrue(intent.getBooleanExtra("quick_compose", false))
            receiver.views(app, width, height, false).reapply(app, view)
            assertEquals("New Nostr post", view.contentDescription)
            if (width > 100) {
                val text = view.findViewById<TextView>(R.id.prompt)
                assertEquals(if (width < 200) "Write" else "What’s on your mind?", text.text.toString())
            }
            if (height > 100) assertEquals("Write", view.findViewById<TextView>(R.id.widget_action).text.toString())
        }
    }

    @Test fun measuredWidgetLayouts() {
        val bitmap = Bitmap.createBitmap(720, 940, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        canvas.drawPaint(Paint().apply {
            shader = LinearGradient(0f,0f,720f,780f,0xffd0d5ff.toInt(),0xff7579a9.toInt(),Shader.TileMode.CLAMP)
        })
        fun draw(x: Int, y: Int, w: Int, h: Int, draft: Boolean = false,
                 views: RemoteViews = receiver.views(app, w, h, draft)) {
            val view = views.apply(app, FrameLayout(app))
            fun exact(dp: Int) = View.MeasureSpec.makeMeasureSpec(dp*2, View.MeasureSpec.EXACTLY)
            view.measure(exact(w), exact(h))
            view.layout(0, 0, w*2, h*2)
            view.findViewById<TextView>(R.id.prompt)?.let {
                assertTrue(it.height > 0 && it.layout.getEllipsisCount(0) == 0)
            }
            canvas.save()
            canvas.translate(x*2f, y*2f)
            view.draw(canvas)
            canvas.restore()
        }
        draw(24, 24, 68, 68)
        draw(110, 24, 154, 68)
        draw(24, 113, 312, 68)
        draw(24, 202, 312, 156, true)
        draw(24, 379, 68, 68, views = PhotoWidget().views(app))
        draw(110, 379, 68, 68, views = VideoWidget().views(app))
        System.getenv("NOSTR_SCREENSHOTS")?.let { dir ->
            java.io.File(dir, "Nostr-Shot-widgets.png").outputStream().use {
                bitmap.compress(Bitmap.CompressFormat.PNG, 100, it)
            }
        }
    }
}
