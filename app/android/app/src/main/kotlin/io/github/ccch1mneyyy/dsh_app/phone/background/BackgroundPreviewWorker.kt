package io.github.ccch1mneyyy.dsh_app.phone.background

import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit

internal class BackgroundPreviewWorker {
    private var worker: ExecutorService? = null
    fun acquire(): ExecutorService? {
        val old = worker
        if (old != null && !old.isTerminated) return old.takeUnless { it.isShutdown }
        return Executors.newSingleThreadExecutor { job -> Thread(job, "dsh-preview").apply { isDaemon = true } }
            .also { worker = it }
    }
    fun stop() {
        val old = worker ?: return
        old.shutdown()
        awaitQuietly(old, STOP_TIMEOUT_MS)
    }

    fun drained(): Boolean {
        val old = worker ?: return true
        if (!old.isTerminated && old.isShutdown) awaitQuietly(old, DRAIN_TIMEOUT_MS)
        if (!old.isTerminated) return false
        worker = null
        return true
    }

    private fun awaitQuietly(old: ExecutorService, timeoutMs: Long) {
        try { old.awaitTermination(timeoutMs, TimeUnit.MILLISECONDS) }
        catch (_: InterruptedException) { Thread.currentThread().interrupt() }
    }

    private companion object {
        const val STOP_TIMEOUT_MS = 1_000L
        const val DRAIN_TIMEOUT_MS = 250L
    }
}
