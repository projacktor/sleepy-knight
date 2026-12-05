package com.eightbitsleep.plugin

import org.json.JSONException
import org.json.JSONObject

/**
 * Last display snapshot pushed from Godot. It is presentation only: game rules
 * stay in Godot, and a widget tap never mutates HP, XP or history here.
 */
internal data class WidgetSnapshot(
    val heroType: String,
    val heroName: String,
    val level: Int,
    val hp: Int,
    val maxHp: Int,
    val streak: Int,
    val isSleeping: Boolean,
    val pendingBedTime: Int?,
    val hasHero: Boolean,
) {
    /** Optimistic label flip after a queued tap; the next Godot snapshot is authoritative. */
    fun toggled(): WidgetSnapshot = if (hasHero) copy(isSleeping = !isSleeping) else this

    fun toJson(): String = JSONObject()
        .put("heroType", heroType)
        .put("heroName", heroName)
        .put("level", level)
        .put("hp", hp)
        .put("maxHp", maxHp)
        .put("streak", streak)
        .put("isSleeping", isSleeping)
        .put("pendingBedTime", pendingBedTime ?: JSONObject.NULL)
        .put("hasHero", hasHero)
        .toString()

    companion object {
        val HERO_TYPES = setOf(
            "monk", "ranger", "druid", "rogue", "knight",
            "paladin", "ninja", "mage", "warlock",
        )

        val EMPTY = WidgetSnapshot("", "", 0, 0, 7, 0, false, null, false)

        /** Strict decode for `updateWidgets`; malformed input must not erase the last snapshot. */
        fun decode(raw: String?): WidgetSnapshot? {
            if (raw.isNullOrBlank()) return null
            return try {
                val json = JSONObject(raw)
                val hasHero = json.optBoolean("hasHero", false)
                val type = json.optString("heroType", "")
                if (hasHero && type !in HERO_TYPES) return null
                val level = clamp(json.optInt("level", 0), 0, 9999)
                val maxHp = clamp(json.optInt("maxHp", 7), 0, 99).coerceAtLeast(0)
                val hp = clamp(json.optInt("hp", 0), 0, maxHp.coerceAtLeast(0))
                val streak = clamp(json.optInt("streak", 0), 0, 9999)
                val minute = if (json.isNull("pendingBedTime")) {
                    null
                } else {
                    val value = json.optInt("pendingBedTime", -1)
                    if (value in 0..1440) value else null
                }
                WidgetSnapshot(
                    heroType = if (hasHero) type else "",
                    heroName = json.optString("heroName", ""),
                    level = level,
                    hp = hp,
                    maxHp = maxHp,
                    streak = streak,
                    isSleeping = json.optBoolean("isSleeping", minute != null),
                    pendingBedTime = minute,
                    hasHero = hasHero,
                )
            } catch (_: JSONException) {
                null
            }
        }

        /** Absent or malformed storage renders the empty state instead of crashing a widget. */
        fun decodeLenient(raw: String?): WidgetSnapshot = decode(raw) ?: EMPTY

        private fun clamp(value: Int, low: Int, high: Int): Int = value.coerceIn(low, high)
    }
}
