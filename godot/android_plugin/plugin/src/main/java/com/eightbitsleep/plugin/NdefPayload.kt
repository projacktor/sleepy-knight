package com.eightbitsleep.plugin

import android.nfc.NdefRecord

/**
 * NDEF parsing kept independent from Android framework classes so the payload
 * rules are covered by JVM tests. The wrapper maps NdefRecord TNFS to these
 * decoders; a tag without a supported record simply yields no payload.
 */
internal object NdefPayload {
    private val URI_PREFIXES = arrayOf(
        "", "http://www.", "https://www.", "http://", "https://", "tel:", "mailto:",
        "ftp://anonymous:anonymous@", "ftp://ftp.", "ftps://", "sftp://", "smb://",
        "nfs://", "ftp://", "dav://", "news:", "telnet://", "imap:", "rtsp://",
        "urn:", "pop:", "sip:", "sips:", "tftp:", "btspp://", "btl2cap://",
        "btgoep://", "tcpobex://", "irdaobex://", "file://", "urn:epc:id:",
        "urn:epc:tag:", "urn:epc:pat:", "urn:epc:raw:", "urn:epc:", "urn:nfc:",
    )

    /** NFC Forum URI record: one identifier-code byte followed by UTF-8 text. */
    fun decodeUri(payload: ByteArray): String? {
        if (payload.isEmpty()) return null
        val code = payload[0].toInt() and 0xFF
        val prefix = URI_PREFIXES.getOrNull(code) ?: return null
        val rest = payload.copyOfRange(1, payload.size).toString(Charsets.UTF_8)
        val uri = prefix + rest
        return uri.takeIf { it.isNotBlank() }
    }

    /** NFC Forum Text record: status byte, language code, then UTF-8 or UTF-16 text. */
    fun decodeText(payload: ByteArray): String? {
        if (payload.isEmpty()) return null
        val status = payload[0].toInt() and 0xFF
        val languageLength = status and 0x3F
        if (languageLength > payload.size - 1) return null
        val textStart = 1 + languageLength
        if (textStart > payload.size) return null
        val charset = if (status and 0x80 != 0) Charsets.UTF_16 else Charsets.UTF_8
        return payload.copyOfRange(textStart, payload.size).toString(charset).takeIf { it.isNotBlank() }
    }

    /** First valid URI or Text record in a tag, in record order. */
    fun extract(records: Array<out NdefRecord>): String? {
        for (record in records) {
            val payload = record.payload ?: continue
            when {
                record.tnf == NdefRecord.TNF_WELL_KNOWN &&
                    record.type.contentEquals(NdefRecord.RTD_URI) -> decodeUri(payload)?.let { return it }
                record.tnf == NdefRecord.TNF_WELL_KNOWN &&
                    record.type.contentEquals(NdefRecord.RTD_TEXT) -> decodeText(payload)?.let { return it }
            }
        }
        return null
    }
}
