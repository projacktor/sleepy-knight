package com.eightbitsleep.plugin

import android.content.Context
import android.content.res.Configuration
import java.util.Locale

internal class NativePreferences(private val context: Context) {
    private val prefs = context.getSharedPreferences(FILE, Context.MODE_PRIVATE)

    fun locale(): String = prefs.getString(LOCALE, null)?.takeIf(NativeLocale::accepts)
        ?: NativeLocale.deviceId(context.resources.configuration.locales[0])

    fun setLocale(id: String) = NativeLocale.accepts(id) && prefs.edit().putString(LOCALE, id).commit()

    fun localizedContext(): Context {
        val id = locale()
        val config = Configuration(context.resources.configuration)
        config.setLocale(if (id == "zh-Hans") Locale.SIMPLIFIED_CHINESE else Locale.forLanguageTag(id))
        return context.createConfigurationContext(config)
    }

    fun drainWidgetActions(): List<WidgetAction> = synchronized(WIDGET_LOCK) {
        val raw = prefs.getString(PENDING_ACTIONS, null) ?: return emptyList()
        val actions = WidgetActions.decode(raw)
        if (prefs.edit().remove(PENDING_ACTIONS).commit()) actions else emptyList()
    }

    companion object {
        const val FILE = "eightbitsleep_native_v1"
        const val LOCALE = "locale"
        const val PENDING_ACTIONS = "pending_widget_actions"
        val WIDGET_LOCK = Any()
    }
}
