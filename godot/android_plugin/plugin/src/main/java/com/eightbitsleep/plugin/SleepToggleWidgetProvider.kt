package com.eightbitsleep.plugin

import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.Context
import android.content.Intent
import android.os.Bundle
import android.util.Log
import java.util.UUID

/**
 * 2×1 launcher widget. A tap with Godot closed is handled entirely here: one
 * `{action, atMin, tapTimestamp, uniqueId}` row is appended to the durable queue
 * and both widgets flip optimistically. Godot applies and acknowledges it later.
 */
class SleepToggleWidgetProvider : AppWidgetProvider() {
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        SleepWidgets.refreshAll(context)
    }

    override fun onAppWidgetOptionsChanged(
        context: Context,
        manager: AppWidgetManager,
        appWidgetId: Int,
        newOptions: Bundle,
    ) {
        SleepWidgets.refreshAll(context)
    }

    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action == ACTION_TOGGLE) {
            handleTap(context)
            return
        }
        super.onReceive(context, intent)
    }

    private fun handleTap(context: Context) {
        val result = NativePreferences(context).appendWidgetTap(
            System.currentTimeMillis(),
            UUID.randomUUID().toString(),
        )
        when (result.outcome) {
            TapOutcome.ENQUEUED -> {
                Log.i(TAG, "widget tap queued action=${result.action} atMin=${result.atMin}")
                SleepWidgets.refreshAll(context)
            }
            TapOutcome.NEEDS_APP -> {
                Log.i(TAG, "widget tap without hero opens app")
                AppLaunch.launch(context)
            }
            TapOutcome.FAILED -> {
                Log.w(TAG, "widget tap not persisted")
                SleepWidgets.refreshAll(context)
            }
        }
    }

    companion object {
        const val ACTION_TOGGLE = "com.eightbitsleep.plugin.WIDGET_TOGGLE"
        private const val TAG = "EightBitSleep"
    }
}
