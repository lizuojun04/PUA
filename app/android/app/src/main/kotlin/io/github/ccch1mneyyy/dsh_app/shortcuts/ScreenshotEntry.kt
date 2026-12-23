package io.github.ccch1mneyyy.dsh_app.shortcuts

import java.io.File

internal object ScreenshotEntry {
    fun event(cacheDir: File, token: String, receivedToken: String?, path: String?): Map<String, String>? {
        if (receivedToken != token) return null
        val file = ScreenshotFiles.validate(cacheDir, path) ?: return null
        return mapOf("kind" to "screenshot", "path" to file.path)
    }
}
