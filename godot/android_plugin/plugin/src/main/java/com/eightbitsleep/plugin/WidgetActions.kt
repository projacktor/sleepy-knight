package com.eightbitsleep.plugin

import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject

internal data class WidgetAction(val action: String, val atMin: Int, val tapTimestamp: Long, val uniqueId: String)

internal object WidgetActions {
    fun decode(raw: String): List<WidgetAction> {
        val records = try { JSONArray(raw) } catch (_: JSONException) { return emptyList() }
        val seen = mutableSetOf<String>()
        return buildList {
            for (i in 0 until records.length()) {
                val item = records.optJSONObject(i) ?: continue
                val action = item.opt("action") as? String ?: continue
                val at = item.integer("atMin") ?: continue
                val stamp = item.integer("tapTimestamp") ?: continue
                val id = item.opt("uniqueId") as? String ?: continue
                if (action !in setOf("sleep", "wake") || at !in 0L..1439L || stamp < 0 || id.isBlank()) continue
                if (seen.add(id)) add(WidgetAction(action, at.toInt(), stamp, id))
            }
        }
    }

    private fun JSONObject.integer(key: String): Long? = when (val value = opt(key)) {
        is Int -> value.toLong()
        is Long -> value
        else -> null
    }
}
