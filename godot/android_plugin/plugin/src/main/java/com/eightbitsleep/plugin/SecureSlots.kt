package com.eightbitsleep.plugin

import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject
import org.json.JSONTokener

internal object SecureSlots {
    const val MIFIT = "8bit-sleep.mifit-session.v1"
    private val slotPattern = Regex("[A-Za-z0-9][A-Za-z0-9./_-]{0,127}")
    private val credentials = listOf("password", "passwd", "passcode", "otp", "verificationcode", "verifycode",
        "emailcode", "emailverification", "onetimecode", "challengeid")

    private fun credential(name: String): Boolean {
        val lower = name.lowercase()
        val compact = lower.filter(Char::isLetterOrDigit)
        return credentials.any(compact::contains) || lower.split('.', '/', '-', '_').any { it == "code" }
    }

    fun permitted(slot: String): Boolean = slotPattern.matches(slot) && !credential(slot) &&
        (slot == MIFIT || !slot.lowercase().contains("mifit"))

    fun accepts(slot: String, value: String): Boolean {
        if (!permitted(slot) || value.isEmpty() || value.length > 65536) return false
        if (value.trimStart().firstOrNull() !in listOf('{', '[')) return slot != MIFIT
        return try {
            val parser = JSONTokener(value)
            val parsed = parser.nextValue()
            parser.nextClean() == '\u0000' && noCredentials(parsed) &&
                (slot != MIFIT || parsed is JSONObject && isSession(parsed))
        } catch (_: JSONException) { false }
    }

    private fun noCredentials(value: Any?): Boolean = when (value) {
        is JSONObject -> value.keys().asSequence().all { !credential(it) && noCredentials(value.opt(it)) }
        is JSONArray -> (0 until value.length()).all { noCredentials(value.opt(it)) }
        else -> true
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
