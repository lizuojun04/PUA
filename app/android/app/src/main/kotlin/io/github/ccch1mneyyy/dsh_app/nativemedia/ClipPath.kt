package io.github.ccch1mneyyy.dsh_app.nativemedia

import java.io.File

object ClipPath {
    const val DIR = "native-media"
    const val MAX_BYTES = 16L * 1024 * 1024
    val TYPES = setOf("audio/mpeg", "audio/wav", "audio/ogg", "audio/mp4", "audio/aac")

    fun allowed(cacheDir: File, owner: String, path: String, contentType: String): File? {
        if (contentType !in TYPES || !OWNER.matches(owner)) return null
        val raw = File(path)
        if (!raw.isAbsolute || raw.name != "clip") return null
        val file = runCatching { raw.canonicalFile }.getOrNull() ?: return null
        val expected = runCatching { File(File(cacheDir, DIR), owner).canonicalFile }.getOrNull() ?: return null
        if (file.parentFile != expected || file.path != File(expected, "clip").path) return null
        if (!file.isFile || file.length() !in 1L..MAX_BYTES) return null
        return file
    }

    private val OWNER = Regex("^[0-9a-f]{16,64}$")
}
