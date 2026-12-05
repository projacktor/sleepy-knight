package com.eightbitsleep.plugin

import android.Manifest
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat

/** Native localized channels and permission checks for reminders and the alarm. */
internal object Notifications {
    const val CHANNEL_BEDTIME = "ebs_bedtime"
    const val CHANNEL_MORNING = "ebs_morning"
    const val CHANNEL_ALARM = "ebs_alarm"

    fun permitted(context: Context): Boolean {
        if (Build.VERSION.SDK_INT >= 33 &&
            ContextCompat.checkSelfPermission(context, Manifest.permission.POST_NOTIFICATIONS) !=
            PackageManager.PERMISSION_GRANTED
        ) {
            return false
        }
        return NotificationManagerCompat.from(context).areNotificationsEnabled()
    }

    fun ensureChannels(context: Context) {
        if (Build.VERSION.SDK_INT < 26) return
        val localized = NativePreferences(context).localizedContext()
        val manager = context.getSystemService(NotificationManager::class.java) ?: return
        val bed = NotificationChannel(
            CHANNEL_BEDTIME,
            localized.getString(R.string.ebs_channel_bedtime),
            NotificationManager.IMPORTANCE_DEFAULT,
        )
        val morning = NotificationChannel(
            CHANNEL_MORNING,
            localized.getString(R.string.ebs_channel_morning),
            NotificationManager.IMPORTANCE_DEFAULT,
        )
        val alarm = NotificationChannel(
            CHANNEL_ALARM,
            localized.getString(R.string.ebs_channel_alarm),
            NotificationManager.IMPORTANCE_HIGH,
        ).apply {
            // Audio and vibration are driven by AlarmRingingService so they keep
            // looping until Dismiss; the channel must not add a second sound.
            setSound(null, null)
            enableVibration(false)
            lockscreenVisibility = NotificationCompat.VISIBILITY_PUBLIC
        }
        manager.createNotificationChannels(listOf(bed, morning, alarm))
    }

    fun reminder(
        context: Context,
        channel: String,
        title: String,
        text: String,
        notificationId: Int,
    ): android.app.Notification {
        val localized = NativePreferences(context).localizedContext()
        val contentIntent: PendingIntent? = AppLaunch.pending(context, notificationId + 100)
        return NotificationCompat.Builder(localized, channel)
            .setSmallIcon(R.drawable.ic_notification)
            .setContentTitle(title)
            .setContentText(text)
            .setContentIntent(contentIntent)
            .setAutoCancel(true)
            .setPriority(NotificationCompat.PRIORITY_DEFAULT)
            .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
            .build()
    }

    fun cancel(context: Context, ids: IntArray) {
        val manager = NotificationManagerCompat.from(context)
        for (id in ids) manager.cancel(id)
    }
}
