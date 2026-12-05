package com.eightbitsleep.plugin

import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Date
import java.util.Locale
import java.util.TimeZone

/**
 * Noon-based minutes, matching godot/core/time.gd `now_night_line`:
 * 12:00 = 0, 21:00 = 540, 23:30 = 690, 00:00 = 720, 07:00 = 1140.
 */
internal object NoonTime {
    const val DAY_MIN = 1440
    const val NOON_MIN = 720

    fun dateToNoonMinute(hour: Int, minute: Int): Int {
        require(hour in 0..23 && minute in 0..59)
        return Math.floorMod(hour * 60 + minute - NOON_MIN, DAY_MIN)
    }

    /** Wall-clock minute of day, 00:00 = 0. Noon-based 0 is 12:00. */
    fun clockMinute(noonMinute: Int): Int = Math.floorMod(noonMinute + NOON_MIN, DAY_MIN)

    fun hour(noonMinute: Int): Int = clockMinute(noonMinute) / 60

    fun minute(noonMinute: Int): Int = clockMinute(noonMinute) % 60

    /** Local noon-based minute at [nowMs], captured the moment a widget is tapped. */
    fun localNoonMinute(nowMs: Long, zone: TimeZone): Int {
        val calendar = Calendar.getInstance(zone).apply { timeInMillis = nowMs }
        return dateToNoonMinute(
            calendar.get(Calendar.HOUR_OF_DAY),
            calendar.get(Calendar.MINUTE),
        )
    }

    /** Shifts a noon-based minute by [offsetMin], wrapping across midnight. */
    fun shifted(noonMinute: Int, offsetMin: Int): Int = Math.floorMod(noonMinute + offsetMin, DAY_MIN)

    /**
     * Next local wall-clock occurrence of [noonMinute] strictly after [nowMs].
     * Adding one calendar day keeps the wall-clock time stable across DST changes.
     * Set [skipToday] for reminders that must not fire again today.
     */
    fun nextTrigger(nowMs: Long, noonMinute: Int, zone: TimeZone, skipToday: Boolean = false): Long {
        val now = Calendar.getInstance(zone).apply { timeInMillis = nowMs }
        val year = now.get(Calendar.YEAR)
        val month = now.get(Calendar.MONTH)
        val day = now.get(Calendar.DAY_OF_MONTH)
        // Rebuild the wall-clock fields on each candidate date instead of adding
        // 24 hours, which would drift by the DST offset. Lenient Calendar moves a
        // nonexistent 02:30 to 03:30 and rolls month overflow correctly.
        for (offset in 0..3) {
            if (offset == 0 && skipToday) continue
            val candidate = Calendar.getInstance(zone).apply {
                clear()
                set(year, month, day + offset, hour(noonMinute), minute(noonMinute), 0)
            }.timeInMillis
            if (candidate > nowMs) return candidate
        }
        // Defensive fallback: a fixed 26 hours keeps a trigger in the future even
        // if the system clock or zone data is inconsistent.
        return nowMs + 26L * 60 * 60 * 1000
    }

    /** Local wall-clock hour/minute of [ms]; used for settings text and tests. */
    fun wallClock(ms: Long, zone: TimeZone): Pair<Int, Int> {
        val calendar = Calendar.getInstance(zone).apply { timeInMillis = ms }
        return calendar.get(Calendar.HOUR_OF_DAY) to calendar.get(Calendar.MINUTE)
    }

    /** UTC calendar date ("yyyy-MM-dd") that Godot uses for `todayDate`. */
    fun utcDate(nowMs: Long): String =
        SimpleDateFormat("yyyy-MM-dd", Locale.ROOT)
            .apply { timeZone = TimeZone.getTimeZone("UTC") }
            .format(Date(nowMs))
}
