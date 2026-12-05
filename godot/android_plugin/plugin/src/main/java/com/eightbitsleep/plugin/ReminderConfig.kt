package com.eightbitsleep.plugin

import org.json.JSONException
import org.json.JSONObject
import java.util.TimeZone

/**
 * Daily reminder inputs mirrored from the sleep window. `lastWakeDateUtc` is the
 * UTC date of the last recorded wake-up ("yyyy-MM-dd") and only suppresses the
 * morning reminder for that same day.
 */
internal data class ReminderConfig(val bedMin: Int, val wakeMin: Int, val lastWakeDateUtc: String) {
    fun toJson(): String = JSONObject()
        .put("bedMin", bedMin)
        .put("wakeMin", wakeMin)
        .put("lastWakeDateUtc", lastWakeDateUtc)
        .toString()

    companion object {
        const val BEDTIME_LEAD_MIN = -60
        const val MORNING_DELAY_MIN = 15
        val DEFAULT = ReminderConfig(690, 1140, "")

        fun decode(raw: String?): ReminderConfig {
            if (raw.isNullOrBlank()) return DEFAULT
            return try {
                val json = JSONObject(raw)
                val bed = json.optInt("bedMin", DEFAULT.bedMin)
                val wake = json.optInt("wakeMin", DEFAULT.wakeMin)
                ReminderConfig(
                    if (bed in 0 until NoonTime.DAY_MIN) bed else DEFAULT.bedMin,
                    if (wake in 0 until NoonTime.DAY_MIN) wake else DEFAULT.wakeMin,
                    json.optString("lastWakeDateUtc", ""),
                )
            } catch (_: JSONException) {
                DEFAULT
            }
        }
    }
}

internal data class ReminderTargets(val bedtimeAtMs: Long, val morningAtMs: Long)

internal object ReminderSchedule {
    /**
     * Bedtime reminder is one hour before the target bedtime; the morning
     * reminder is 15 minutes after the target wake time, moved to tomorrow when
     * the player already woke up today (or the reminder time is already past).
     */
    fun next(
        nowMs: Long,
        config: ReminderConfig,
        zone: TimeZone,
        todayUtc: String = NoonTime.utcDate(nowMs),
    ): ReminderTargets {
        val bedtime = NoonTime.nextTrigger(
            nowMs,
            NoonTime.shifted(config.bedMin, ReminderConfig.BEDTIME_LEAD_MIN),
            zone,
        )
        val morning = NoonTime.nextTrigger(
            nowMs,
            NoonTime.shifted(config.wakeMin, ReminderConfig.MORNING_DELAY_MIN),
            zone,
            skipToday = config.lastWakeDateUtc == todayUtc,
        )
        return ReminderTargets(bedtime, morning)
    }
}
