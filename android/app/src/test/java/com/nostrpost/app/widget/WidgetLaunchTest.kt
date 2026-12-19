package com.nostrpost.app.widget

import android.app.Application
import android.widget.FrameLayout
import androidx.test.core.app.ApplicationProvider
import com.nostrpost.app.MainActivity
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class WidgetLaunchTest {
    @Test fun widgetOpensComposer() {
        val app = ApplicationProvider.getApplicationContext<Application>()
        val layout = QuickPostWidgetReceiver().views(app).apply(app, FrameLayout(app))
        assertTrue(layout.performClick())
        val intent = shadowOf(app).nextStartedActivity
        assertEquals(MainActivity::class.java.name, intent.component?.className)
        assertTrue(intent.getBooleanExtra("quick_compose", false))
    }
}
