package dev.kikyo.callclean

import java.time.LocalDateTime
import java.time.format.DateTimeFormatter
import java.time.format.ResolverStyle

data class Person(val id: String, val name: String, val numbers: Set<String>) {
    val selectionKey = "$id|$numbers"
}

private val separators = Regex("[ ()（）-]")
private val mainland = Regex("(?:\\+86|0086|86)(1[3-9][0-9]{9})")
private val number = Regex("\\+?[0-9]{5,15}")

fun phone(value: String): String? {
    val compact = value.replace(separators, "")
    return mainland.matchEntire(compact)?.groupValues?.get(1)
        ?: compact.takeIf { number.matches(it) }
}

data class AudioFile(
    val id: String,
    val name: String,
    val modified: Long,
    val size: Long,
    val writable: Boolean,
) {
    val supported get() = name.substringAfterLast('.', "").lowercase() in extensions
    val version get() = "$modified:$size:$id"

    companion object {
        private val extensions = setOf("mp3", "m4a", "aac", "amr", "wav", "3gp", "ogg", "opus", "flac")
    }
}


const val MIUI_PATTERN = """^(?:(.*?)[(（])?(\+?[0-9 -]+)[)）]?_(\d{14})$"""
const val DAY = 86_400_000L

data class ContactGroup(
    val ids: Set<String>,
    val mode: String = "none",
    val keys: Set<String> = emptySet(),
) {
    init {
        require(mode in setOf("none", "retain", "remove"))
        require(if (mode == "none") keys.isEmpty() else keys.size == ids.size)
    }
}

data class Policy(
    val remove: Set<String> = emptySet(),
    val retain: Set<String> = emptySet(),
    val days: Int = 0,
) {
    fun including(groups: Collection<ContactGroup>): Policy {
        val protected = retain.toMutableSet()
        val discarded = remove.toMutableSet()
        for (group in groups) {
            when (group.mode) {
                "retain" -> protected.addAll(group.keys)
                "remove" -> discarded.addAll(group.keys)
            }
        }
        return copy(remove = discarded - protected, retain = protected)
    }

    val configured get() = days > 0 || remove.isNotEmpty() || retain.isNotEmpty()
    fun valid(people: List<Person>): Boolean =
        people.map { it.selectionKey }.toSet().containsAll(remove + retain)
}

data class Recording(val file: AudioFile, val person: Person?, val status: String) {
    val actionable get() = status in setOf("delete", "expired", "archive")
    val ticket get() = "$status:"+file.version
}

class RecordingRules(
    people: List<Person>,
    private val policy: Policy,
    private val pattern: String = MIUI_PATTERN,
) {
    private val regex = compile(pattern)
    private val byNumber = people.flatMap { p -> p.numbers.map { it to p } }
        .groupBy({ it.first }, { it.second })
    private val byName = people.groupBy { it.name }
    private val valid = policy.valid(people)

    fun match(file: AudioFile, now: Long, archived: Boolean = false): Recording {
        val stem = file.name.substringBeforeLast('.')
        val match = regex.matchEntire(stem)
        val name = match?.groupValues?.get(1)?.trim().orEmpty()
        val digits = match?.groupValues?.get(2)?.let(::phone)
        val owners = byNumber[digits].orEmpty()
        val named = byName[name].orEmpty()
        val person = owners.singleOrNull()?.takeIf {
            if (name.isEmpty()) digits!!.length >= 7 else name == it.name
        }
        val display = person ?: if (digits == null) named.singleOrNull() else null
        val recognized = match != null && (pattern != MIUI_PATTERN ||
            runCatching { LocalDateTime.parse(match.groupValues[3], format) }.isSuccess)
        val protected = (owners + named).any { it.selectionKey in policy.retain }
        val age = now - file.modified
        val status = when {
            archived -> "archived"
            !valid || !file.supported || file.modified <= 0 || file.size <= 0 -> "protected"
            age < 120_000 -> "recent"
            recognized && person?.selectionKey in policy.retain -> "archive"
            protected || !file.writable -> "protected"
            recognized && person?.selectionKey in policy.remove -> "delete"
            policy.retain.isNotEmpty() && (!recognized || digits == null ||
                (person == null && (owners.isNotEmpty() || named.isNotEmpty()))) -> "protected"
            policy.days > 0 && age > policy.days * DAY -> "expired"
            !recognized || person == null -> "unknown"
            else -> "keep"
        }
        return Recording(file, display, status)
    }

    companion object {
        private val format = DateTimeFormatter.ofPattern("uuuuMMddHHmmss", java.util.Locale.ROOT)
            .withResolverStyle(ResolverStyle.STRICT)

        fun compile(pattern: String): Regex {
            require(pattern.length in 1..512)
            return Regex(pattern).also { require(it.toPattern().matcher("").groupCount() >= 2) }
        }
    }
}
