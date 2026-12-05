package com.eightbitsleep.plugin

import android.app.Activity
import android.content.Intent
import android.os.Bundle
import android.util.Log

/**
 * Invisible trampoline for `eightbitsleep://` links. It never edits game state:
 * it hands the URI to a running game (warm signal), or stores it for the next
 * cold start, and then brings GodotApp to the foreground.
 */
class DeepLinkActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val uri = intent?.dataString
        if (DeepLinkRouter.accepts(uri)) {
            val delivered = DeepLinkRouter.deliver(uri!!)
            if (!delivered) {
                NativePreferences(applicationContext).storePendingDeepLink(uri)
                Log.i(TAG, "deep link stored for cold start")
            }
        } else if (uri != null) {
            Log.w(TAG, "deep link rejected")
        }
        AppLaunch.launch(this)
        finish()
    }

    private companion object {
        const val TAG = "EightBitSleep"
    }
}
