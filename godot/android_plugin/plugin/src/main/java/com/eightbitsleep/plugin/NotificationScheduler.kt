package com.eightbitsleep.plugin

import android.app.AlarmManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.util.Log
import java.util.TimeZone

/**
 * Schedules the two daily reminders. Delivery or a tap never starts a game
 * turn; the notification only opens the app. Re-synced on state/locale changes,
 * app start and after reboot or a clock change.
 */
internal class NotificationScheduler(private val context: Context) {
    private val prefs = NativePreferences(context)

    fun sync(config: ReminderConfig, nowMs: Long = System.currentTimeMillis()): Boolean {
        if (!prefs.saveReminderConfig(config)) return false
        Notifications.ensureChannels(context)
        cancelPending()
        val targets = ReminderSchedule.next(nowMs, config, TimeZone.getDefault())
        val bedtime = schedule(
            ReminderReceiver.ACTION_BEDTIME,
            REQUEST_BEDTIME,
            targets.bedtimeAtMs,
        )
        val morning = schedule(
            ReminderReceiver.ACTION_MORNING,
            REQUEST_MORNING,
            targets.morningAtMs,
        )
        Log.i(TAG, "reminders next bedtime=${targets.bedtimeAtMs} morning=${targets.morningAtMs}")
        return bedtime && morning
    }

    /** Recompute future reminders from the last game state without changing it. */
    fun resync(nowMs: Long = System.currentTimeMillis()): Boolean {
        if (!prefs.hasReminderConfig()) return true
        return sync(prefs.reminderConfig(), nowMs)
    }

    fun cancel(clearConfig: Boolean = false): Boolean {
        cancelPending()
        Notifications.cancel(context, intArrayOf(NOTIFICATION_BEDTIME, NOTIFICATION_MORNING))
        if (clearConfig) prefs.clearReminderConfig()
        return true
    }

    private fun schedule(action: String, requestCode: Int, atMs: Long): Boolean {
        val manager = context.getSystemService(AlarmManager::class.java) ?: return false
        return try {
            manager.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, atMs, pending(action, requestCode))
            true
        } catch (error: RuntimeException) {
            Log.w(TAG, "reminder not scheduled (${error.javaClass.simpleName})")
            false
        }
    }

    private fun cancelPending() {
        val manager = context.getSystemService(AlarmManager::class.java) ?: return
        for ((action, request) in listOf(
            ReminderReceiver.ACTION_BEDTIME to REQUEST_BEDTIME,
            ReminderReceiver.ACTION_MORNING to REQUEST_MORNING,
        )) {
            PendingIntent.getBroadcast(
                context,
                request,
                Intent(context, ReminderReceiver::class.java).setAction(action),
                PendingIntent.FLAG_NO_CREATE or PendingIntent.FLAG_IMMUTABLE,
            )?.let(manager::cancel)
        }
    }

    private fun pending(action: String, requestCode: Int): PendingIntent {
        val intent = Intent(context, ReminderReceiver::class.java).setAction(action)
        return PendingIntent.getBroadcast(
            context,
            requestCode,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
    }

    companion object {
        const val REQUEST_BEDTIME = 5101
        const val REQUEST_MORNING = 5102
        const val NOTIFICATION_BEDTIME = 5201
        const val NOTIFICATION_MORNING = 5202
        private const val TAG = "EightBitSleep"
    }
}
