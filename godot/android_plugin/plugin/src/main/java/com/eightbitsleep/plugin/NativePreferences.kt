package com.eightbitsleep.plugin

import android.content.Context
import android.content.res.Configuration
import java.util.Locale
import java.util.TimeZone

internal enum class TapOutcome { ENQUEUED, NEEDS_APP, FAILED }

internal data class TapResult(val outcome: TapOutcome, val action: String? = null, val atMin: Int = 0)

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

    // ---------------------------------------------------------------- widgets

    fun widgetSnapshot(): String? = prefs.getString(WIDGET_SNAPSHOT, null)

    fun saveWidgetSnapshot(snapshot: WidgetSnapshot): Boolean =
        prefs.edit().putString(WIDGET_SNAPSHOT, snapshot.toJson()).commit()

    /** Non-destructive read: taps stay queued until Godot acknowledges their IDs. */
    fun peekWidgetActions(): List<WidgetAction> = synchronized(WIDGET_LOCK) {
        WidgetActions.peek(
            prefs.getString(PENDING_ACTIONS, null),
            prefs.getString(CONSUMED_IDS, null),
        )
    }

    /**
     * Removes applied taps and records their IDs atomically. Godot calls this only
     * after `game.json` has been written, so a crash in between replays the tap
     * but the game-side `appliedWidgetIds` journal rejects it.
     */
    fun ackWidgetActions(ids: Collection<String>): Boolean = synchronized(WIDGET_LOCK) {
        if (ids.isEmpty()) return true
        val queue = WidgetActions.ack(prefs.getString(PENDING_ACTIONS, null), ids)
        val consumed = ConsumedIds.add(prefs.getString(CONSUMED_IDS, null), ids)
        prefs.edit()
            .putString(PENDING_ACTIONS, queue)
            .putString(CONSUMED_IDS, consumed)
            .commit()
    }

    /**
     * Cold widget tap, fully native. Reads the last snapshot under [WIDGET_LOCK],
     * appends one durable tap, and optimistically flips `isSleeping`. Never writes
     * HP, XP, history or a wake check-in.
     */
    fun appendWidgetTap(nowMs: Long, uniqueId: String, zone: TimeZone = TimeZone.getDefault()): TapResult =
        synchronized(WIDGET_LOCK) {
            val snapshot = WidgetSnapshot.decode(prefs.getString(WIDGET_SNAPSHOT, null)) ?: return TapResult(TapOutcome.NEEDS_APP)
            if (!snapshot.hasHero) return TapResult(TapOutcome.NEEDS_APP)
            val action = if (snapshot.isSleeping) "wake" else "sleep"
            val atMin = NoonTime.localNoonMinute(nowMs, zone)
            val tap = WidgetAction(action, atMin, nowMs, uniqueId)
            val queue = WidgetActions.append(prefs.getString(PENDING_ACTIONS, null), tap)
            val committed = prefs.edit()
                .putString(PENDING_ACTIONS, queue)
                .putString(WIDGET_SNAPSHOT, snapshot.toggled().toJson())
                .commit()
            if (committed) TapResult(TapOutcome.ENQUEUED, action, atMin) else TapResult(TapOutcome.FAILED)
        }

    fun consumedWidgetIds(): List<String> = ConsumedIds.decode(prefs.getString(CONSUMED_IDS, null))

    // ------------------------------------------------------- reminders/alarms

    fun reminderConfig(): ReminderConfig = ReminderConfig.decode(prefs.getString(REMINDER_CONFIG, null))

    fun hasReminderConfig(): Boolean = prefs.contains(REMINDER_CONFIG)

    fun saveReminderConfig(config: ReminderConfig): Boolean =
        prefs.edit().putString(REMINDER_CONFIG, config.toJson()).commit()

    fun clearReminderConfig(): Boolean = prefs.edit().remove(REMINDER_CONFIG).commit()

    fun alarmConfig(): AlarmConfig = AlarmConfig.decode(prefs.getString(ALARM_CONFIG, null))

    /** The explicit `alarm_enabled` mirror keeps “off by default” inspectable. */
    fun saveAlarmConfig(config: AlarmConfig): Boolean = prefs.edit()
        .putString(ALARM_CONFIG, config.toJson())
        .putBoolean(ALARM_ENABLED, config.enabled)
        .commit()

    fun alarmEnabled(): Boolean = prefs.getBoolean(ALARM_ENABLED, false)

    fun nextAlarmAtMs(): Long = prefs.getLong(ALARM_AT_MS, 0L)

    fun saveNextAlarmAtMs(atMs: Long): Boolean = prefs.edit().putLong(ALARM_AT_MS, atMs).commit()

    // ------------------------------------------------------------- deep links

    fun storePendingDeepLink(uri: String): Boolean =
        prefs.edit().putString(PENDING_DEEP_LINK, uri).commit()

    /** Consume once; an empty result means there is no cold-start link. */
    fun consumePendingDeepLink(): String = synchronized(DEEP_LINK_LOCK) {
        val uri = prefs.getString(PENDING_DEEP_LINK, null) ?: return ""
        if (prefs.edit().remove(PENDING_DEEP_LINK).commit()) uri else ""
    }

    companion object {
        const val FILE = "eightbitsleep_native_v1"
        const val LOCALE = "locale"
        const val PENDING_ACTIONS = "pending_widget_actions"
        const val CONSUMED_IDS = "consumed_widget_ids"
        const val WIDGET_SNAPSHOT = "widget_snapshot_json"
        const val REMINDER_CONFIG = "reminder_config_json"
        const val ALARM_CONFIG = "alarm_config_json"
        const val ALARM_ENABLED = "alarm_enabled"
        const val ALARM_AT_MS = "alarm_next_at_ms"
        const val PENDING_DEEP_LINK = "pending_deep_link"
        val WIDGET_LOCK = Any()
        private val DEEP_LINK_LOCK = Any()
    }
}
