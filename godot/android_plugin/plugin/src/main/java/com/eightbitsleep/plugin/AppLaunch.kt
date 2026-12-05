package com.eightbitsleep.plugin

import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.util.Log

/** Brings Godot to the foreground without triggering any game turn. */
internal object AppLaunch {
    private const val FLAGS = Intent.FLAG_ACTIVITY_NEW_TASK or
        Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP

    fun intent(context: Context): Intent? =
        context.packageManager.getLaunchIntentForPackage(context.packageName)?.apply { addFlags(FLAGS) }

    fun pending(context: Context, requestCode: Int): PendingIntent? {
        val target = intent(context) ?: return null
        return PendingIntent.getActivity(
            context,
            requestCode,
            target,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
    }

    fun launch(context: Context): Boolean {
        val target = intent(context) ?: return false
        return try {
            context.startActivity(target)
            true
        } catch (error: RuntimeException) {
            Log.w("EightBitSleep", "Cannot open app (${error.javaClass.simpleName})")
            false
        }
    }
}
