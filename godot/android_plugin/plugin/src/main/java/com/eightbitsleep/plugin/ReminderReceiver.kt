package com.eightbitsleep.plugin

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.util.Log

/**
 * Delivers a local reminder and then schedules the next day's occurrence. The
 * notification text is resolved with the saved game language; tapping it opens
 * the app and never starts a sleep/wake turn.
 */
class ReminderReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val kind = intent.action ?: return
        // Fire times may drift by a few seconds; advance past today's slot so the
        // reschedule lands on the next day instead of repeating immediately.
        NotificationScheduler(context).resync(System.currentTimeMillis() + RESCHEDULE_MARGIN_MS)
        if (!Notifications.permitted(context)) {
            Log.i(TAG, "reminder delivered without notification permission")
            return
        }
        Notifications.ensureChannels(context)
        val localized = NativePreferences(context).localizedContext()
        when (kind) {
            ACTION_BEDTIME -> Notifications.reminder(
                context,
                Notifications.CHANNEL_BEDTIME,
                localized.getString(R.string.ebs_notification_bedtime_title),
                localized.getString(R.string.ebs_notification_bedtime_body),
                NotificationScheduler.NOTIFICATION_BEDTIME,
            ).let {
                androidx.core.app.NotificationManagerCompat.from(context)
                    .notify(NotificationScheduler.NOTIFICATION_BEDTIME, it)
            }
            ACTION_MORNING -> Notifications.reminder(
                context,
                Notifications.CHANNEL_MORNING,
                localized.getString(R.string.ebs_notification_morning_title),
                localized.getString(R.string.ebs_notification_morning_body),
                NotificationScheduler.NOTIFICATION_MORNING,
            ).let {
                androidx.core.app.NotificationManagerCompat.from(context)
                    .notify(NotificationScheduler.NOTIFICATION_MORNING, it)
            }
        }
    }

    companion object {
        const val ACTION_BEDTIME = "com.eightbitsleep.plugin.REMINDER_BEDTIME"
        const val ACTION_MORNING = "com.eightbitsleep.plugin.REMINDER_MORNING"
        private const val RESCHEDULE_MARGIN_MS = 60_000L
        private const val TAG = "EightBitSleep"
    }
}
