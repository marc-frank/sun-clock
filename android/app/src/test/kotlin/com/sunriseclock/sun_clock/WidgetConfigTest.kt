package com.sunriseclock.sun_clock

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class WidgetConfigTest {
    @Test
    fun emptyMapGivesDefaults() {
        assertEquals(WidgetConfig(), WidgetConfig.from(emptyMap()))
    }

    @Test
    fun roundTripsThroughItsMap() {
        val c = WidgetConfig(
            clocks = "both", layout = "side", first = "local", labels = true,
            dayNight = false, next = false, hourLength = true, offset = true,
            place = true, progress = true, dayLength = true, switchTime = true,
            percent = true, count = "up", background = 0x80FFFFFF.toInt(),
            corners = 28, autoColors = false, timeColor = 0xFF000000.toInt(),
            textColor = 0xDE000000.toInt(),
        )
        assertEquals(c, WidgetConfig.from(c.toMap()))
    }

    @Test
    fun acceptsDartIntsAsLongAndRejectsJunk() {
        // Dart sends 0xFF1C1B17 as a Long (it does not fit a signed Int).
        val c = WidgetConfig.from(
            mapOf(
                "background" to 0x801C1B17L,
                "clocks" to "everything",
                "corners" to 13,
                "labels" to "yes",
            ),
        )
        assertEquals(0x801C1B17L.toInt(), c.background)
        assertEquals("sun", c.clocks)
        assertEquals(16, c.corners)
        assertFalse(c.labels)
    }

    @Test
    fun clockArrangement() {
        assertTrue(WidgetConfig(clocks = "sun").primaryIsSun)
        assertFalse(WidgetConfig(clocks = "local").primaryIsSun)
        assertFalse(WidgetConfig(clocks = "both", first = "local").primaryIsSun)
        assertTrue(WidgetConfig(clocks = "both", layout = "side").side)
        assertFalse(WidgetConfig(clocks = "sun", layout = "side").side)
    }

    @Test
    fun progressThroughDayAndNight() {
        assertEquals(0.0, SunWidget.progress(360.0), 1e-9) // sunrise
        assertEquals(0.5, SunWidget.progress(720.0), 1e-9) // noon
        assertEquals(0.0, SunWidget.progress(1080.0), 1e-9) // sunset
        assertEquals(0.5, SunWidget.progress(0.0), 1e-9) // sun-midnight
        assertEquals(0.75, SunWidget.progress(180.0), 1e-9)
    }

    @Test
    fun offsetWrapsAroundMidnight() {
        assertEquals(23, SunWidget.offsetMinutes(623.0, 600))
        assertEquals(-90, SunWidget.offsetMinutes(360.0, 450))
        // Sun time 23:50, local 00:10 the next day: 20 min behind.
        assertEquals(-20, SunWidget.offsetMinutes(1430.0, 10))
        assertEquals(20, SunWidget.offsetMinutes(10.0, 1430))
    }

    @Test
    fun offsetIsTheDifferenceOfTheClocksAsShown() {
        // Sun 12:00 (and 50 s), local 11:59: 1 min, not 2.
        assertEquals(1, SunWidget.offsetMinutes(720.83, 719))
        // Sun 11:59 (and 59 s), local 12:00: 1 min behind.
        assertEquals(-1, SunWidget.offsetMinutes(719.99, 720))
        assertEquals(0, SunWidget.offsetMinutes(720.99, 720))
        assertEquals(-720, SunWidget.offsetMinutes(0.5, 720))
    }

    @Test
    fun autoColoursDarkenOnLightBackgrounds() {
        val dark = 0xFF1C1B17.toInt()
        assertEquals(0xFFFFB300.toInt(), SunWidget.autoTimeColor(dark, isDay = true))
        assertEquals(0xFF9FA8DA.toInt(), SunWidget.autoTimeColor(dark, isDay = false))
        for (light in longArrayOf(0xFFFFFFFF, 0xFFFFF8E1, 0xFFFFB300, 0xFF90CAF9)) {
            assertEquals(0xFF8A5100.toInt(), SunWidget.autoTimeColor(light.toInt(), isDay = true))
            assertEquals(0xFF283593.toInt(), SunWidget.autoTimeColor(light.toInt(), isDay = false))
        }
        // Mostly transparent: the wallpaper shows through, so not light.
        assertEquals(0xFFFFB300.toInt(), SunWidget.autoTimeColor(0x40FFFFFF, isDay = true))
        // Exactly 0.6 is not above it.
        assertEquals(0xFFFFB300.toInt(), SunWidget.autoTimeColor(0xFF999999.toInt(), isDay = true))
    }

    @Test
    fun unknownSizeKeepsEverything() {
        val cfg = WidgetConfig(clocks = "both", labels = true, progress = true)
        val f = SunWidget.fit(cfg, 30, true, 0f, 0f, 1f)
        assertEquals(WidgetFit(false, true, true, 2, true, null), f)
        assertNull(SunWidget.clockTextDp(f, 0f))
    }

    @Test
    fun roomyWidgetKeepsEverything() {
        val cfg = WidgetConfig(clocks = "both", labels = true, progress = true)
        val f = SunWidget.fit(cfg, 20, true, 250f, 180f, 1f)
        assertTrue(f.small && f.labels && f.bar)
        assertEquals(1, f.detailLines) // 20 characters fit one line
        // ...but may wrap to a second if the estimate was short: there is room.
        assertEquals(2, f.detailMaxLines)
        assertTrue(f.clockDp!! > 100f)
    }

    @Test
    fun shortWidgetDropsPartsInOrder() {
        val cfg = WidgetConfig(clocks = "both", labels = true, progress = true)
        // 250 x 60 dp (one row): everything but the clock and the bar must
        // go; both clocks then fit side by side.
        val f = SunWidget.fit(cfg, 60, true, 250f, 60f, 1f)
        assertFalse(f.labels)
        assertFalse(f.small)
        assertTrue(f.side)
        assertEquals(0, f.detailLines)
        assertTrue(f.bar)
        assertTrue(f.clockDp!! >= 24f)
        // A little taller: the information line comes back, on one line.
        val g = SunWidget.fit(cfg, 60, true, 250f, 70f, 1f)
        assertEquals(1, g.detailLines)
        assertEquals(1, g.detailMaxLines) // no room for a second line
        assertFalse(g.labels)
        // Very short: the bar goes last.
        assertFalse(SunWidget.fit(cfg, 60, true, 250f, 40f, 1f).bar)
    }

    @Test
    fun narrowWidgetGivesTheInformationMoreLines() {
        val cfg = WidgetConfig(progress = true)
        // 136 x 98 dp (2 x 1 cells on a Pixel): 61 characters need three
        // lines of 120 dp, and the clock still has its 24 dp.
        val f = SunWidget.fit(cfg, 61, true, 136f, 98f, 1f)
        assertEquals(3, f.detailLines)
        assertEquals(3, f.detailMaxLines)
        assertEquals(12f, f.detailSp)
        assertTrue(f.clockDp!! >= 24f)
        // What the Pixel launcher reports for that widget, 125 x 91 dp: no
        // room for three lines at 12sp, so smaller text, all of it shown.
        val p = SunWidget.fit(cfg, 62, true, 125f, 91.3f, 1f)
        assertEquals(10f, p.detailSp)
        assertEquals(3, p.detailLines)
        assertTrue(p.clockDp!! >= 24f)
        // Shorter still: then lines give way one at a time, not all at once.
        val g = SunWidget.fit(cfg, 61, true, 136f, 82f, 1f)
        assertEquals(10f, g.detailSp)
        assertEquals(2, g.detailLines)
        assertTrue(g.clockDp!! >= 24f)
    }

    @Test
    fun narrowSideBySideBecomesStacked() {
        val cfg = WidgetConfig(clocks = "both", layout = "side")
        val narrow = SunWidget.fit(cfg, 0, false, 100f, 120f, 1f)
        assertFalse(narrow.side)
        assertTrue(narrow.small)
        val wide = SunWidget.fit(cfg, 0, false, 200f, 120f, 1f)
        assertTrue(wide.side)
        assertFalse(wide.small)
    }

    @Test
    fun clockTextFollowsTheSizeBeforeAutoSize() {
        // One clock 44 dp high: its height decides.
        val one = SunWidget.fit(WidgetConfig(), 0, false, 300f, 60f, 1f)
        assertEquals(44f * 0.7f, SunWidget.clockTextDp(one, 300f)!!, 1e-3f)
        // Two tall columns 56 dp wide: their width decides.
        val side = SunWidget.fit(WidgetConfig(clocks = "both", layout = "side"), 0, false, 136f, 300f, 1f)
        assertTrue(side.side)
        assertEquals(56f / 3f, SunWidget.clockTextDp(side, 136f)!!, 1e-3f)
    }

    @Test
    fun restoredWidgetsKeepTheirSettings() {
        val all = mapOf(
            "5.clocks" to "both", "5.labels" to true,
            "6.clocks" to "local",
            "9.clocks" to "sun", // left over from an old widget
            "template.clocks" to "both",
            "15.clocks" to "sun", // not involved
        )
        // Swapped ids, and a new id that had stale settings.
        val out = WidgetStore.restoredEntries(all, intArrayOf(5, 6), intArrayOf(6, 9))
        val after = all.toMutableMap<String, Any?>()
        for ((k, v) in out) if (v == null) after.remove(k) else after[k] = v
        assertEquals(
            mapOf(
                "6.clocks" to "both", "6.labels" to true,
                "9.clocks" to "local",
                "template.clocks" to "both",
                "15.clocks" to "sun",
            ),
            after,
        )
    }

    @Test
    fun countsDownUnlessAnOlderBarWasFillingUp() {
        assertEquals("down", WidgetConfig().count)
        assertEquals("down", WidgetConfig.from(emptyMap()).count)
        // Saved before the direction existed: the bar keeps filling up.
        assertEquals("up", WidgetConfig.from(mapOf("progress" to true)).count)
        assertEquals("down", WidgetConfig.from(mapOf("progress" to true, "count" to "down")).count)
        assertEquals("down", WidgetConfig.from(mapOf("progress" to true, "count" to "sideways")).count)
    }

    @Test
    fun percentLeftAndPassedAddUpTo100() {
        var m = 0.2
        while (m < 1440) {
            assertEquals(100, SunWidget.percent(true, m) + SunWidget.percent(false, m))
            m += 7.0
        }
        assertEquals(0, SunWidget.percent(false, 360.0))
        assertEquals(100, SunWidget.percent(true, 360.0))
        assertEquals(1, SunWidget.percent(true, 1079.99)) // just before sunset
        assertEquals(0.75, SunWidget.counted(WidgetConfig(), 540.0), 1e-9)
        assertEquals(0.25, SunWidget.counted(WidgetConfig(count = "up"), 540.0), 1e-9)
    }

    @Test
    fun countdownStepsWithTheClockMinute() {
        val event = 1_796_658_150_000L // 15:42:30 UTC
        assertEquals(1L, SunWidget.clockMinutesBetween(event - 31_000L, event))
        assertEquals(0L, SunWidget.clockMinutesBetween(event - 30_000L, event))
        assertEquals(134L, SunWidget.clockMinutesBetween(event - 134 * 60_000L, event))
    }

    @Test
    fun nextChangeIsTheSunMinuteOrTheLocalMinute() {
        // Half way through a sun-minute that lasts 80 s; 20 s to the local minute.
        val r = SunReading(
            sunMinutes = 600.5, isDay = true, msPerSunMinute = 80_000.0,
            next = null, prev = null, realMinutesPerHour = 80.0, stale = false,
        )
        val now = 1_796_658_100_000L
        assertEquals(40_050L, SunWidget.msToNextChange(now, r, everyMinute = false))
        assertEquals(20_050L, SunWidget.msToNextChange(now, r, everyMinute = true))
    }

    @Test
    fun barKeepsClearOfRoundedCorners() {
        assertEquals(0, SunWidget.barInset(0))
        assertEquals(0, SunWidget.barInset(8))
        assertEquals(8, SunWidget.barInset(16))
        assertEquals(20, SunWidget.barInset(28))
        assertEquals(0x40FFFFFF, SunWidget.barTrack(0xB3FFFFFF.toInt()))
    }
}
