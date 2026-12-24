package today.cypherpunk.emanator.util

import java.time.Duration
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.ZonedDateTime
import java.time.chrono.IsoChronology
import java.time.format.DateTimeFormatter
import java.time.format.DateTimeFormatterBuilder
import java.time.format.FormatStyle
import java.time.temporal.ChronoField
import java.util.Locale

/** API times are ISO8601 UTC; everything is shown in the phone's zone. */
object Times {
    fun parse(iso: String?): ZonedDateTime? = iso?.let {
        runCatching { Instant.parse(it).atZone(ZoneId.systemDefault()) }.getOrNull()
    }

    fun iso(time: ZonedDateTime): String = time.toInstant().toString()

    /** "14:30", or "2:30 PM" on a 12-hour clock ([LocalUse24Hour]). */
    fun hour(time: ZonedDateTime?, use24Hour: Boolean): String =
        time?.format(DateTimeFormatterBuilder().appendClock(use24Hour).toFormatter(Locale.ROOT)) ?: "--:--"

    fun dayMonth(time: ZonedDateTime): String =
        time.format(DateTimeFormatter.ofPattern("d MMM", Locale.getDefault()))

    /** Date and time in the language's own order, with the hour on the chosen clock. */
    fun dateTime(time: ZonedDateTime?, use24Hour: Boolean, locale: Locale = Locale.getDefault()): String {
        if (time == null) return ""
        val pattern = DateTimeFormatterBuilder.getLocalizedDateTimePattern(
            FormatStyle.MEDIUM, FormatStyle.SHORT, IsoChronology.INSTANCE, locale,
        )
        val clock = ClockInPattern.find(pattern)
            ?: return "${date(time, locale)} ${hour(time, use24Hour)}"
        return time.format(
            DateTimeFormatterBuilder()
                .appendPattern(pattern.substring(0, clock.range.first))
                .appendClock(use24Hour)
                .appendPattern(pattern.substring(clock.range.last + 1))
                .toFormatter(locale),
        )
    }

    // The hour, minutes and any AM/PM of a localized pattern such as "d MMM y, H:mm".
    private val ClockInPattern = Regex("(?:[aB]+[ \u00A0\u202F]*)?[Hh]{1,2}[:.]mm(?:[ \u00A0\u202F]*[aB]+)?")

    // "AM"/"PM" in every language, as on the web and in the time picker.
    private fun DateTimeFormatterBuilder.appendClock(use24Hour: Boolean) =
        if (use24Hour) appendPattern("HH:mm")
        else appendPattern("h:mm ").appendText(ChronoField.AMPM_OF_DAY, mapOf(0L to "AM", 1L to "PM"))

    fun date(time: ZonedDateTime?, locale: Locale = Locale.getDefault()): String =
        time?.format(DateTimeFormatter.ofLocalizedDate(FormatStyle.MEDIUM).withLocale(locale)) ?: ""

    fun isToday(time: ZonedDateTime) = time.toLocalDate() == LocalDate.now()
    fun isTomorrow(time: ZonedDateTime) = time.toLocalDate() == LocalDate.now().plusDays(1)

    /** "03:12" since a moment, for the waiting-for-approval counter. */
    fun elapsed(since: ZonedDateTime?, now: Instant = Instant.now()): String {
        if (since == null) return "00:00"
        val seconds = Duration.between(since.toInstant(), now).seconds.coerceAtLeast(0)
        val h = seconds / 3600
        val m = (seconds % 3600) / 60
        val s = seconds % 60
        return if (h > 0) "%d:%02d:%02d".format(h, m, s) else "%02d:%02d".format(m, s)
    }

    /** Compact "5m", "3h", "2d" age. */
    fun age(time: ZonedDateTime?, now: Instant = Instant.now()): String {
        if (time == null) return ""
        val minutes = Duration.between(time.toInstant(), now).toMinutes().coerceAtLeast(0)
        return when {
            minutes < 1 -> "<1m"
            minutes < 60 -> "${minutes}m"
            minutes < 60 * 24 -> "${minutes / 60}h"
            minutes < 60 * 24 * 30 -> "${minutes / (60 * 24)}d"
            else -> date(time)
        }
    }
}
