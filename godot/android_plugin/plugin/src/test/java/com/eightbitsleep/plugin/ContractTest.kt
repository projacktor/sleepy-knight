package com.eightbitsleep.plugin

import org.junit.Assert.*
import org.junit.Test
import java.io.File
import java.nio.file.Files
import java.util.Locale
import javax.crypto.AEADBadTagException
import javax.crypto.KeyGenerator

class ContractTest {
    @Test fun deviceLocaleUsesOnlySupportedScripts() {
        val cases = mapOf("ru-UA" to "ru", "zh-Hans" to "zh-Hans", "zh-SG" to "zh-Hans",
            "zh-CN" to "zh-Hans", "zh-Hant-CN" to "en", "zh-TW" to "en", "fr" to "en")
        for ((device, expected) in cases) {
            assertEquals(device, expected, NativeLocale.deviceId(Locale.forLanguageTag(device)))
        }
    }

    @Test fun onlyCanonicalIdsMayBePersisted() {
        for (id in listOf("en", "ru", "zh-Hans")) assertTrue(NativeLocale.accepts(id))
        for (id in listOf("zh", "zh-CN", "ru_RU", "auto", "")) assertFalse(NativeLocale.accepts(id))
    }

    @Test fun queuePreservesTapTimeAndOrderSkippingInvalidAndDuplicateEntries() {
        val json = """[{"action":"sleep","atMin":690,"tapTimestamp":1700000000000,"uniqueId":"a"},
            null,{"action":"wake","atMin":3,"tapTimestamp":12,"uniqueId":"a"},
            {"action":"other","atMin":0,"tapTimestamp":12,"uniqueId":"b"},
            {"action":"wake","atMin":1440,"tapTimestamp":12,"uniqueId":"b"},
            {"action":"wake","atMin":10.4,"tapTimestamp":12,"uniqueId":"b"},
            {"action":"wake","atMin":1140,"tapTimestamp":1700028800000,"uniqueId":"c"}]"""
        val actions = WidgetActions.decode(json)
        assertEquals(listOf("a", "c"), actions.map { it.uniqueId })
        assertEquals(listOf("sleep", "wake"), actions.map { it.action })
        assertEquals(listOf(690, 1140), actions.map { it.atMin })
        assertEquals(listOf(1700000000000L, 1700028800000L), actions.map { it.tapTimestamp })
    }

    @Test fun malformedQueueCannotBreakTheCaller() {
        for (raw in listOf("", "{", "{}", "[{},false]")) assertTrue(WidgetActions.decode(raw).isEmpty())
    }

    @Test fun gcmUsesFreshIvsAndAuthenticatesTheStorageSlot() {
        val key = KeyGenerator.getInstance("AES").apply { init(256) }.generateKey()
        val first = SealedValue.encrypt(key, "a", "проверка")
        val second = SealedValue.encrypt(key, "a", "проверка")
        assertFalse(first.contentEquals(second))
        assertEquals("проверка", SealedValue.decrypt(key, "a", first))
        assertThrows(AEADBadTagException::class.java) { SealedValue.decrypt(key, "b", first) }
        first[first.lastIndex] = (first.last().toInt() xor 1).toByte()
        assertThrows(AEADBadTagException::class.java) { SealedValue.decrypt(key, "a", first) }
    }

    @Test fun forbiddenSlotsAndNonSessionFieldsAreNotStored() {
        for (slot in listOf("password", "mifit.email_code", "mifit.unknown", "", "verification_code")) {
            assertFalse(SecureSlots.accepts(slot, "probe"))
        }
        assertFalse(SecureSlots.accepts(SecureSlots.MIFIT, "not a session"))
        assertFalse(SecureSlots.accepts(SecureSlots.MIFIT, """{"password":"","code":""}"""))
        assertFalse(SecureSlots.accepts("unrelated", """{"data":[{"emailCode":""}]}"""))
        assertFalse(SecureSlots.accepts("unrelated", """{} trailing data"""))
        assertTrue(SecureSlots.accepts("independent-slot", "probe"))
        assertTrue(SecureSlots.accepts("independent-slot", """{"items":["a",3]}"""))
    }

    @Test fun shareAcceptsOnlyImagesInsideTheDedicatedDirectory() {
        val dir = Files.createTempDirectory("share-images").toFile()
        try {
            val root = File(dir, "share").apply { mkdir() }
            val image = File(root, "night.png").apply { createNewFile() }
            val outside = File(dir, "night.png").apply { createNewFile() }
            val link = File(root, "outside.png")
            Files.createSymbolicLink(link.toPath(), outside.toPath())
            assertEquals("image/png", ShareImages.resolve(root, image.path)?.mime)
            for (path in listOf(outside.path, link.path, "", File(root, "absent.png").path,
                    File(root, "state.json").apply { createNewFile() }.path)) {
                assertNull(ShareImages.resolve(root, path))
            }
        } finally { dir.deleteRecursively() }
    }
}
