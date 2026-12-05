package com.eightbitsleep.plugin

import android.util.Log
import org.godotengine.godot.Dictionary
import org.godotengine.godot.Godot
import org.godotengine.godot.plugin.GodotPlugin
import org.godotengine.godot.plugin.SignalInfo
import org.godotengine.godot.plugin.UsedByGodot

/** Android services exposed to GDScript through the EightBitSleep singleton. */
class EightBitSleep(godot: Godot) : GodotPlugin(godot) {
    private val prefs by lazy { NativePreferences(godot.context.applicationContext) }
    private val secrets by lazy { SecureStore(godot.context.applicationContext) }

    /** Engine singleton name, also used in the v2 manifest metadata. */
    override fun getPluginName() = "EightBitSleep"

    /** Both events carry a Godot Dictionary; plugin_event also carries its event name. */
    override fun getPluginSignals() = setOf(LOCALE_CHANGED, PLUGIN_EVENT)

    /** Stage A bridge version; not the host game's version. */
    @UsedByGodot fun getVersion(): String {
        Log.i(TAG, "getVersion -> $VERSION")
        return VERSION
    }

    /** Persist a permitted value under an AES-GCM key; false on refusal or device failure. */
    @UsedByGodot fun securePut(key: String, value: String) = guarded(false) { secrets.put(key, value) }

    /** Return a decrypted value or an empty string for an absent or unreadable slot. */
    @UsedByGodot fun secureGet(key: String) = guarded("") { secrets.get(key) }

    /** Remove a slot; erasing an already absent permitted slot also succeeds. */
    @UsedByGodot fun secureErase(key: String) = guarded(false) { secrets.erase(key) }

    /** Persist a canonical locale; on a change, emit both locale signals after the commit. */
    @UsedByGodot fun setLocale(locale: String): Boolean = guarded(false) {
        if (!NativeLocale.accepts(locale)) return@guarded false
        val before = prefs.locale()
        if (!prefs.setLocale(locale)) return@guarded false
        if (before != locale) {
            val payload = Dictionary().apply { put("locale", locale) }
            emitSignal(LOCALE_CHANGED, payload)
            emitSignal(PLUGIN_EVENT, "locale_changed", payload)
        }
        true
    }

    /** Return the saved locale, or the canonicalized device language before a choice is saved. */
    @UsedByGodot fun getLocale() = guarded("en") { prefs.locale() }

    /** Queue an Android text chooser on the UI thread; true does not imply delivery. */
    @UsedByGodot fun shareText(title: String, text: String) = guarded(false) {
        activity?.let { AndroidShares.text(it, title, text) } ?: false
    }

    /** Queue a read-only content-URI chooser for an image in the app's files/share directory. */
    @UsedByGodot fun shareImage(path: String, title: String) = guarded(false) {
        activity?.let { AndroidShares.image(it, path, title) } ?: false
    }

    /** Drain valid widget taps in arrival order. This method never applies a tap to game state. */
    @UsedByGodot fun getPendingWidgetActions(): Array<Dictionary> = guarded(emptyArray()) {
        prefs.drainWidgetActions().map { tap ->
            Dictionary().apply {
                put("action", tap.action)
                put("atMin", tap.atMin)
                put("tapTimestamp", tap.tapTimestamp)
                put("uniqueId", tap.uniqueId)
            }
        }.toTypedArray()
    }

    private inline fun <T> guarded(fallback: T, action: () -> T): T = try {
        action()
    } catch (error: Exception) {
        Log.w(TAG, "Native operation unavailable (${error.javaClass.simpleName})")
        fallback
    }

    private companion object {
        const val TAG = "EightBitSleep"
        const val VERSION = "0.1.0"
        val LOCALE_CHANGED = SignalInfo("locale_changed", Dictionary::class.java)
        val PLUGIN_EVENT = SignalInfo("plugin_event", String::class.java, Dictionary::class.java)
    }
}
