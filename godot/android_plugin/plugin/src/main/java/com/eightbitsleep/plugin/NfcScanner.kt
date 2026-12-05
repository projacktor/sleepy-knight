package com.eightbitsleep.plugin

import android.app.Activity
import android.content.Context
import android.content.pm.PackageManager
import android.nfc.NfcAdapter
import android.nfc.Tag
import android.nfc.tech.Ndef
import android.util.Log

/**
 * Foreground reader-mode NFC scan for quote tags. Missing hardware, a disabled
 * radio or an unreadable tag only emits `nfc_error`; play is never blocked.
 */
internal class NfcScanner(
    private val context: Context,
    private val onScanned: (String) -> Unit,
    private val onError: (String) -> Unit,
) : NfcAdapter.ReaderCallback {
    private var activity: Activity? = null

    fun supported(): Boolean =
        context.packageManager.hasSystemFeature(PackageManager.FEATURE_NFC) || adapter() != null

    fun enabled(): Boolean = supported() && adapter()?.isEnabled == true

    fun start(activity: Activity?): Boolean {
        if (activity == null) {
            onError("no_activity")
            return false
        }
        if (!supported()) {
            onError("unsupported")
            return false
        }
        val adapter = adapter()
        if (adapter == null) {
            onError("unsupported")
            return false
        }
        if (!adapter.isEnabled) {
            onError("disabled")
            return false
        }
        return try {
            this.activity = activity
            adapter.enableReaderMode(activity, this, READER_FLAGS, null)
            true
        } catch (error: RuntimeException) {
            Log.w(TAG, "NFC reader unavailable (${error.javaClass.simpleName})")
            this.activity = null
            onError("unavailable")
            false
        }
    }

    fun stop(): Boolean {
        val current = activity ?: return false
        return try {
            adapter()?.disableReaderMode(current)
            activity = null
            true
        } catch (error: RuntimeException) {
            Log.w(TAG, "NFC reader stop failed (${error.javaClass.simpleName})")
            activity = null
            false
        }
    }

    override fun onTagDiscovered(tag: Tag) {
        val raw = try {
            val ndef = Ndef.get(tag)
            val message = ndef?.cachedNdefMessage ?: ndef?.ndefMessage
            message?.let { NdefPayload.extract(it.records) }
        } catch (error: Exception) {
            Log.w(TAG, "NFC tag unreadable (${error.javaClass.simpleName})")
            null
        }
        if (raw.isNullOrBlank()) {
            onError("unreadable")
            return
        }
        // One valid quote stops reader mode; the caller can start a new scan.
        stop()
        onScanned(raw)
    }

    private fun adapter(): NfcAdapter? = try {
        NfcAdapter.getDefaultAdapter(context)
    } catch (_: RuntimeException) {
        null
    }

    companion object {
        private const val TAG = "EightBitSleep"
        private const val READER_FLAGS = NfcAdapter.FLAG_READER_NFC_A or
            NfcAdapter.FLAG_READER_NFC_B or
            NfcAdapter.FLAG_READER_NFC_F or
            NfcAdapter.FLAG_READER_NFC_V
    }
}
