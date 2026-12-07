package com.sunriseclock.sun_clock

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.time.Instant

/**
 * In the polar fallback the day/night flag follows lib/sun_clock.dart:
 * day when the sun is over the observer's hemisphere (lat * declination > 0),
 * not when the solar clock reads 06:00–18:00.
 */
class SunTimePolarTest {
    private fun ms(iso: String) = Instant.parse(iso).toEpochMilli()

    private fun readAtSolarNoonAndMidnight(lat: Double, lon: Double, day: String): Pair<SunReading, SunReading> {
        val start = ms(day)
        val data = SolarCalc.build(lat, lon, start, "")
        val noon = SolarCalc.solarNoon(start, lon)
        val atNoon = SunTime.read(noon, data)
        val atMidnight = SunTime.read(noon + 12 * 3_600_000L, data)
        assertNotNull(atNoon)
        assertNotNull(atMidnight)
        return Pair(atNoon!!, atMidnight!!)
    }

    @Test
    fun polarNightIsNightEvenAtSolarNoon() {
        // Tromsø in December: the sun does not rise.
        val (noon, midnight) = readAtSolarNoonAndMidnight(69.65, 18.96, "2026-12-21T00:00:00Z")
        assertNull(noon.next)
        assertEquals(720.0, noon.sunMinutes, 0.01)
        assertFalse(noon.isDay)
        assertFalse(midnight.isDay)
    }

    @Test
    fun polarDayIsDayEvenAtSolarMidnight() {
        // Tromsø in June: the sun does not set.
        val (noon, midnight) = readAtSolarNoonAndMidnight(69.65, 18.96, "2026-06-21T00:00:00Z")
        assertNull(midnight.next)
        // Noon + 12 h is a few seconds short of the middle of the two noons.
        val m = midnight.sunMinutes
        assertEquals(0.0, minOf(m, 1440.0 - m), 0.5)
        assertTrue(noon.isDay)
        assertTrue(midnight.isDay)
    }

    @Test
    fun fallbackIsContinuousAcrossUtcMidnight() {
        // Utqiaġvik in polar night: noons move by about 30 s a day, so a
        // fixed noon per day would step back. Same rule as the app.
        val lat = 71.29
        val lon = -156.79
        val start = ms("2026-12-20T00:00:00Z")
        val data = SolarCalc.build(lat, lon, start, "")
        var last = SunTime.read(start, data)!!.sunMinutes
        for (i in 1..2 * 24 * 60) {
            val r = SunTime.read(start + i * 60_000L, data)!!
            assertNull(r.next)
            assertFalse(r.stale)
            val step = ((r.sunMinutes - last) % 1440.0 + 1440.0) % 1440.0
            assertEquals("minute $i", 1.0, step, 0.002)
            assertEquals(60_000.0, r.msPerSunMinute, 30.0)
            last = r.sunMinutes
        }
        val noon = SolarCalc.solarNoon(ms("2026-12-21T00:00:00Z"), lon)
        assertEquals(720.0, SunTime.read(noon, data)!!.sunMinutes, 1e-6)
    }

    @Test
    fun southernPolarNightAndDay() {
        // McMurdo: polar day in December, polar night in June.
        val (decNoon, decMidnight) = readAtSolarNoonAndMidnight(-77.85, 166.67, "2026-12-21T00:00:00Z")
        assertTrue(decNoon.isDay)
        assertTrue(decMidnight.isDay)
        val (junNoon, junMidnight) = readAtSolarNoonAndMidnight(-77.85, 166.67, "2026-06-21T00:00:00Z")
        assertFalse(junNoon.isDay)
        assertFalse(junMidnight.isDay)
    }
}
