package com.nostrpost.app.ui

import java.io.File
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class ShotMarkTest {
    private fun source(end: String) = generateSequence(File("").absoluteFile) { it.parentFile }
        .map { File(it, end) }.first { it.isFile }.readText()

    private fun numbers(text: String) = Regex("0x[0-9A-F]+|(?<![\\w.])-?(\\d+(\\.\\d+)?|\\.\\d+)").findAll(text).map { it.value }
        .map { if (it.startsWith("0x")) it.drop(2).toLong(16).toDouble() else it.toDouble() }

    /** One mark on both platforms: whoever changes a number here has to change it there too. */
    @Test fun isTheMarkOfTheMacApp() {
        val mac = source("mac/Sources/NostrBar/UI/ShotMark.swift")
        val lights = Regex("Light\\(angle: \\d[^\\n]*").findAll(mac).map { numbers(it.value).toList() }.toList()
        val here = (ShotMark.full.lights + ShotMark.small.lights).map { light ->
            listOf(light.angle, light.length, light.bend, light.width, (light.tail and 0xFFFFFF).toDouble(),
                (light.body and 0xFFFFFF).toDouble()) + listOf(light.start, light.tailWidth, light.nose)
                .takeIf { light in ShotMark.small.lights }.orEmpty()
        }
        assertEquals(8, here.size)
        assertEquals(here, lights)
        assertEquals(listOf(14.0, .5, 3.0), ShotMark.full.lights.first().run { listOf(start, tailWidth, nose) })

        // The fans for other numbers of relays are built from the same numbers, too.
        val android = source("android/app/src/main/java/com/nostrpost/app/ui/ShotMark.kt")
        fun fan(text: String, from: String, to: String) =
            numbers(text.substringAfter(from).substringBefore(to)).map(Math::abs).toSortedSet() - setOf(180.0)
        assertEquals(fan(mac, "palette: [", "/// Everything in one path"), fan(android, "const val MOST", "/** A stroke"))
    }

    @Test fun hasOneLightForEachRelay() {
        for (count in 1..ShotMark.MOST) for (small in listOf(false, true)) {
            val fan = ShotMark.fan(count, small)
            assertEquals(count, fan.lights.size)
            assertTrue(fan.lights.zipWithNext().all { (a, b) -> a.angle > b.angle })
        }
        assertSame(ShotMark.full, ShotMark.fan(5))
        assertSame(ShotMark.small, ShotMark.fan(3, small = true))
        val shared = ShotMark.share((1..30).toList())
        assertEquals(ShotMark.MOST, shared.size)
        assertEquals((1..30).toList(), shared.flatten())
    }

    @Test fun springsComeToRest() {
        val spring = Spring(0f, 200f, 28f)
        assertTrue(spring.isResting)
        spring.aim(1f, after = .1f)
        spring.move(.09f)
        assertEquals("still waiting", 0f, spring.value)
        repeat(200) { spring.move(.016f) }
        assertTrue(spring.isResting)
        assertEquals(1f, spring.value)
        spring.aim(0f)
        spring.move(5f) // a long pause, like after the screen was off
        repeat(60) { spring.move(.016f) }
        assertTrue(spring.isResting && spring.value == 0f)
    }
}
