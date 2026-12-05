package com.eightbitsleep.plugin

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.Calendar
import java.util.TimeZone

class StageBTest {
    private val utc = TimeZone.getTimeZone("UTC")

    private fun at(zone: TimeZone, year: Int, month: Int, day: Int, hour: Int, minute: Int): Long =
        Calendar.getInstance(zone).apply {
            clear()
            set(year, month - 1, day, hour, minute, 0)
        }.timeInMillis

    private fun wall(ms: Long, zone: TimeZone): String =
        NoonTime.wallClock(ms, zone).let { "%02d:%02d".format(it.first, it.second) }

    @Test fun noonMinutesMatchGodotCore() {
        assertEquals(720, NoonTime.dateToNoonMinute(0, 0))
        assertEquals(0, NoonTime.dateToNoonMinute(12, 0))
        assertEquals(690, NoonTime.dateToNoonMinute(23, 30))
        assertEquals(1140, NoonTime.dateToNoonMinute(7, 0))
        assertEquals(540, NoonTime.dateToNoonMinute(21, 0))
        assertEquals(750, NoonTime.dateToNoonMinute(0, 30))
        assertEquals(720, NoonTime.clockMinute(0))
        assertEquals(420, NoonTime.clockMinute(1140))
        assertEquals(1350, NoonTime.clockMinute(630))
        assertEquals(0, NoonTime.clockMinute(720))
        assertEquals(1140, NoonTime.localNoonMinute(at(utc, 2026, 7, 15, 7, 0), utc))
        assertEquals(720, NoonTime.localNoonMinute(at(utc, 2026, 7, 15, 0, 0), utc))
    }

    @Test fun nextAlarmCrossesMidnightAndDayRollover() {
        val now = at(utc, 2026, 7, 15, 23, 0)
        val wake = NoonTime.nextTrigger(now, NoonTime.dateToNoonMinute(7, 0), utc)
        assertEquals("07:00", wall(wake, utc))
        assertEquals("2026-07-16", NoonTime.utcDate(wake))
        assertEquals(8L * 60 * 60 * 1000, wake - now)

        val afterMidnight = NoonTime.nextTrigger(now, NoonTime.dateToNoonMinute(0, 30), utc)
        assertEquals("00:30", wall(afterMidnight, utc))
        assertEquals("2026-07-16", NoonTime.utcDate(afterMidnight))
        assertTrue(afterMidnight > now)
    }

    @Test fun aTriggerExactlyNowSchedulesTomorrow() {
        val now = at(utc, 2026, 7, 15, 7, 0)
        val next = NoonTime.nextTrigger(now, NoonTime.dateToNoonMinute(7, 0), utc)
        assertEquals("07:00", wall(next, utc))
        assertEquals("2026-07-16", NoonTime.utcDate(next))
        assertTrue(next > now)
    }

    @Test fun nextAlarmKeepsWallClockAcrossDstSpringForward() {
        val ny = TimeZone.getTimeZone("America/New_York")
        val before = at(ny, 2026, 3, 7, 12, 0)
        // 02:30 does not exist on 2026-03-08; the alarm must still land at 03:30.
        val next = NoonTime.nextTrigger(before, NoonTime.dateToNoonMinute(2, 30), ny)
        assertEquals("03:30", wall(next, ny))
        val day = Calendar.getInstance(ny).apply { timeInMillis = next }
        assertEquals(8, day.get(Calendar.DAY_OF_MONTH))
        assertTrue(next > before)
    }

    @Test fun nextAlarmKeepsWallClockAcrossDstFallBack() {
        val ny = TimeZone.getTimeZone("America/New_York")
        val before = at(ny, 2026, 10, 31, 12, 0)
        val next = NoonTime.nextTrigger(before, NoonTime.dateToNoonMinute(1, 30), ny)
        assertEquals("01:30", wall(next, ny))
        val day = Calendar.getInstance(ny).apply { timeInMillis = next }
        assertEquals(1, day.get(Calendar.DAY_OF_MONTH))
        assertEquals(11, day.get(Calendar.MONTH) + 1)
        assertTrue(next > before)
    }

    @Test fun remindersUseBedMinusHourAndWakePlusFifteen() {
        val now = at(utc, 2026, 7, 15, 6, 0)
        val config = ReminderConfig(bedMin = 690, wakeMin = 1140, lastWakeDateUtc = "")
        val targets = ReminderSchedule.next(now, config, utc, "2026-07-15")
        assertEquals("22:30", wall(targets.bedtimeAtMs, utc))
        assertEquals("07:15", wall(targets.morningAtMs, utc))
        assertEquals("2026-07-15", NoonTime.utcDate(targets.bedtimeAtMs))
        assertEquals("2026-07-15", NoonTime.utcDate(targets.morningAtMs))
    }

    @Test fun morningReminderSkipsADayWhenThePlayerAlreadyWokeToday() {
        val now = at(utc, 2026, 7, 15, 6, 0)
        val config = ReminderConfig(bedMin = 690, wakeMin = 1140, lastWakeDateUtc = "2026-07-15")
        val targets = ReminderSchedule.next(now, config, utc, "2026-07-15")
        assertEquals("07:15", wall(targets.morningAtMs, utc))
        assertEquals("2026-07-16", NoonTime.utcDate(targets.morningAtMs))
        // A stale last-wake date does not skip today.
        val stale = ReminderSchedule.next(
            now,
            config.copy(lastWakeDateUtc = "2026-07-14"),
            utc,
            "2026-07-15",
        )
        assertEquals("2026-07-15", NoonTime.utcDate(stale.morningAtMs))
    }

    @Test fun bedtimeReminderRollsOverAfterItsTimePassed() {
        val now = at(utc, 2026, 7, 15, 23, 0)
        val config = ReminderConfig(bedMin = 690, wakeMin = 1140, lastWakeDateUtc = "")
        val targets = ReminderSchedule.next(now, config, utc, "2026-07-15")
        assertEquals("22:30", wall(targets.bedtimeAtMs, utc))
        assertEquals("2026-07-16", NoonTime.utcDate(targets.bedtimeAtMs))
        // Noon-based bedtime 00:00 (-60) wraps to 23:00 the previous evening clock.
        val wrap = ReminderConfig(bedMin = 720, wakeMin = 1140, lastWakeDateUtc = "")
        assertEquals("23:00", wall(ReminderSchedule.next(now, wrap, utc, "2026-07-15").bedtimeAtMs, utc))
    }

    @Test fun durableQueueAppendPeekAckAndConsumedIdsAreIdempotent() {
        var queue: String? = null
        queue = WidgetActions.append(queue, WidgetAction("sleep", 690, 1_000L, "a"))
        queue = WidgetActions.append(queue, WidgetAction("wake", 1140, 2_000L, "b"))
        assertEquals(listOf("a", "b"), WidgetActions.peek(queue, null).map { it.uniqueId })

        val consumed = ConsumedIds.add(null, listOf("a"))
        assertEquals(listOf("b"), WidgetActions.peek(queue, consumed).map { it.uniqueId })

        queue = WidgetActions.ack(queue, listOf("a"))
        assertEquals(listOf("b"), WidgetActions.decode(queue).map { it.uniqueId })
        // Acknowledging the same ID again changes nothing; it is never replayed.
        assertEquals(queue, WidgetActions.ack(queue, listOf("a")))
        assertEquals(queue, WidgetActions.ack(queue, emptyList()))
        assertEquals(listOf("a"), ConsumedIds.decode(ConsumedIds.add(consumed, listOf("a"))))

        val fullyConsumed = ConsumedIds.add(consumed, listOf("b"))
        assertTrue(WidgetActions.peek(WidgetActions.ack(queue, listOf("b")), fullyConsumed).isEmpty())
    }

    @Test fun consumedIdRingKeepsOnlyTheLastSixtyFour() {
        var raw: String? = null
        for (i in 1..70) raw = ConsumedIds.add(raw, listOf("id$i"))
        val ids = ConsumedIds.decode(raw)
        assertEquals(64, ids.size)
        assertEquals("id7", ids.first())
        assertEquals("id70", ids.last())
        assertFalse(ConsumedIds.contains(raw, "id6"))
        assertTrue(ConsumedIds.contains(raw, "id70"))
    }

    @Test fun malformedQueueRowsAreSkippedAndIdsPayloadIsStrict() {
        val json = """[{"action":"sleep","atMin":690,"tapTimestamp":1,"uniqueId":"a"},
            {"action":"sleep","atMin":10.4,"tapTimestamp":1,"uniqueId":"b"},
            {"action":"wake","atMin":1440,"tapTimestamp":1,"uniqueId":"c"}]"""
        assertEquals(listOf("a"), WidgetActions.decode(json).map { it.uniqueId })
        assertEquals(listOf("a", "b"), WidgetActions.decodeIds("""["a","b"]"""))
        assertNull(WidgetActions.decodeIds("""["a",3]"""))
        assertNull(WidgetActions.decodeIds("not json"))
        assertEquals(emptyList<String>(), WidgetActions.decodeIds(""))
    }

    @Test fun widgetSnapshotTogglesOptimisticallyOnlyWithAHero() {
        val json = """{"heroType":"knight","heroName":"Knight","level":3,"hp":5,"maxHp":7,
            "streak":2,"isSleeping":false,"pendingBedTime":null,"hasHero":true}"""
        val snapshot = WidgetSnapshot.decode(json)!!
        assertTrue(snapshot.hasHero)
        assertFalse(snapshot.isSleeping)
        assertTrue(snapshot.toggled().isSleeping)
        assertFalse(snapshot.toggled().toggled().isSleeping)
        assertEquals(snapshot, WidgetSnapshot.decode(snapshot.toJson()))

        assertFalse(WidgetSnapshot.decodeLenient(null).hasHero)
        assertNull(WidgetSnapshot.decode("{broken"))
        assertNull(WidgetSnapshot.decode("""{"hasHero":true,"heroType":"dragon"}"""))
        val noHero = WidgetSnapshot.decodeLenient("{}")
        assertFalse(noHero.hasHero)
        assertFalse(noHero.toggled().isSleeping)
        assertEquals(7, noHero.maxHp)
    }

    @Test fun alarmConfigIsOffByDefaultAndHasNoSnooze() {
        assertFalse(AlarmConfig.decode(null).enabled)
        assertFalse(AlarmConfig.decode("").enabled)
        assertFalse(AlarmConfig.decode("{broken").enabled)
        assertEquals(AlarmConfig.DEFAULT_WAKE_MIN, AlarmConfig.decode("{broken").wakeMin)
        assertEquals(AlarmConfig(false, 1140), AlarmConfig.decode(null))

        val enabled = AlarmConfig(true, 1140)
        val json = enabled.toJson()
        assertFalse(json.contains("snooze", ignoreCase = true))
        assertEquals(enabled, AlarmConfig.decode(json))
        assertFalse(AlarmConfig.DEFAULT.toJson().contains("\"enabled\":true"))

        val invalid = AlarmConfig.decode("""{"enabled":true,"wakeMin":5000}""")
        assertTrue(invalid.enabled)
        assertEquals(AlarmConfig.DEFAULT_WAKE_MIN, invalid.wakeMin)

        // Dismissing the alarm writes nothing to the widget queue.
        assertEquals(emptyList<WidgetAction>(), WidgetActions.peek(null, null))
        assertEquals(emptyList<String>(), ConsumedIds.decode(null))
    }

    @Test fun reminderConfigDefaultsAndValidation() {
        assertEquals(ReminderConfig.DEFAULT, ReminderConfig.decode(null))
        assertEquals(ReminderConfig.DEFAULT, ReminderConfig.decode("{broken"))
        val config = ReminderConfig.decode("""{"bedMin":690,"wakeMin":1140,"lastWakeDateUtc":"2026-07-15"}""")
        assertEquals(config, ReminderConfig.decode(config.toJson()))
        val invalid = ReminderConfig.decode("""{"bedMin":-1,"wakeMin":1440}""")
        assertEquals(ReminderConfig.DEFAULT.bedMin, invalid.bedMin)
        assertEquals(ReminderConfig.DEFAULT.wakeMin, invalid.wakeMin)
    }

    @Test fun ndefUriAndTextRecordsAreDecoded() {
        assertEquals(
            "https://example.com/quote",
            NdefPayload.decodeUri(byteArrayOf(0x04) + "example.com/quote".toByteArray()),
        )
        assertEquals(
            "eightbitsleep://morning",
            NdefPayload.decodeUri(byteArrayOf(0x00) + "eightbitsleep://morning".toByteArray()),
        )
        assertEquals("tel:123", NdefPayload.decodeUri(byteArrayOf(0x05) + "123".toByteArray()))
        assertNull(NdefPayload.decodeUri(byteArrayOf()))
        assertNull(NdefPayload.decodeUri(byteArrayOf(0x7F, 0x41)))

        val text = byteArrayOf(0x02) + "en".toByteArray() + "Stay curious".toByteArray()
        assertEquals("Stay curious", NdefPayload.decodeText(text))
        val unicode = byteArrayOf(0x82.toByte()) + "en".toByteArray() + "晚安".toByteArray(Charsets.UTF_16)
        assertEquals("晚安", NdefPayload.decodeText(unicode))
        assertNull(NdefPayload.decodeText(byteArrayOf()))
        assertNull(NdefPayload.decodeText(byteArrayOf(0x05, 0x61)))
        assertEquals("", NdefPayload.decodeText(byteArrayOf(0x00)) ?: "")
    }
}
