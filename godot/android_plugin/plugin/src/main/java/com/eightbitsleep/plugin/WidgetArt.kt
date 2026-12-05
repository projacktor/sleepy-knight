package com.eightbitsleep.plugin

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.Rect
import androidx.core.content.ContextCompat
import kotlin.math.roundToInt

/**
 * Crisp nearest-neighbour widget art. Bundled drawables are small first-frame
 * hero icons and hearts; scaling with `filter = false` keeps pixel edges sharp.
 */
internal object WidgetArt {
    fun dp(context: Context, value: Int): Int = (value * context.resources.displayMetrics.density).roundToInt()

    fun hero(context: Context, type: String, sizePx: Int): Bitmap? {
        if (type !in WidgetSnapshot.HERO_TYPES) return null
        val id = context.resources.getIdentifier("hero_$type", "drawable", context.packageName)
        if (id == 0) return null
        return scaled(context, id, sizePx)
    }

    fun hearts(context: Context, hp: Int, maxHp: Int, heartPx: Int): Bitmap? {
        if (maxHp <= 0 || heartPx <= 0) return null
        val full = scaled(context, R.drawable.heart_full, heartPx) ?: return null
        val empty = scaled(context, R.drawable.heart_empty, heartPx) ?: full
        val bitmap = Bitmap.createBitmap(maxHp * heartPx, heartPx, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        val paint = Paint().apply {
            isFilterBitmap = false
            isAntiAlias = false
        }
        for (slot in 0 until maxHp) {
            val source = if (slot < hp.coerceAtLeast(0)) full else empty
            val left = slot * heartPx
            canvas.drawBitmap(source, null, Rect(left, 0, left + heartPx, heartPx), paint)
        }
        return bitmap
    }

    private fun scaled(context: Context, resource: Int, sizePx: Int): Bitmap? {
        val drawable = ContextCompat.getDrawable(context, resource) ?: return null
        val width = drawable.intrinsicWidth.coerceAtLeast(1)
        val height = drawable.intrinsicHeight.coerceAtLeast(1)
        val source = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(source)
        drawable.setBounds(0, 0, width, height)
        drawable.draw(canvas)
        return Bitmap.createScaledBitmap(source, sizePx, sizePx, false)
    }
}
