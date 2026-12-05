package com.eightbitsleep.plugin

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.view.View
import android.widget.RemoteViews

/**
 * Renders both launcher widgets from the last Godot snapshot. All labels come
 * from `NativePreferences(context).localizedContext()`, so changing the game
 * language updates widgets even when Godot is closed.
 */
internal object SleepWidgets {
    private const val TOGGLE_REQUEST = 6101
    private const val HERO_DP = 48
    private const val HEART_DP = 10

    fun refreshAll(context: Context) {
        val manager = AppWidgetManager.getInstance(context) ?: return
        val prefs = NativePreferences(context)
        val snapshot = WidgetSnapshot.decodeLenient(prefs.widgetSnapshot())
        val localized = prefs.localizedContext()
        renderStats(context, localized, manager, snapshot)
        renderToggle(context, localized, manager, snapshot)
    }

    private fun renderStats(
        context: Context,
        localized: Context,
        manager: AppWidgetManager,
        snapshot: WidgetSnapshot,
    ) {
        val ids = manager.getAppWidgetIds(ComponentName(context, SleepStatsWidgetProvider::class.java))
        if (ids.isEmpty()) return
        val strings = localized.resources
        val views = RemoteViews(context.packageName, R.layout.widget_sleep_stats)
        if (snapshot.hasHero) {
            views.setViewVisibility(R.id.widget_hero, View.VISIBLE)
            WidgetArt.hero(localized, snapshot.heroType, WidgetArt.dp(localized, HERO_DP))?.let {
                views.setImageViewBitmap(R.id.widget_hero, it)
            }
            views.setTextViewText(R.id.widget_name, snapshot.heroName.ifBlank { strings.getString(R.string.ebs_app_name) })
            views.setTextViewText(R.id.widget_level, strings.getString(R.string.ebs_widget_level, snapshot.level))
            views.setTextViewText(R.id.widget_streak, strings.getString(R.string.ebs_widget_streak, snapshot.streak))
            views.setTextViewText(
                R.id.widget_status,
                strings.getString(
                    if (snapshot.isSleeping) R.string.ebs_widget_status_sleeping else R.string.ebs_widget_status_awake,
                ),
            )
            WidgetArt.hearts(
                localized,
                snapshot.hp,
                snapshot.maxHp.coerceAtLeast(1),
                WidgetArt.dp(localized, HEART_DP),
            )?.let { views.setImageViewBitmap(R.id.widget_hearts, it) }
        } else {
            views.setViewVisibility(R.id.widget_hero, View.INVISIBLE)
            views.setTextViewText(R.id.widget_name, strings.getString(R.string.ebs_widget_no_hero))
            views.setTextViewText(R.id.widget_level, "")
            views.setTextViewText(R.id.widget_streak, "")
            views.setTextViewText(R.id.widget_status, "")
            views.setImageViewBitmap(R.id.widget_hearts, null)
        }
        AppLaunch.pending(context, TOGGLE_REQUEST + 1)?.let {
            views.setOnClickPendingIntent(R.id.widget_stats_root, it)
        }
        for (id in ids) manager.updateAppWidget(id, views)
    }

    private fun renderToggle(
        context: Context,
        localized: Context,
        manager: AppWidgetManager,
        snapshot: WidgetSnapshot,
    ) {
        val ids = manager.getAppWidgetIds(ComponentName(context, SleepToggleWidgetProvider::class.java))
        if (ids.isEmpty()) return
        val strings = localized.resources
        val views = RemoteViews(context.packageName, R.layout.widget_sleep_toggle)
        val sleeping = snapshot.hasHero && snapshot.isSleeping
        views.setTextViewText(
            R.id.widget_toggle_label,
            strings.getString(if (sleeping) R.string.ebs_wake else R.string.ebs_sleep),
        )
        views.setImageViewResource(
            R.id.widget_toggle_icon,
            if (sleeping) R.drawable.ic_widget_wake else R.drawable.ic_widget_sleep,
        )
        views.setOnClickPendingIntent(R.id.widget_toggle_root, tapIntent(context))
        for (id in ids) manager.updateAppWidget(id, views)
    }

    private fun tapIntent(context: Context): PendingIntent? {
        val intent = Intent(context, SleepToggleWidgetProvider::class.java)
            .setAction(SleepToggleWidgetProvider.ACTION_TOGGLE)
        return PendingIntent.getBroadcast(
            context,
            TOGGLE_REQUEST,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
    }
}
