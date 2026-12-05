package com.eightbitsleep.plugin

import java.io.File
import java.util.Locale

internal data class ShareImage(val file: File, val mime: String)

internal object ShareImages {
    fun resolve(root: File, path: String): ShareImage? {
        val file = File(path).canonicalFile
        if (!file.path.startsWith(root.canonicalPath + File.separator) || !file.isFile || !file.canRead()) return null
        val mime = when (file.extension.lowercase(Locale.ROOT)) {
            "png" -> "image/png"
            "jpg", "jpeg" -> "image/jpeg"
            "webp" -> "image/webp"
            else -> return null
        }
        return ShareImage(file, mime)
    }
}
