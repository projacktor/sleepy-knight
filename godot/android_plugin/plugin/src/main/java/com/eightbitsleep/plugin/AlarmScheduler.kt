package com.eightbitsleep.plugin

import android.app.AlarmManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import android.util.Log
import java.util.TimeZone

/**
 * Native wake-up alarm. Disabled by default. When enabled it rings once per day
 * at the target wake time; when exact-alarm access is unavailable it falls back
 * to `setAndAllowWhileIdle` instead of throwing SecurityException.
 */
internal class AlarmScheduler(private val context: Context) {
    private val prefs = NativePreferences(context)

    fun sync(config: AlarmConfig, nowMs: Long = System.currentTimeMillis()): Boolean {
        if (!prefs.saveAlarmConfig(config)) return false
        cancelPending()
        if (!config.enabled) {
            prefs.saveNextAlarmAtMs(0)
            Log.i(TAG, "alarm disabled")
            return true
        }
        val atMs = NoonTime.nextTrigger(nowMs, config.wakeMin, TimeZone.getDefault())
        return scheduleAt(atMs)
    }

    /** Replan from the persisted config after boot, a clock change or a permission change. */
    fun reschedule(nowMs: Long = System.currentTimeMillis()): Boolean {
        val config = prefs.alarmConfig()
        if (!config.enabled) {
            cancelPending()
            prefs.saveNextAlarmAtMs(0)
            return true
        }
        cancelPending()
        return scheduleAt(NoonTime.nextTrigger(nowMs, config.wakeMin, TimeZone.getDefault()))
    }

    /** Called when the alarm actually fires; queues the next day while enabled. */
    fun scheduleAfterRing(nowMs: Long = System.currentTimeMillis()) {
        val config = prefs.alarmConfig()
        if (!config.enabled) {
            prefs.saveNextAlarmAtMs(0)
            return
        }
        val atMs = NoonTime.nextTrigger(nowMs + RING_MARGIN_MS, config.wakeMin, TimeZone.getDefault())
        scheduleAt(atMs)
    }

    fun cancel(): Boolean {
        cancelPending()
        prefs.saveNextAlarmAtMs(0)
        return true
    }

    fun nextAtMs(): Long = if (prefs.alarmConfig().enabled) prefs.nextAlarmAtMs() else 0L

    fun canScheduleExact(): Boolean {
        if (Build.VERSION.SDK_INT < 31) return true
        val manager = context.getSystemService(AlarmManager::class.java) ?: return false
        return manager.canScheduleExactAlarms()
    }

    fun openSettings(): Boolean {
        if (Build.VERSION.SDK_INT < 31) return false
        return try {
            context.startActivity(
                Intent(Settings.ACTION_REQUEST_SCHEDULE_EXACT_ALARM, Uri.parse("package:${context.packageName}"))
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
            )
            true
        } catch (error: RuntimeException) {
            Log.w(TAG, "exact alarm settings unavailable (${error.javaClass.simpleName})")
            false
        }
    }

    private fun scheduleAt(atMs: Long): Boolean {
        val manager = context.getSystemService(AlarmManager::class.java) ?: return false
        val pending = pending()
        if (canScheduleExact()) {
            try {
                manager.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, atMs, pending)
                prefs.saveNextAlarmAtMs(atMs)
                Log.i(TAG, "alarm scheduled exact at=$atMs")
                return true
            } catch (error: SecurityException) {
                Log.w(TAG, "exact alarm denied; using idle fallback")
            } catch (error: IllegalArgumentException) {
                Log.w(TAG, "exact alarm rejected; using idle fallback")
            }
        }
        return try {
            manager.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, atMs, pending)
            prefs.saveNextAlarmAtMs(atMs)
            Log.i(TAG, "alarm scheduled idle at=$atMs")
            true
        } catch (error: RuntimeException) {
            Log.w(TAG, "alarm not scheduled (${error.javaClass.simpleName})")
            false
        }
    }

    private fun cancelPending() {
        val manager = context.getSystemService(AlarmManager::class.java) ?: return
        PendingIntent.getBroadcast(
            context,
            REQUEST_RING,
            Intent(context, AlarmReceiver::class.java).setAction(AlarmReceiver.ACTION_RING),
            PendingIntent.FLAG_NO_CREATE or PendingIntent.FLAG_IMMUTABLE,
        )?.let(manager::cancel)
    }

    private fun pending(): PendingIntent {
        val intent = Intent(context, AlarmReceiver::class.java).setAction(AlarmReceiver.ACTION_RING)
        return PendingIntent.getBroadcast(
            context,
            REQUEST_RING,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
    }

    companion object {
        const val REQUEST_RING = 5301
        private const val RING_MARGIN_MS = 60_000L
        private const val TAG = "EightBitSleep"
    }
}
