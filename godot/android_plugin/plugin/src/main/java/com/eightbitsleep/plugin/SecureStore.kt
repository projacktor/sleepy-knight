package com.eightbitsleep.plugin

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import java.security.KeyStore
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey

internal class SecureStore(context: Context) {
    private val prefs = context.getSharedPreferences("eightbitsleep_sealed_v1", Context.MODE_PRIVATE)

    fun put(slot: String, value: String): Boolean {
        if (!SecureSlots.accepts(slot, value)) return false
        val sealed = SealedValue.encrypt(key(create = true) ?: return false, slot, value)
        return prefs.edit().putString(slot, Base64.encodeToString(sealed, Base64.NO_WRAP)).commit()
    }

    fun get(slot: String): String {
        if (!SecureSlots.permitted(slot)) return ""
        val sealed = prefs.getString(slot, null) ?: return ""
        return SealedValue.decrypt(key(create = false) ?: return "", slot, Base64.decode(sealed, Base64.NO_WRAP))
    }

    fun erase(slot: String) = SecureSlots.permitted(slot) && prefs.edit().remove(slot).commit()

    private fun key(create: Boolean): SecretKey? = synchronized(KEY_LOCK) {
        val keys = KeyStore.getInstance(PROVIDER).apply { load(null) }
        (keys.getKey(ALIAS, null) as? SecretKey)?.let { return it }
        if (!create) return null
        val spec = KeyGenParameterSpec.Builder(ALIAS, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
            .setKeySize(256).setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE).build()
        KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, PROVIDER).apply { init(spec) }.generateKey()
    }

    companion object {
        private const val ALIAS = "eightbitsleep.aes.v1"
        private const val PROVIDER = "AndroidKeyStore"
        private val KEY_LOCK = Any()
    }
}
