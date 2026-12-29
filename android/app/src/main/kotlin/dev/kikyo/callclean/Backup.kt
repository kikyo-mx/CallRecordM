package dev.kikyo.callclean

import java.io.File
import java.io.InputStream
import java.nio.file.Files
import java.nio.file.StandardCopyOption
import java.util.zip.CRC32
import java.util.zip.ZipEntry
import java.util.zip.ZipFile
import java.util.zip.ZipOutputStream

class Backup(private val root: File) {
    private val writing = File(root, "writing.zip")
    private val pending = File(root, "pending.zip")
    private val current = File(root, "latest.zip")
    private val available get() = if (pending.exists()) pending else current

    val interrupted get() = pending.exists()
    val time get() = available.lastModified()
    val size get() = available.length()

    fun stage(path: String, files: List<AudioFile>, open: (AudioFile) -> InputStream) {
        require(files.isNotEmpty() && !interrupted)
        try {
            writing.outputStream().use { output ->
                val zip = ZipOutputStream(output.buffered())
                zip.use {
                    zip.setLevel(0)
                    zip.setComment(path)
                    for (file in files) {
                        require(file.supported && '/' !in file.name)
                        zip.putNextEntry(ZipEntry(file.name).apply { time = file.modified })
                        check(open(file).use { input -> input.copyTo(zip) } == file.size)
                        zip.closeEntry()
                    }
                    zip.finish()
                    zip.flush()
                    output.fd.sync()
                }
            }
            ZipFile(writing).use { zip ->
                check(zip.size() == files.size && zip.comment == path)
                for (entry in zip.entries()) {
                    val crc = CRC32()
                    zip.getInputStream(entry).use { input ->
                        val buffer = ByteArray(65536)
                        while (true) {
                            val read = input.read(buffer)
                            if (read < 0) break
                            crc.update(buffer, 0, read)
                        }
                    }
                    check(crc.value == entry.crc)
                }
            }
            Files.move(writing.toPath(), pending.toPath(), StandardCopyOption.ATOMIC_MOVE)
        } finally {
            writing.delete()
        }
    }

    fun finish(deleted: Int) {
        if (deleted == 0) {
            Files.deleteIfExists(pending.toPath())
        } else {
            Files.move(pending.toPath(), current.toPath(), StandardCopyOption.ATOMIC_MOVE,
                StandardCopyOption.REPLACE_EXISTING)
        }
    }

    fun restore(write: (String, String, Long, InputStream) -> Boolean): Pair<Int, Int> {
        var success = 0
        var failed = 0
        ZipFile(available).use { zip ->
            for (entry in zip.entries()) {
                val restored = runCatching {
                    zip.getInputStream(entry).use { write(zip.comment, entry.name, entry.size, it) }
                }.getOrDefault(false)
                if (restored) success++ else failed++
            }
        }
        if (interrupted && failed == 0) finish(1)
        return success to failed
    }
}
