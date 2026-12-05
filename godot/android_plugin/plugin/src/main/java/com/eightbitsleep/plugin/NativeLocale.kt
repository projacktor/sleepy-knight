package com.eightbitsleep.plugin

import java.util.Locale

internal object NativeLocale {
    fun accepts(id: String) = id == "en" || id == "ru" || id == "zh-Hans"

    fun deviceId(locale: Locale): String = when (locale.language) {
        "ru" -> "ru"
        "zh" -> if (locale.script == "Hans" ||
            (locale.script.isEmpty() && locale.country in setOf("CN", "SG"))) "zh-Hans" else "en"
        else -> "en"
    }
}
