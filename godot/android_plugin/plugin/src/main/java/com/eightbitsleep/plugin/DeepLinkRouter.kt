package com.eightbitsleep.plugin

import java.lang.ref.WeakReference

/**
 * Warm-start bridge: while Godot runs, a link is delivered as a signal. When the
 * game is closed the link is stored in preferences and consumed at startup.
 */
internal object DeepLinkRouter {
    const val SCHEME = "eightbitsleep"

    @Volatile
    private var plugin: WeakReference<EightBitSleep>? = null

    fun register(instance: EightBitSleep) {
        plugin = WeakReference(instance)
    }

    fun unregister(instance: EightBitSleep) {
        if (plugin?.get() === instance) plugin = null
    }

    fun accepts(uri: String?): Boolean =
        uri != null && uri.startsWith("$SCHEME://") && uri.length > SCHEME.length + 3

    fun deliver(uri: String): Boolean {
        val instance = plugin?.get() ?: return false
        return instance.deliverDeepLink(uri)
    }
}
