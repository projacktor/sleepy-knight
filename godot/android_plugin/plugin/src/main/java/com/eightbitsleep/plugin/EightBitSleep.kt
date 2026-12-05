package com.eightbitsleep.plugin

import android.Manifest
import android.content.pm.PackageManager
import android.os.Build
import android.util.Log
import org.godotengine.godot.Dictionary
import org.godotengine.godot.Godot
import org.godotengine.godot.plugin.GodotPlugin
import org.godotengine.godot.plugin.SignalInfo
import org.godotengine.godot.plugin.UsedByGodot

/** Android services exposed to GDScript through the EightBitSleep singleton. */
class EightBitSleep(godot: Godot) : GodotPlugin(godot) {
    private val appContext = godot.context.applicationContext
    private val prefs by lazy { NativePreferences(appContext) }
    private val secrets by lazy { SecureStore(appContext) }
    private val scanner by lazy { NfcScanner(appContext, ::onNfcScanned, ::onNfcError) }

    init {
        DeepLinkRouter.register(this)
    }

    /** Engine singleton name, also used in the v2 manifest metadata. */
    override fun getPluginName() = "EightBitSleep"

    /** Both event-style signals carry a Godot Dictionary. */
    override fun getPluginSignals() = setOf(LOCALE_CHANGED, PLUGIN_EVENT, NFC_SCANNED, DEEP_LINK_RECEIVED)

    /** Bridge version; not the host game's version. */
    @UsedByGodot fun getVersion(): String {
        Log.i(TAG, "getVersion -> $VERSION")
        return VERSION
    }

    // ------------------------------------------------------------- stage A

    /** Persist a permitted value under an AES-GCM key; false on refusal or device failure. */
    @UsedByGodot fun securePut(key: String, value: String) = guarded(false) { secrets.put(key, value) }

    /** Return a decrypted value or an empty string for an absent or unreadable slot. */
    @UsedByGodot fun secureGet(key: String) = guarded("") { secrets.get(key) }

    /** Remove a slot; erasing an already absent permitted slot also succeeds. */
    @UsedByGodot fun secureErase(key: String) = guarded(false) { secrets.erase(key) }

    /** Persist a canonical locale; widgets and reminders re-render in the new language. */
    @UsedByGodot fun setLocale(locale: String): Boolean = guarded(false) {
        if (!NativeLocale.accepts(locale)) return@guarded false
        val before = prefs.locale()
        if (!prefs.setLocale(locale)) return@guarded false
        if (before != locale) {
            SleepWidgets.refreshAll(appContext)
            NotificationScheduler(appContext).resync()
            Notifications.ensureChannels(appContext)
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

    // -------------------------------------------------- durable widget queue

    /** Non-destructive read of queued taps; entries stay until [ackWidgetActions]. */
    @UsedByGodot fun peekPendingWidgetActions(): Array<Dictionary> = guarded(emptyArray()) {
        prefs.peekWidgetActions().map(::toDictionary).toTypedArray()
    }

    /** Backwards-compatible alias; stage B no longer drains on read. */
    @UsedByGodot fun getPendingWidgetActions(): Array<Dictionary> = peekPendingWidgetActions()

    /** Godot acknowledges IDs only after `game.json` holds the applied state. */
    @UsedByGodot fun ackWidgetActions(idsJson: String): Boolean = guarded(false) {
        val ids = WidgetActions.decodeIds(idsJson) ?: return@guarded false
        prefs.ackWidgetActions(ids)
    }

    /** Store the latest display snapshot and re-render both launcher widgets. */
    @UsedByGodot fun updateWidgets(snapshotJson: String): Boolean = guarded(false) {
        val snapshot = WidgetSnapshot.decode(snapshotJson) ?: return@guarded false
        if (!prefs.saveWidgetSnapshot(snapshot)) return@guarded false
        SleepWidgets.refreshAll(appContext)
        true
    }

    // ---------------------------------------------------------- notifications

    @UsedByGodot fun areNotificationsPermitted(): Boolean = guarded(false) {
        Notifications.permitted(appContext)
    }

    /** Android 13+ runtime permission request; the result arrives as plugin_event. */
    @UsedByGodot fun requestNotificationsPermission(): Boolean = guarded(false) {
        if (Notifications.permitted(appContext)) return@guarded true
        if (Build.VERSION.SDK_INT < 33) return@guarded false
        val host = activity ?: return@guarded false
        runOnUiThread {
            try {
                host.requestPermissions(
                    arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                    NOTIFICATION_REQUEST_CODE,
                )
            } catch (error: RuntimeException) {
                Log.w(TAG, "notification permission request failed (${error.javaClass.simpleName})")
                emitNotificationPermission(false)
            }
        }
        true
    }

    /** Re-plan bedtime (−60 min) and morning (+15 min) reminders from game state. */
    @UsedByGodot fun syncNotifications(configJson: String): Boolean = guarded(false) {
        if (configJson.isBlank()) return@guarded false
        NotificationScheduler(appContext).sync(ReminderConfig.decode(configJson))
    }

    @UsedByGodot fun cancelNotifications(): Boolean = guarded(false) {
        NotificationScheduler(appContext).cancel(clearConfig = true)
    }

    // ------------------------------------------------------------------ alarm

    /** Native alarm off by default; enabling schedules the next wake-time ring. */
    @UsedByGodot fun syncAlarm(configJson: String): Boolean = guarded(false) {
        if (configJson.isBlank()) return@guarded false
        AlarmScheduler(appContext).sync(AlarmConfig.decode(configJson))
    }

    @UsedByGodot fun cancelAlarm(): Boolean = guarded(false) { AlarmScheduler(appContext).cancel() }

    /** Epoch millis of the next ring, or 0 when the alarm is disabled. */
    @UsedByGodot fun getNextAlarmAtMs(): Long = guarded(0L) { AlarmScheduler(appContext).nextAtMs() }

    @UsedByGodot fun canScheduleExactAlarms(): Boolean = guarded(false) {
        AlarmScheduler(appContext).canScheduleExact()
    }

    @UsedByGodot fun openExactAlarmSettings(): Boolean = guarded(false) {
        AlarmScheduler(appContext).openSettings()
    }

    // -------------------------------------------------------------------- NFC

    @UsedByGodot fun isNfcSupported(): Boolean = guarded(false) { scanner.supported() }

    @UsedByGodot fun isNfcEnabled(): Boolean = guarded(false) { scanner.enabled() }

    @UsedByGodot fun startNfcScan(): Boolean = guarded(false) { scanner.start(activity) }

    @UsedByGodot fun stopNfcScan(): Boolean = guarded(false) { scanner.stop() }

    // ------------------------------------------------------------- deep links

    /** Cold-start `eightbitsleep://` link; consuming it clears it. Never starts a turn. */
    @UsedByGodot fun consumePendingDeepLink(): String = guarded("") { prefs.consumePendingDeepLink() }

    // ------------------------------------------------------------- lifecycle

    override fun onMainRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>?,
        grantResults: IntArray?,
    ) {
        super.onMainRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != NOTIFICATION_REQUEST_CODE) return
        emitNotificationPermission(grantResults?.firstOrNull() == PackageManager.PERMISSION_GRANTED)
    }

    override fun onGodotTerminating() {
        guarded(Unit) { scanner.stop() }
        DeepLinkRouter.unregister(this)
        super.onGodotTerminating()
    }

    /** Warm-start link delivery from [DeepLinkActivity]. */
    internal fun deliverDeepLink(uri: String): Boolean {
        if (!DeepLinkRouter.accepts(uri)) return false
        val payload = Dictionary().apply { put("uri", uri) }
        emitSignal(DEEP_LINK_RECEIVED, payload)
        emitSignal(PLUGIN_EVENT, "deep_link_received", payload)
        return true
    }

    internal fun onNfcScanned(raw: String) {
        val payload = Dictionary().apply { put("raw", raw) }
        emitSignal(NFC_SCANNED, payload)
        emitSignal(PLUGIN_EVENT, "nfc_scanned", payload)
    }

    internal fun onNfcError(reason: String) {
        val payload = Dictionary().apply { put("reason", reason) }
        emitSignal(PLUGIN_EVENT, "nfc_error", payload)
    }

    private fun emitNotificationPermission(granted: Boolean) {
        val payload = Dictionary().apply { put("granted", granted) }
        emitSignal(PLUGIN_EVENT, "notifications_permission", payload)
    }

    private fun toDictionary(tap: WidgetAction) = Dictionary().apply {
        put("action", tap.action)
        put("atMin", tap.atMin)
        put("tapTimestamp", tap.tapTimestamp)
        put("uniqueId", tap.uniqueId)
    }

    private inline fun <T> guarded(fallback: T, action: () -> T): T = try {
        action()
    } catch (error: Exception) {
        Log.w(TAG, "Native operation unavailable (${error.javaClass.simpleName})")
        fallback
    }

    private companion object {
        const val TAG = "EightBitSleep"
        const val VERSION = "0.2.0"
        const val NOTIFICATION_REQUEST_CODE = 7301
        val LOCALE_CHANGED = SignalInfo("locale_changed", Dictionary::class.java)
        val PLUGIN_EVENT = SignalInfo("plugin_event", String::class.java, Dictionary::class.java)
        val NFC_SCANNED = SignalInfo("nfc_scanned", Dictionary::class.java)
        val DEEP_LINK_RECEIVED = SignalInfo("deep_link_received", Dictionary::class.java)
    }
}
