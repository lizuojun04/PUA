package io.github.ccch1mneyyy.dsh_app.runtime

import android.os.Process
import android.os.SystemClock

class StartupTimeline(private val processStart: Long?) {
    @Volatile private var requested = 0L
    @Volatile private var spawned = 0L

    fun requested(now: Long = SystemClock.elapsedRealtime()) {
        requested = now
        spawned = 0L
    }

    fun spawned(now: Long = SystemClock.elapsedRealtime()) {
        spawned = now
    }

    fun ready(now: Long = SystemClock.elapsedRealtime()): String? {
        if (requested == 0L || spawned == 0L || now < spawned) return null
        return line(processStart, requested, spawned, now)
    }

    companion object {
        fun forThisProcess() = StartupTimeline(runCatching { Process.getStartElapsedRealtime() }.getOrNull())

        fun line(processStart: Long?, requested: Long, spawned: Long, ready: Long): String {
            val parts = ArrayList<String>()
            if (processStart != null && processStart in 1..requested && requested - processStart < LAUNCH_WINDOW_MS) {
                parts += "app ${requested - processStart} ms"
            }
            parts += "prepare ${spawned - requested} ms"
            parts += "dsh ${ready - spawned} ms"
            return "[dsh-app] startup: ${parts.joinToString(", ")}"
        }

        private const val LAUNCH_WINDOW_MS = 30_000L
    }
}
