package com.eightbitsleep.plugin

import android.app.Notification
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.media.AudioAttributes
import android.media.MediaPlayer
import android.media.Ringtone
import android.media.RingtoneManager
import android.os.Build
import android.os.IBinder
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import android.util.Log
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat

/**
 * High-priority foreground service that keeps looping alarm audio and vibration
 * until the player taps Dismiss. There is no snooze action anywhere.
 */
class AlarmRingingService : Service() {
    private var player: MediaPlayer? = null
    private var ringtone: Ringtone? = null
    private var vibrator: Vibrator? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        Notifications.ensureChannels(this)
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_STOP) {
            stopRinging()
            return START_NOT_STICKY
        }
        startForeground(NOTIFICATION_ID, buildNotification())
        startSound()
        startVibration()
        showAlarmActivity()
        return START_STICKY
    }

    override fun onDestroy() {
        releaseSound()
        stopVibration()
        super.onDestroy()
    }

    private fun buildNotification(): Notification {
        val localized = NativePreferences(this).localizedContext()
        val fullScreen = PendingIntent.getActivity(
            this,
            REQUEST_ALARM_ACTIVITY,
            Intent(this, AlarmActivity::class.java)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val dismiss = PendingIntent.getBroadcast(
            this,
            REQUEST_DISMISS,
            Intent(this, AlarmReceiver::class.java).setAction(AlarmReceiver.ACTION_DISMISS),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        return NotificationCompat.Builder(localized, Notifications.CHANNEL_ALARM)
            .setSmallIcon(R.drawable.ic_notification)
            .setContentTitle(localized.getString(R.string.ebs_alarm_label))
            .setContentText(localized.getString(R.string.ebs_alarm_body))
            .setCategory(NotificationCompat.CATEGORY_ALARM)
            .setPriority(NotificationCompat.PRIORITY_MAX)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setOngoing(true)
            .setAutoCancel(false)
            .setShowWhen(true)
            .setFullScreenIntent(fullScreen, true)
            .setContentIntent(fullScreen)
            .addAction(R.drawable.ic_notification, localized.getString(R.string.ebs_dismiss), dismiss)
            .build()
    }

    private fun startSound() {
        val uri = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_ALARM)
            ?: RingtoneManager.getDefaultUri(RingtoneManager.TYPE_NOTIFICATION)
            ?: return
        try {
            player = MediaPlayer().apply {
                setAudioAttributes(
                    AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_ALARM)
                        .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                        .build(),
                )
                setDataSource(this@AlarmRingingService, uri)
                isLooping = true
                prepare()
                start()
            }
        } catch (error: Exception) {
            releaseSound()
            Log.w(TAG, "alarm media unavailable; using ringtone (${error.javaClass.simpleName})")
            try {
                ringtone = RingtoneManager.getRingtone(this, uri)?.apply {
                    audioAttributes = AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_ALARM)
                        .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                        .build()
                    if (Build.VERSION.SDK_INT >= 28) isLooping = true
                    play()
                }
            } catch (fallback: Exception) {
                Log.w(TAG, "alarm sound unavailable (${fallback.javaClass.simpleName})")
            }
        }
    }

    private fun startVibration() {
        vibrator = if (Build.VERSION.SDK_INT >= 31) {
            getSystemService(VibratorManager::class.java)?.defaultVibrator
        } else {
            @Suppress("DEPRECATION")
            getSystemService(VIBRATOR_SERVICE) as? Vibrator
        } ?: return
        try {
            vibrator?.vibrate(VibrationEffect.createWaveform(VIBRATION_PATTERN, 0))
        } catch (error: RuntimeException) {
            Log.w(TAG, "alarm vibration unavailable (${error.javaClass.simpleName})")
        }
    }

    private fun showAlarmActivity() {
        try {
            startActivity(
                Intent(this, AlarmActivity::class.java)
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP),
            )
        } catch (error: RuntimeException) {
            // Background activity launch limits are expected; the full-screen
            // intent on the notification is the locked-screen path.
            Log.i(TAG, "alarm activity deferred to full-screen intent")
        }
    }

    private fun stopRinging() {
        releaseSound()
        stopVibration()
        NotificationManagerCompat.from(this).cancel(NOTIFICATION_ID)
        stopForeground(STOP_FOREGROUND_REMOVE)
        stopSelf()
    }

    private fun releaseSound() {
        player?.run {
            try {
                stop()
            } catch (_: IllegalStateException) {
            }
            release()
        }
        player = null
        ringtone?.stop()
        ringtone = null
    }

    private fun stopVibration() {
        try {
            vibrator?.cancel()
        } catch (_: RuntimeException) {
        }
        vibrator = null
    }

    companion object {
        const val ACTION_STOP = "com.eightbitsleep.plugin.ALARM_STOP"
        const val NOTIFICATION_ID = 5301
        private const val REQUEST_ALARM_ACTIVITY = 5302
        private const val REQUEST_DISMISS = 5303
        private const val TAG = "EightBitSleep"
        private val VIBRATION_PATTERN = longArrayOf(0, 700, 500)

        fun start(context: Context) {
            val intent = Intent(context, AlarmRingingService::class.java)
                .setAction(AlarmReceiver.ACTION_RING)
            try {
                ContextCompat.startForegroundService(context, intent)
            } catch (error: RuntimeException) {
                Log.w(TAG, "alarm service unavailable (${error.javaClass.simpleName})")
            }
        }

        /** Stops audio/vibration, removes the notification and closes AlarmActivity. */
        fun dismiss(context: Context) {
            context.stopService(Intent(context, AlarmRingingService::class.java))
            NotificationManagerCompat.from(context).cancel(NOTIFICATION_ID)
            context.sendBroadcast(
                Intent(ACTION_STOP).setPackage(context.packageName),
            )
        }
    }
}
