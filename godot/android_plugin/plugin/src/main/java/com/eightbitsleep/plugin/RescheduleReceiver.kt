package com.eightbitsleep.plugin

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.util.Log

/**
 * Rebuilds enabled alarms and future reminders after boot, a manual clock change,
 * a timezone change, or a grant/revocation of exact-alarm access.
 */
class RescheduleReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        when (intent.action) {
            Intent.ACTION_BOOT_COMPLETED,
            Intent.ACTION_TIME_CHANGED,
            Intent.ACTION_TIMEZONE_CHANGED,
            ACTION_EXACT_ALARM_PERMISSION_CHANGED -> {
                Log.i(TAG, "rescheduling after ${intent.action}")
                AlarmScheduler(context).reschedule()
                NotificationScheduler(context).resync()
            }
        }
    }

    companion object {
        const val ACTION_EXACT_ALARM_PERMISSION_CHANGED =
            "android.app.action.SCHEDULE_EXACT_ALARM_PERMISSION_STATE_CHANGED"
        private const val TAG = "EightBitSleep"
    }
}
