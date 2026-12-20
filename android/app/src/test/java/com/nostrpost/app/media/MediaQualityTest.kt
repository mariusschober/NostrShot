package com.nostrpost.app.media

import org.junit.Assert.*
import org.junit.Test

class MediaQualityTest {
    @Test fun unknownAndNewInstallsUseAdaptive() {
        assertEquals(MediaQuality.ADAPTIVE, MediaQuality.stored(null))
        assertEquals(MediaQuality.ADAPTIVE, MediaQuality.stored("bogus"))
        for (q in MediaQuality.entries) assertEquals(q, MediaQuality.stored(q.name))
    }

    @Test fun fitWithoutUpscalingOrCropping() {
        assertEquals(PhotoPlan(1600, 1200, 82), MediaQuality.ADAPTIVE.photo(4000, 3000, false))
        assertEquals(PhotoPlan(1080, 1920, 82), MediaQuality.ADAPTIVE.photo(2160, 3840, false))
        assertEquals(PhotoPlan(1280, 720, 76), MediaQuality.EFFICIENT.photo(3840, 2160, false))
        assertEquals(PhotoPlan(1080, 1440, 76), MediaQuality.EFFICIENT.photo(3000, 4000, false))
        assertEquals(PhotoPlan(4000, 3000, 95), MediaQuality.ORIGINAL.photo(4000, 3000, false))
        assertEquals(PhotoPlan(2560, 1440, 90), MediaQuality.ADAPTIVE.photo(3840, 2160, true))
        for (q in MediaQuality.entries) assertEquals(320, q.photo(320, 180, false).width)
    }

    @Test fun videoAvoidsMarginalSavingsAndNeverCompressesOriginal() {
        for (q in MediaQuality.entries) assertNull(q.video(1_500_000))
        assertNull(MediaQuality.ORIGINAL.video(90_000_000))
        assertNull(MediaQuality.ADAPTIVE.video(7_200_000))
        assertEquals(VideoPlan(1920,1080,6_000_000), MediaQuality.ADAPTIVE.video(16_000_000))
        assertEquals(VideoPlan(1280,720,2_000_000), MediaQuality.EFFICIENT.video(4_000_000))
    }
}
