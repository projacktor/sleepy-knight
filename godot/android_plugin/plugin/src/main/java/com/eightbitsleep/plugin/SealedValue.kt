package com.eightbitsleep.plugin

import javax.crypto.Cipher
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

internal object SealedValue {
    private const val SUITE = "AES/GCM/NoPadding"
    private const val IV_SIZE = 12
    private const val TAG_BITS = 128

    fun encrypt(key: SecretKey, slot: String, value: String): ByteArray {
        val cipher = Cipher.getInstance(SUITE)
        cipher.init(Cipher.ENCRYPT_MODE, key)
        require(cipher.iv.size == IV_SIZE)
        cipher.updateAAD(slot.toByteArray(Charsets.UTF_8))
        return cipher.iv + cipher.doFinal(value.toByteArray(Charsets.UTF_8))
    }

    fun decrypt(key: SecretKey, slot: String, sealed: ByteArray): String {
        require(sealed.size >= IV_SIZE + TAG_BITS / 8)
        val cipher = Cipher.getInstance(SUITE)
        cipher.init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(TAG_BITS, sealed, 0, IV_SIZE))
        cipher.updateAAD(slot.toByteArray(Charsets.UTF_8))
        return cipher.doFinal(sealed, IV_SIZE, sealed.size - IV_SIZE).toString(Charsets.UTF_8)
    }
}
