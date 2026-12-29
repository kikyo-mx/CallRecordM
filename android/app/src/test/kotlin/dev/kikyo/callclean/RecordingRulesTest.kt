package dev.kikyo.callclean

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class RecordingRulesTest {
    private val now = 1000 * DAY
    private val anna = Person("a", "示例甲", sortedSetOf("60001", "13900000000"))
    private val bob = Person("b", "示例乙", setOf("13900000001"))
    private val people = listOf(anna, bob)
    private val selected = setOf(anna.selectionKey)
    private val old = AudioFile("id", "示例甲(60001)_20261228100501.mp3", now - DAY * 5, 100, true)
    private val rules = RecordingRules(people, Policy(selected))

    @Test fun shortNumbersRequireNameAndExactNumber() {
        assertEquals("delete", rules.match(old, now).status)
        for (prefix in listOf("60001", "示例甲(00000)", "示例乙(60001)", "示例甲(160001)")) {
            assertFalse(rules.match(old.copy(name = prefix + "_20261228100501.mp3"), now).actionable)
        }
    }

    @Test fun normalizesChinaMobileNumbers() {
        assertEquals("13900000000", phone("+86 139-0000-0000"))
        assertEquals("delete", rules.match(old.copy(name = "13900000000_20261228100501.m4a"), now).status)
        assertEquals("delete", rules.match(old.copy(name = "示例甲（+8613900000000）_20261228100501.MP3"), now).status)
    }

    @Test fun sharedNumberIsNotAContactMatch() {
        val duplicate = bob.copy(numbers = setOf("60001"))
        val ambiguous = RecordingRules(listOf(anna, duplicate), Policy(selected))
        assertFalse(ambiguous.match(old, now).actionable)
    }

    @Test fun invalidDateAndExtensionAreNotSelected() {
        assertFalse(rules.match(old.copy(name = "示例甲(60001)_20260230101010.mp3"), now).actionable)
        assertFalse(rules.match(old.copy(name = old.name + ".txt"), now).actionable)
    }

    @Test fun archiveOverridesBothDeletionRules() {
        val policy = RecordingRules(people, Policy(selected, selected, 2))
        assertEquals("archive", policy.match(old, now).status)
        assertFalse(policy.match(old, now, archived = true).actionable)
        assertFalse(policy.match(old.copy(name = "unknown.mp3"), now).actionable)
        assertFalse(policy.match(old.copy(name = "旧姓名(60001)_20261228100501.mp3"), now).actionable)
        assertEquals("expired", policy.match(old.copy(name = "示例乙(13900000001)_20261228100501.mp3"), now).status)
    }

    @Test fun noActionIfSelectionHasChanged() {
        assertFalse(RecordingRules(listOf(bob), Policy(retain = selected, days = 1)).match(old, now).actionable)
        assertFalse(Policy(selected).valid(listOf(anna.copy(numbers = setOf("60002")))))
    }

    @Test fun exactExpiryBoundary() {
        val expiry = RecordingRules(emptyList(), Policy(days = 5))
        assertFalse(expiry.match(old, now).actionable)
        assertEquals("expired", expiry.match(old, now + 1).status)
        assertFalse(RecordingRules(people, Policy()).match(old, now).actionable)
    }

    @Test fun incompleteAndReadOnlyFilesStayPut() {
        assertFalse(rules.match(old.copy(size = 0), now).actionable)
        assertFalse(rules.match(old.copy(modified = 0), now).actionable)
        assertFalse(rules.match(old.copy(modified = now - 119999), now).actionable)
        assertFalse(rules.match(old.copy(writable = false), now).actionable)
        assertTrue(rules.match(old.copy(modified = now - 120000), now).actionable)
    }

    @Test fun customPatternsUseTwoGroups() {
        val custom = RecordingRules(people, Policy(selected), """call-(.+)-(\d+)""")
        assertTrue(custom.match(old.copy(name = "call-示例甲-60001.wav"), now).actionable)
        assertFalse(custom.match(old, now).actionable)
        assertTrue(runCatching { RecordingRules.compile("(.*)") }.isFailure)
        assertTrue(runCatching { RecordingRules.compile("[") }.isFailure)
    }

    private fun group(mode: String, vararg members: Person) = ContactGroup(
        members.map { it.id }.toSet(), mode, members.map { it.selectionKey }.toSet(),
    )

    @Test fun groupOnlyPolicyEnablesCleanAndPreservesPersonalSettings() {
        val personal = Policy()
        val merged = personal.including(listOf(group("remove", anna), group("remove", anna, bob)))
        assertTrue(merged.configured)
        assertEquals(2, merged.remove.size)
        assertEquals("delete", RecordingRules(people, merged).match(old, now).status)
        assertFalse(personal.configured)
        assertFalse(personal.including(listOf(ContactGroup(setOf("a")))).configured)
    }

    @Test fun retentionWinsAcrossGroupsAndIndividualRulesInEitherOrder() {
        val keep = group("retain", anna)
        val remove = group("remove", anna, bob)
        val personal = Policy(selected, setOf(bob.selectionKey), 1)
        val combined = personal.including(listOf(keep, remove))
        assertEquals(combined, personal.including(listOf(remove, keep)))
        assertTrue(combined.remove.isEmpty())
        assertEquals(2, combined.retain.size)
        assertEquals("archive", RecordingRules(people, combined).match(old, now).status)
        assertEquals("delete", RecordingRules(people, personal.including(listOf(remove))).match(old, now).status)
    }

    @Test fun removingMemberDropsOnlyTheirGroupRule() {
        val direct = Policy(retain = selected)
        val revised = direct.including(listOf(group("remove", bob)))
        assertEquals(selected, revised.retain)
        assertEquals(setOf(bob.selectionKey), revised.remove)
        assertEquals(direct, direct.including(emptyList()))
    }

    @Test fun staleGroupProtectionBlocksExpiryAndDeletion() {
        val policy = Policy(days = 1).including(listOf(group("retain", bob), group("remove", anna)))
        val changed = listOf(anna, bob.copy(numbers = setOf("61001")))
        assertFalse(policy.valid(changed))
        assertFalse(RecordingRules(changed, policy).match(old, now).actionable)
        assertFalse(policy.valid(listOf(anna)))
    }

    @Test fun archiveCanNeverBeARoot() {
        assertFalse(validDirectory("primary:"))
        assertFalse(validDirectory("primary:audio/永久保留"))
        assertFalse(validDirectory("primary:audio/永久保留/sub"))
        assertFalse(validDirectory("primary:audio/../other"))
        assertTrue(validDirectory(DIRECTORY))
    }
}
