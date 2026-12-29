package dev.kikyo.callclean

import android.Manifest
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.provider.ContactsContract.CommonDataKinds.Phone
import android.provider.DocumentsContract
import android.provider.DocumentsContract.Document
import java.text.Collator
import java.util.Locale

const val DIRECTORY = "primary:MIUI/sound_recorder/call_rec"
const val DOCUMENTS = "com.android.externalstorage.documents"
const val ACCESS = Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION

fun Context.canReadContacts(): Boolean =
    checkSelfPermission(Manifest.permission.READ_CONTACTS) == PackageManager.PERMISSION_GRANTED

fun Context.readPeople(): List<Person> {
    if (!canReadContacts()) return emptyList()
    val names = mutableMapOf<String, String>()
    val phones = mutableMapOf<String, MutableSet<String>>()
    val columns = arrayOf(Phone.LOOKUP_KEY, Phone.DISPLAY_NAME_PRIMARY, Phone.NUMBER)
    checkNotNull(contentResolver.query(Phone.CONTENT_URI, columns, null, null, null)).use { rows ->
        while (rows.moveToNext()) {
            val id = rows.getString(0)?.takeIf { it.isNotBlank() } ?: continue
            val digits = phone(rows.getString(2) ?: continue) ?: continue
            names[id] = rows.getString(1)?.trim() ?: digits
            phones.getOrPut(id) { sortedSetOf() }.add(digits)
        }
    }
    val collator = Collator.getInstance(Locale.CHINA)
    return phones.map { (id, numbers) -> Person(id, names.getValue(id), numbers) }
        .sortedWith(compareBy(collator) { it.name })
}

const val ARCHIVE = "永久保留"

fun validDirectory(path: String): Boolean {
    val relative = path.substringAfter(':', "")
    return path.substringBefore(':').isNotBlank() && relative.split('/').none {
        it.isBlank() || it == "." || it == ".." || it == ARCHIVE
    }
}

class PhoneStorage(private val context: Context, private val path: String) {
    init { require(validDirectory(path)) }
    private val resolver = context.contentResolver
    private val tree = DocumentsContract.buildTreeDocumentUri(DOCUMENTS, path)
    private val archive = "$path/$ARCHIVE"
    private val columns = arrayOf(
        Document.COLUMN_DOCUMENT_ID, Document.COLUMN_DISPLAY_NAME, Document.COLUMN_LAST_MODIFIED,
        Document.COLUMN_SIZE, Document.COLUMN_FLAGS, Document.COLUMN_MIME_TYPE,
    )

    val authorized get() = resolver.persistedUriPermissions.any {
        it.uri == tree && it.isReadPermission && it.isWritePermission
    }

    fun authorize(uri: Uri) {
        require(uri == tree)
        resolver.takePersistableUriPermission(uri, ACCESS)
        check(authorized)
    }

    private fun document(id: String): Uri = DocumentsContract.buildDocumentUriUsingTree(tree, id)
    private fun children(id: String): Uri = DocumentsContract.buildChildDocumentsUriUsingTree(tree, id)

    private fun query(uri: Uri, parent: String): List<AudioFile> {
        val files = mutableListOf<AudioFile>()
        checkNotNull(resolver.query(uri, columns, null, null, null)).use { rows ->
            while (rows.moveToNext()) {
                if (rows.getString(5) == Document.MIME_TYPE_DIR) continue
                val id = rows.getString(0) ?: continue
                val name = rows.getString(1) ?: continue
                if (id != "$parent/$name" || '/' in name || name.startsWith('.')) continue
                val file = AudioFile(id, name, rows.getLong(2), rows.getLong(3),
                    rows.getInt(4) and Document.FLAG_SUPPORTS_DELETE != 0)
                if (file.supported) files.add(file)
            }
        }
        return files
    }

    fun files(): List<AudioFile> = query(children(path), path).sortedByDescending { it.modified }

    fun archived(): List<AudioFile> {
        val found = checkNotNull(resolver.query(children(path), arrayOf(Document.COLUMN_DOCUMENT_ID),
            null, null, null)).use { rows ->
            var present = false
            while (rows.moveToNext()) if (rows.getString(0) == archive) {
                present = true
                break
            }
            present
        }
        return if (found) query(children(archive), archive).sortedByDescending { it.modified } else emptyList()
    }

    fun playback(version: String): Intent {
        val file = files().find { it.version == version } ?: archived().first { it.version == version }
        return Intent(Intent.ACTION_VIEW)
            .setDataAndType(document(file.id), "audio/*")
            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
    }

    private var destination: Uri? = null
    private val taken = mutableSetOf<String>()

    private fun archiveFolder(): Uri {
        destination?.let { return it }
        val ids = checkNotNull(resolver.query(children(path), arrayOf(Document.COLUMN_DOCUMENT_ID),
            null, null, null)).use { rows -> buildSet { while (rows.moveToNext()) add(rows.getString(0)) } }
        val folder = if (archive in ids) document(archive) else checkNotNull(
            DocumentsContract.createDocument(resolver, document(path), Document.MIME_TYPE_DIR, ARCHIVE)
        )
        check(DocumentsContract.getDocumentId(folder) == archive)
        taken.addAll(query(children(archive), archive).map { it.name.lowercase() })
        destination = folder
        return folder
    }

    fun read(file: AudioFile): java.io.InputStream {
        val uri = document(file.id)
        check(query(uri, path).singleOrNull() == file)
        return checkNotNull(resolver.openInputStream(uri))
    }

    private val originals by lazy { files().associateBy { it.name.lowercase() } }

    fun restore(name: String, size: Long, input: java.io.InputStream): Boolean {
        require(authorized && '/' !in name && !name.startsWith('.'))
        val existing = originals[name.lowercase()]
        if (existing != null) {
            if (existing.size != size) return false
            return read(existing).buffered().use { stream ->
                val buffer = ByteArray(65536)
                val other = java.io.DataInputStream(stream)
                while (true) {
                    val count = input.read(buffer)
                    if (count < 0) break
                    val bytes = ByteArray(count)
                    other.readFully(bytes)
                    if (!bytes.contentEquals(buffer.copyOf(count))) return@use false
                }
                other.read() == -1
            }
        }
        val type = android.webkit.MimeTypeMap.getSingleton()
            .getMimeTypeFromExtension(name.substringAfterLast('.').lowercase()) ?: "application/octet-stream"
        val created = checkNotNull(DocumentsContract.createDocument(resolver, document(path), type, name))
        try {
            check(DocumentsContract.getDocumentId(created) == "$path/$name")
            checkNotNull(resolver.openOutputStream(created)).use { check(input.copyTo(it) == size) }
            check(query(created, path).singleOrNull()?.size == size)
            return true
        } catch (e: Exception) {
            DocumentsContract.deleteDocument(resolver, created)
            throw e
        }
    }

    fun apply(record: Recording, cancelled: () -> Boolean): Boolean {
        val file = record.file
        require(record.actionable && file.id == "$path/" + file.name && '/' !in file.name)
        val target = if (record.status == "archive") archiveFolder() else null
        if (target != null && !taken.add(file.name.lowercase())) return false
        val uri = document(file.id)
        if (query(uri, path).singleOrNull() != file || !context.canReadContacts() || cancelled()) return false
        return if (target != null) {
            DocumentsContract.moveDocument(resolver, uri, document(path), target) != null
        } else {
            DocumentsContract.deleteDocument(resolver, uri)
        }
    }
}
