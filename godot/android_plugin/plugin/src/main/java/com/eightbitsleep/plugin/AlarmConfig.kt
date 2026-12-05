package com.eightbitsleep.plugin

import org.json.JSONException
import org.json.JSONObject

/**
 * Native alarm settings. The alarm is disabled until the player opts in, has no
 * snooze action, and never writes game state or widget taps when dismissed.
 */
internal data class AlarmConfig(val enabled: Boolean, val wakeMin: Int) {
    fun toJson(): String = JSONObject()
        .put("enabled", enabled)
        .put("wakeMin", wakeMin)
        .toString()

    companion object {
        const val DEFAULT_WAKE_MIN = 1140 // 07:00
        val DEFAULT = AlarmConfig(false, DEFAULT_WAKE_MIN)

        fun decode(raw: String?): AlarmConfig {
            if (raw.isNullOrBlank()) return DEFAULT
            return try {
                val json = JSONObject(raw)
                val enabled = json.optBoolean("enabled", false)
                val wake = json.optInt("wakeMin", DEFAULT_WAKE_MIN)
                AlarmConfig(enabled, if (wake in 0 until NoonTime.DAY_MIN) wake else DEFAULT_WAKE_MIN)
            } catch (_: JSONException) {
                DEFAULT
            }
        }
    }
}
