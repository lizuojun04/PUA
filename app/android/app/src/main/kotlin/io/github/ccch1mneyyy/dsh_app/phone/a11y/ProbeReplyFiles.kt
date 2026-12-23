package io.github.ccch1mneyyy.dsh_app.phone.a11y

import java.io.File

internal class ProbeReplyFiles(private val dir: File, private val current: () -> Boolean = { true }) {
    companion object {
        private val files = Any()
    }

    fun publishText(bytes: ByteArray): Boolean = synchronized(files) {
        if (!current()) return false
        val tmp = File(dir, "last.tmp")
        try {
            tmp.writeBytes(bytes)
            check(tmp.renameTo(File(dir, "last.txt")))
            true
        } finally { tmp.delete() }
    }

    fun publish(seq: Int, cmd: String, elapsed: () -> Long, failed: () -> Unit, read: () -> Pair<String, ByteArray?>) {
        val textFile = File(dir, "last.txt")
        val imageFile = File(dir, "last.jpg")
        val textTemp = File(dir, "last.tmp")
        val imageTemp = File(dir, "last-image.tmp")
        try {
            synchronized(files) {
                if (!current()) return
                check(!textFile.exists() || textFile.delete())
                check(!imageFile.exists() || imageFile.delete())
            }
            val (body, image) = read()
            synchronized(files) {
                if (!current()) return
                try {
                    if (image != null) imageTemp.writeBytes(image)
                    textTemp.writeText("seq=$seq cmd=$cmd ms=${elapsed()}\n$body\n")
                    if (image != null) check(imageTemp.renameTo(imageFile))
                    check(textTemp.renameTo(textFile))
                } finally {
                    imageTemp.delete()
                    textTemp.delete()
                }
            }
        } catch (_: Exception) {
            runCatching(failed)
            synchronized(files) {
                if (!current()) return
                imageFile.delete()
                textFile.delete()
                try {
                    textTemp.writeText("seq=$seq cmd=$cmd ms=${elapsed()}\nok=false\n")
                    check(textTemp.renameTo(textFile))
                } catch (_: Exception) {
                } finally {
                    textTemp.delete()
                }
            }
        }
    }
}
