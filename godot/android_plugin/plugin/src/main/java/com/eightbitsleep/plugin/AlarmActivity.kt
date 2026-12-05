package com.eightbitsleep.plugin

import android.app.Activity
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.Build
import android.os.Bundle
import android.view.WindowManager
import android.widget.Button
import androidx.core.content.ContextCompat

/**
 * Full-screen alarm over the lock screen. The only action is Dismiss: no snooze,
 * no check-in, no HP/XP change. The alarm keeps ringing if the player leaves.
 */
class AlarmActivity : Activity() {
    private val stopReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            if (intent.action == AlarmRingingService.ACTION_STOP) finish()
        }
    }
    private var receiverRegistered = false

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (Build.VERSION.SDK_INT >= 27) {
            setShowWhenLocked(true)
            setTurnScreenOn(true)
        }
        @Suppress("DEPRECATION")
        window.addFlags(
            WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON or
                WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED or
                WindowManager.LayoutParams.FLAG_TURN_SCREEN_ON or
                WindowManager.LayoutParams.FLAG_DISMISS_KEYGUARD,
        )
        setContentView(R.layout.activity_alarm)
        findViewById<Button>(R.id.alarm_dismiss).setOnClickListener {
            AlarmRingingService.dismiss(this)
            finish()
        }
    }

    override fun onStart() {
        super.onStart()
        if (!receiverRegistered) {
            ContextCompat.registerReceiver(
                this,
                stopReceiver,
                IntentFilter(AlarmRingingService.ACTION_STOP),
                ContextCompat.RECEIVER_NOT_EXPORTED,
            )
            receiverRegistered = true
        }
    }

    override fun onStop() {
        if (receiverRegistered) {
            unregisterReceiver(stopReceiver)
            receiverRegistered = false
        }
        super.onStop()
    }

    /** Back must not silence the alarm; only the explicit Dismiss button does. */
    @Deprecated("Deprecated in Java")
    override fun onBackPressed() = Unit
}
