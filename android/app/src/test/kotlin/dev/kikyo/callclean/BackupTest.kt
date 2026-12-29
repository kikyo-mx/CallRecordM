package dev.kikyo.callclean

import java.nio.file.Files
import java.time.ZonedDateTime
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class BackupTest {
    @get:Rule val tmp = TemporaryFolder()
    private val sample = AudioFile("id", "test.mp3", 1700000000000, 3, true)

    private fun stage(store: Backup, text: String) {
        store.stage(DIRECTORY, listOf(sample)) { text.byteInputStream() }
    }

    private fun read(store: Backup): String {
        var payload = ""
        val result = store.restore { path, name, size, input ->
            assertEquals(DIRECTORY, path)
            assertEquals(sample.name, name)
            assertEquals(sample.size, size)
            payload = input.bufferedReader().readText()
            true
        }
        assertEquals(1 to 0, result)
        return payload
    }

    @Test fun replacesOnlyAfterSuccessfulDeletion() {
        val store = Backup(tmp.root)
        stage(store, "one")
        store.finish(1)
        stage(store, "two")
        store.finish(0)
        assertEquals("one", read(store))
        stage(store, "new")
        store.finish(1)
        assertEquals("new", read(store))
        assertEquals(1, tmp.root.listFiles()!!.size)
    }

    @Test fun shortReadDoesNotReplaceGoodBackup() {
        val store = Backup(tmp.root)
        stage(store, "one")
        store.finish(1)
        assertTrue(runCatching { stage(store, "x") }.isFailure)
        assertEquals("one", read(store))
        assertEquals(1, tmp.root.listFiles()!!.size)
    }

    @Test fun interruptionPreservesRecoverableBatch() {
        val store = Backup(tmp.root)
        stage(store, "one")
        val restarted = Backup(tmp.root)
        assertTrue(restarted.interrupted)
        assertTrue(runCatching { stage(restarted, "two") }.isFailure)
        assertEquals(0 to 1, restarted.restore { _, _, _, _ -> false })
        assertEquals("one", read(restarted))
        assertTrue(Files.exists(tmp.root.toPath().resolve("latest.zip")))
    }

    @Test fun tomorrowUsesLocalCalendar() {
        val now = ZonedDateTime.parse("2026-12-31T23:59:01+08:00[Asia/Shanghai]")
        assertEquals(1, nextRun(now, 0).dayOfYear)
        assertEquals(1, nextRun(now, 1439).dayOfYear)
        assertEquals(now.toLocalDate(), nextRun(now.minusHours(1), 1439).toLocalDate())
        assertEquals(15, nextRun(now, 15).minute)
    }
}
