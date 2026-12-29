package dev.kikyo.callclean

import android.app.job.JobInfo
import android.app.job.JobScheduler
import android.content.ComponentName
import android.content.Context
import org.json.JSONArray
import org.json.JSONObject
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicLong

object Tasks {
    val queue = Executors.newSingleThreadExecutor()
    val revision = AtomicLong()
}

class Library(private val context: Context) {
    private val prefs = context.getSharedPreferences("library", Context.MODE_PRIVATE)
    private val scheduler = checkNotNull(context.getSystemService(JobScheduler::class.java))
    private val enabled get() = prefs.getBoolean("enabled", false)

    private val minute get() = prefs.getInt("minute", -1)
    private val backup = Backup(context.noBackupFilesDir)

    fun restore(): Pair<Int, Int> {
        setEnabled(false)
        val stores = mutableMapOf<String, PhoneStorage>()
        return backup.restore { directory, name, size, input ->
            stores.getOrPut(directory) { PhoneStorage(context, directory) }.restore(name, size, input)
        }
    }

    fun changeTime(value: Int) {
        require(value in -1..1439)
        val running = enabled
        setEnabled(false)
        check(prefs.edit().putInt("minute", value).commit())
        if (running) setEnabled(true)
    }

    private val groups by lazy {
        val json = JSONObject(prefs.getString("groups", "{}")!!)
        fun values(array: JSONArray) = List(array.length()) { array.getString(it) }.toSet()
        json.keys().asSequence().associateWith { key ->
            val item = json.get(key)
            if (item is JSONArray) ContactGroup(values(item)) else {
                val group = json.getJSONObject(key)
                ContactGroup(values(group.getJSONArray("ids")), group.getString("mode"),
                    values(group.getJSONArray("keys")))
            }
        }.toMutableMap()
    }

    fun editGroup(previous: String?, name: String?, mode: String, members: Map<String, String>) {
        require(previous == null || previous in groups)
        val old = groups[previous]
        val replacement = if (name == null) {
            require(old != null)
            null
        } else {
            require(name.isNotBlank() && (name == previous || name !in groups))
            val people = context.readPeople().associate { it.id to it.selectionKey }
            require(members.all { (id, key) -> people[id] == key })
            ContactGroup(members.keys, mode, if (mode == "none") emptySet() else members.values.toSet())
        }
        if (old != replacement && (old?.mode == "retain" || old?.mode == "remove" || mode != "none")) {
            setEnabled(false)
        }
        if (previous != null) groups.remove(previous)
        if (replacement != null) groups[checkNotNull(name)] = replacement
        val json = JSONObject()
        groups.forEach { (label, group) ->
            json.put(label, JSONObject().put("ids", JSONArray(group.ids))
                .put("mode", group.mode).put("keys", JSONArray(group.keys)))
        }
        check(prefs.edit().putString("groups", json.toString()).commit())
    }

    private val profiles = JSONObject(prefs.getString("profiles", "{}")!!).apply {
        put(DEFAULT, JSONObject().put("path", DIRECTORY).put("pattern", MIUI_PATTERN))
    }
    private val active get() = prefs.getString("active", DEFAULT)!!
    private val profile get() = profiles.getJSONObject(active)
    val path get() = profile.getString("path")
    private val pattern get() = profile.getString("pattern")
    private val policy get() = personal.including(groups.values)
    private val personal get() = Policy(
        prefs.getStringSet("remove", null).orEmpty(),
        prefs.getStringSet("retain", null).orEmpty(),
        prefs.getInt("days", 0),
    )

    fun saveProfile(name: String, directory: String, regex: String) {
        require(name.isNotBlank() && name != DEFAULT && validDirectory(directory))
        RecordingRules.compile(regex)
        profiles.put(name, JSONObject().put("path", directory).put("pattern", regex))
        switchProfile(name)
    }

    fun switchProfile(name: String, delete: Boolean = false) {
        require(profiles.has(name))
        if (delete) {
            require(name != DEFAULT)
            profiles.remove(name)
        }
        setEnabled(false)
        val next = if (!delete) name else if (active == name) DEFAULT else active
        check(prefs.edit().putString("profiles", profiles.toString()).putString("active", next).commit())
    }

    fun savePolicy(value: Policy) {
        require(value.days in 0..36500 && value.valid(context.readPeople()))
        setEnabled(false)
        check(prefs.edit().putStringSet("remove", value.remove - value.retain)
            .putStringSet("retain", value.retain).putInt("days", value.days).commit())
    }

    fun setEnabled(value: Boolean) {
        if (!value) {
            scheduler.cancel(JOB_ID)
            scheduler.cancel(JOB_ID + 1)
            check(prefs.edit().putBoolean("enabled", false).commit())
            return
        }
        val storage = PhoneStorage(context, path)
        check(storage.authorized && context.canReadContacts() && policy.configured)
        check(policy.valid(context.readPeople()))
        storage.files()
        check(!backup.interrupted)
        schedule(JOB_ID)
        check(prefs.edit().putBoolean("enabled", true).commit())
    }

    private fun schedule(id: Int) {
        val builder = JobInfo.Builder(id, ComponentName(context, CleanupJob::class.java)).setPersisted(true)
        if (minute < 0) {
            builder.setPeriodic(15 * 60 * 1000L)
        } else {
            val now = java.time.ZonedDateTime.now()
            val due = nextRun(now, minute)
            val delay = java.time.Duration.between(now, due).toMillis().coerceAtLeast(1)
            builder.setMinimumLatency(delay).setOverrideDeadline(delay + 60_000L)
        }
        check(scheduler.schedule(builder.build()) == JobScheduler.RESULT_SUCCESS)
    }

    fun scheduleTomorrow(id: Int) {
        if (enabled && minute >= 0) schedule(if (id == JOB_ID) JOB_ID + 1 else JOB_ID)
    }

    fun resetClock() {
        if (enabled && minute >= 0) changeTime(minute)
    }

    fun snapshot(): Map<String, Any?> {
        val storage = PhoneStorage(context, path)
        val people = runCatching { context.readPeople() }
        val access = context.canReadContacts() && people.isSuccess
        val contacts = people.getOrDefault(emptyList())
        val files = runCatching { if (storage.authorized) storage.files() else emptyList() }
        val folder = files.isSuccess && storage.authorized
        val archived = runCatching { if (folder) storage.archived() else emptyList() }
        val direct = personal
        val state = direct.including(groups.values)
        val validKeys = contacts.map { it.selectionKey }.toSet()
        val changed = !state.valid(contacts)
        if (enabled && (!access || !folder || changed || backup.interrupted ||
                (scheduler.getPendingJob(JOB_ID) == null && scheduler.getPendingJob(JOB_ID + 1) == null))) {
            setEnabled(false)
        }
        val rules = RecordingRules(contacts, state, pattern)
        val now = System.currentTimeMillis()
        val rows = files.getOrDefault(emptyList()).map { rules.match(it, now) } +
            archived.getOrDefault(emptyList()).map { rules.match(it, now, true) }
        return mapOf(
            "minute" to minute, "backup" to backup.time, "backupSize" to backup.size,
            "interrupted" to backup.interrupted, "contacts" to access, "folder" to folder,
            "problem" to (people.isFailure || files.isFailure || archived.isFailure),
            "enabled" to enabled, "changed" to (access && changed),
            "active" to active, "default" to DEFAULT, "path" to path, "pattern" to pattern,
            "profiles" to profiles.keys().asSequence().toList(),
            "remove" to direct.remove.toList(), "retain" to direct.retain.toList(), "days" to state.days,
            "effectiveRemove" to state.remove.toList(), "effectiveRetain" to state.retain.toList(),
            "groups" to groups.mapValues { it.value.ids.toList() },
            "groupModes" to groups.mapValues { it.value.mode },
            "staleGroups" to groups.filterValues { !validKeys.containsAll(it.keys) }.keys.toList(),
            "people" to contacts.map {
                mapOf("id" to it.id, "name" to it.name, "numbers" to it.numbers.toList(), "key" to it.selectionKey)
            },
            "files" to rows.map {
                mapOf(
                    "version" to it.file.version, "name" to it.file.name, "modified" to it.file.modified,
                    "bytes" to it.file.size, "person" to it.person?.id, "status" to it.status,
                    "ticket" to if (it.actionable) it.ticket else null,
                )
            },
            "last" to prefs.getLong("last", 0), "moved" to prefs.getInt("moved", 0),
            "deleted" to prefs.getInt("deleted", 0), "failed" to prefs.getInt("failed", 0),
        )
    }

    fun clean(preview: Set<String>?, cancelled: () -> Boolean) {
        if (cancelled() || (preview == null && !enabled)) return
        val storage = PhoneStorage(context, path)
        val people = context.readPeople()
        val state = policy
        if (!context.canReadContacts() || !storage.authorized || !state.configured || !state.valid(people)) {
            setEnabled(false)
            error("inactive")
        }
        val rules = RecordingRules(people, state, pattern)
        val now = System.currentTimeMillis()
        val targets = storage.files().map { rules.match(it, now) }
            .filter { it.actionable && (preview == null || it.ticket in preview) }
            .sortedBy { it.status != "archive" }
        var deleted = 0
        var moved = 0
        var failed = (preview?.size ?: targets.size) - targets.size
        val removals = targets.filter { it.status != "archive" }.map { it.file }
        if (removals.isNotEmpty()) {
            backup.stage(path, removals) {
                check(!cancelled())
                storage.read(it)
            }
        }
        for (record in targets) {
            if (cancelled()) break
            if (!runCatching { storage.apply(record, cancelled) }.getOrDefault(false)) failed++
            else if (record.status == "archive") moved++ else deleted++
        }
        if (removals.isNotEmpty()) backup.finish(deleted)
        check(prefs.edit().putLong("last", now).putInt("deleted", deleted)
            .putInt("moved", moved).putInt("failed", failed).commit())
    }

    companion object {
        private const val JOB_ID = 2912
        private const val DEFAULT = "小米"
    }
}
