package com.nostrpost.app

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.drawable.AdaptiveIconDrawable
import androidx.test.core.app.ApplicationProvider
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [34])
class LauncherIconTest {
    @Test fun adaptiveIconAndThemedLayerRenderAtLauncherSize() {
        val app = ApplicationProvider.getApplicationContext<Context>()
        assertEquals("Nostr Shot", app.getString(R.string.app_name))
        for (res in listOf(R.mipmap.ic_launcher, R.mipmap.ic_launcher_round)) {
            val icon = app.getDrawable(res) as AdaptiveIconDrawable
            val mono = requireNotNull(icon.monochrome)
            for ((name, layer) in listOf("launcher" to icon,
                "monochrome" to AdaptiveIconDrawable(null, mono))) {
                val bitmap = Bitmap.createBitmap(192, 192, Bitmap.Config.ARGB_8888)
                layer.setBounds(0, 0, 192, 192)
                layer.draw(Canvas(bitmap))
                val pixels = IntArray(192 * 192)
                bitmap.getPixels(pixels, 0, 192, 0, 0, 192, 192)
                assertTrue(pixels.count { it == android.graphics.Color.WHITE } in 2200..10500)
                System.getenv("NOSTR_SCREENSHOTS")?.let { dir ->
                    java.io.File(dir, "shot-$name.png").outputStream().use {
                        bitmap.compress(Bitmap.CompressFormat.PNG, 100, it)
                    }
                }
            }
        }
    }
}
