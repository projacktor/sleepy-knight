package com.eightbitsleep.plugin

import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject

internal data class WidgetAction(val action: String, val atMin: Int, val tapTimestamp: Long, val uniqueId: String) {
    fun toJson(): JSONObject = JSONObject()
        .put("action", action)
        .put("atMin", atMin)
        .put("tapTimestamp", tapTimestamp)
        .put("uniqueId", uniqueId)
}

/**
 * Durable widget tap queue. Entries stay in `pending_widget_actions` until Godot
 * applies and saves the game, then acknowledges the IDs. Acknowledged IDs are
 * also written to a bounded ring so a queue replay can never apply a tap twice.
 */
internal object WidgetActions {
    const val CONSUMED_LIMIT = 64

    fun decode(raw: String?): List<WidgetAction> {
        if (raw.isNullOrBlank()) return emptyList()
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

    /** Non-destructive read that hides taps already acknowledged by Godot. */
    fun peek(raw: String?, consumedRaw: String?): List<WidgetAction> {
        val consumed = ConsumedIds.decode(consumedRaw).toSet()
        return decode(raw).filterNot { it.uniqueId in consumed }
    }

    /** Appends one tap, keeping arrival order and dropping duplicate/malformed rows. */
    fun append(raw: String?, tap: WidgetAction): String {
        val items = JSONArray()
        for (action in decode(raw)) items.put(action.toJson())
        items.put(tap.toJson())
        return items.toString()
    }

    /** Removes acknowledged IDs while leaving everything else untouched. */
    fun ack(raw: String?, ids: Collection<String>): String {
        if (ids.isEmpty()) return raw ?: "[]"
        val acknowledged = ids.toSet()
        val kept = JSONArray()
        for (action in decode(raw)) if (action.uniqueId !in acknowledged) kept.put(action.toJson())
        return kept.toString()
    }

    /** Godot sends a JSON array of IDs; anything else is rejected as a whole. */
    fun decodeIds(raw: String?): List<String>? {
        if (raw.isNullOrBlank()) return emptyList()
        val array = try { JSONArray(raw) } catch (_: JSONException) { return null }
        return buildList {
            for (i in 0 until array.length()) {
                val id = array.opt(i) as? String ?: return null
                if (id.isNotBlank()) add(id)
            }
        }
    }

    private fun JSONObject.integer(key: String): Long? = when (val value = opt(key)) {
        is Int -> value.toLong()
        is Long -> value
        is Double -> if (value == Math.floor(value) && value >= 0) value.toLong() else null
        else -> null
    }
}

/** Bounded ring of the last [WidgetActions.CONSUMED_LIMIT] acknowledged tap IDs. */
internal object ConsumedIds {
    fun decode(raw: String?): List<String> {
        if (raw.isNullOrBlank()) return emptyList()
        val array = try { JSONArray(raw) } catch (_: JSONException) { return emptyList() }
        return buildList {
            for (i in 0 until array.length()) {
                val id = array.opt(i) as? String ?: continue
                if (id.isNotBlank()) add(id)
            }
        }
    }

    fun add(raw: String?, ids: Collection<String>): String {
        val merged = (decode(raw) + ids.filter { it.isNotBlank() }).distinct()
        val bounded = merged.takeLast(WidgetActions.CONSUMED_LIMIT)
        val array = JSONArray()
        for (id in bounded) array.put(id)
        return array.toString()
    }

    fun contains(raw: String?, id: String): Boolean = decode(raw).contains(id)
}
