package com.eightbitsleep.plugin

import android.app.Activity
import android.content.ClipData
import android.content.Intent
import android.util.Log
import androidx.core.content.FileProvider
import java.io.File

class ShareImageProvider : FileProvider()

internal object AndroidShares {
    fun text(activity: Activity, title: String, text: String): Boolean {
        if (text.isBlank()) return false
        return launch(activity, title, Intent(Intent.ACTION_SEND).apply {
            type = "text/plain"
            putExtra(Intent.EXTRA_SUBJECT, title)
            putExtra(Intent.EXTRA_TEXT, text)
        })
    }

    fun image(activity: Activity, path: String, title: String): Boolean {
        val image = ShareImages.resolve(File(activity.filesDir, "share"), path) ?: return false
        val uri = FileProvider.getUriForFile(activity, "${activity.packageName}.eightbitsleep.share", image.file)
        return launch(activity, title, Intent(Intent.ACTION_SEND).apply {
            type = image.mime
            putExtra(Intent.EXTRA_STREAM, uri)
            clipData = ClipData.newRawUri("", uri)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        })
    }

    private fun launch(activity: Activity, title: String, send: Intent): Boolean {
        if (activity.isFinishing || activity.isDestroyed) return false
        activity.runOnUiThread {
            try {
                if (!activity.isFinishing && !activity.isDestroyed) activity.startActivity(Intent.createChooser(send, title))
            } catch (_: RuntimeException) {
                Log.w("EightBitSleep", "Share sheet unavailable")
            }
        }
        return true
    }
}
