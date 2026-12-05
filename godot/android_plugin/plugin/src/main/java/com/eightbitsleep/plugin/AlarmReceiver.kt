package com.eightbitsleep.plugin

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.util.Log

/**
 * Entry point for the native alarm. RING starts the foreground ringing service;
 * DISMISS (notification action or AlarmActivity) stops it. Dismiss deliberately
 * touches no game state, records no wake check-in and appends no widget action.
 */
class AlarmReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        when (intent.action) {
            ACTION_RING -> {
                Log.i(TAG, "alarm fired")
                AlarmScheduler(context).scheduleAfterRing()
                AlarmRingingService.start(context)
            }
            ACTION_DISMISS -> {
                Log.i(TAG, "alarm dismissed")
                AlarmRingingService.dismiss(context)
            }
        }
    }

    companion object {
        const val ACTION_RING = "com.eightbitsleep.plugin.ALARM_RING"
        const val ACTION_DISMISS = "com.eightbitsleep.plugin.ALARM_DISMISS"
        private const val TAG = "EightBitSleep"
    }
}
