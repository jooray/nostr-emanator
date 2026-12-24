package today.cypherpunk.emanator.util

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.time.ZoneId
import java.time.ZonedDateTime
import java.util.Locale

class TimesTest {
    private fun at(hour: Int, minute: Int) = ZonedDateTime.of(2026, 12, 24, hour, minute, 0, 0, ZoneId.of("Europe/Bratislava"))

    @Test fun hourFollowsTheClock() {
        assertEquals("14:30", Times.hour(at(14, 30), use24Hour = true))
        assertEquals("2:30 PM", Times.hour(at(14, 30), use24Hour = false))
        assertEquals("09:05", Times.hour(at(9, 5), use24Hour = true))
        assertEquals("9:05 AM", Times.hour(at(9, 5), use24Hour = false))
        assertEquals("--:--", Times.hour(null, use24Hour = false))
    }

    @Test fun noonAndMidnight() {
        assertEquals("12:00 PM", Times.hour(at(12, 0), use24Hour = false))
        assertEquals("12:00 AM", Times.hour(at(0, 0), use24Hour = false))
        assertEquals("00:00", Times.hour(at(0, 0), use24Hour = true))
    }

    @Test fun dateTimeKeepsTheLanguagesDateAndTakesTheChosenClock() {
        for (tag in listOf("en", "en-GB", "sk", "cs", "es")) {
            val locale = Locale.forLanguageTag(tag)
            val time24 = Times.dateTime(at(14, 5), use24Hour = true, locale = locale)
            val time12 = Times.dateTime(at(14, 5), use24Hour = false, locale = locale)
            val date = Times.date(at(14, 5), locale)
            assertTrue("$tag: $time24", time24.startsWith(date) && time24.endsWith("14:05"))
            assertTrue("$tag: $time12", time12.startsWith(date) && time12.endsWith(" 2:05 PM"))
        }
        // Languages that write the part of the day before the hour.
        for (tag in listOf("ko", "zh-TW")) {
            val time24 = Times.dateTime(at(14, 5), use24Hour = true, locale = Locale.forLanguageTag(tag))
            assertTrue("$tag: $time24", time24.startsWith("2026") && time24.endsWith(" 14:05"))
        }
        assertEquals("Dec 24, 2026, 2:05 PM", Times.dateTime(at(14, 5), use24Hour = false, locale = Locale.US))
        assertEquals("", Times.dateTime(null, use24Hour = true))
    }

    @Test fun automaticFollowsThePhone() {
        assertTrue(ClockFormat.use24Hour("24", phone = false))
        assertFalse(ClockFormat.use24Hour("12", phone = true))
        assertTrue(ClockFormat.use24Hour(null, phone = true))
        assertFalse(ClockFormat.use24Hour(null, phone = false))
        assertTrue("a value from a newer server", ClockFormat.use24Hour("metric", phone = true))
    }
}
