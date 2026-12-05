package com.eightbitsleep.plugin

import org.json.JSONException
import org.json.JSONObject

internal object SecureSlots {
    const val MIFIT = "8bit-sleep.mifit-session.v1"
    const val DOT = "dot.api_key"
    const val PROBE = "bridge.probe"

    fun known(slot: String) = slot == MIFIT || slot == DOT || slot == PROBE

    fun accepts(slot: String, value: String): Boolean {
        if (value.isEmpty() || value.length > 65536) return false
        return when (slot) {
            DOT, PROBE -> true
            MIFIT -> try { isSession(JSONObject(value)) } catch (_: JSONException) { false }
            else -> false
        }
    }

    private fun isSession(record: JSONObject): Boolean {
        if (record.keys().asSequence().toSet() != setOf("version", "provider", "region", "savedAt", "session")) return false
        if (record.opt("version") != 1 || record.opt("provider") != "mifitness" ||
            record.opt("region") !in setOf("de", "cn", "ru", "i2", "sg", "us") ||
            record.opt("savedAt") !is String) return false
        val session = record.optJSONObject("session") ?: return false
        return session.keys().asSequence().toSet() == setOf("security", "cookies") &&
            session.opt("security") is String && session.opt("cookies") is String
    }
}
