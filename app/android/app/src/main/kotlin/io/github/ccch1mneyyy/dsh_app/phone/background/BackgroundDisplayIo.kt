package io.github.ccch1mneyyy.dsh_app.phone.background

import java.util.UUID
import java.util.concurrent.Callable
import java.util.concurrent.ExecutionException
import java.util.concurrent.Executors
import java.util.concurrent.Future

internal class BackgroundDisplayIo<C : Any> {
    val owner: String = UUID.randomUUID().toString()
    private val lock = Any()
    private val io = Executors.newSingleThreadExecutor { r -> Thread(r, "dsh-display-io").apply { isDaemon = true } }
    private var activeCalls = 0
    private var previewCalls = 0
    private var releaseStarted = false
    private var releasing = false
    private var completed = false
    private var pinned: C? = null
    private var firstRequest = false
    private var notAdmitted = false

    fun wasNotAdmitted(): Boolean = synchronized(lock) { notAdmitted }

    fun <R> startResource(peer: C, exchange: (beforeSend: () -> Unit) -> R, admission: (R) -> Boolean?): R {
        val reply = exchange {
            synchronized(lock) {
                check(!releaseStarted && activeCalls > 0 && !firstRequest && pinned == null)
                pinned = peer
                firstRequest = true
            }
        }
        val accepted = admission(reply)
        synchronized(lock) {
            if (firstRequest) {
                check(pinned === peer)
                if (accepted == false) notAdmitted = true
            }
        }
        return reply
    }

    fun checkDispatch() = synchronized(lock) {
        check(!releaseStarted && activeCalls > 0 && pinned != null && !notAdmitted) {
            "Background resource admission was stopped"
        }
    }

    fun peer(): C? = synchronized(lock) { pinned }

    fun previewAvailable(peer: C): Boolean = synchronized(lock) { !releaseStarted && pinned === peer }
    fun previewClosed(): Boolean = synchronized(lock) { releaseStarted }

    fun existingResource(matches: (C) -> Boolean): Boolean = synchronized(lock) {
        val peer = pinned ?: return false
        !releaseStarted && !notAdmitted && matches(peer)
    }


    fun <T> commitObservation(block: () -> T): T = synchronized(lock) {
        check(!releaseStarted) { "Background resource admission was stopped" }
        block()
    }

    fun seal() = synchronized(lock) {
        releaseStarted = true
        finishUnused()
    }

    fun <T> call(block: () -> T): T {
        if (Thread.currentThread().isInterrupted) throw InterruptedException()
        synchronized(lock) {
            check(!releaseStarted) { "Background resource admission was stopped" }
            activeCalls++
        }
        try {
            return await(io.submit(Callable {
                synchronized(lock) { check(!releaseStarted) { "Background resource admission was stopped" } }
                block()
            }))
        } finally {
            synchronized(lock) { activeCalls--; finishUnused() }
        }
    }

    fun <T> tryPreview(block: (C) -> T?): T? {
        if (Thread.currentThread().isInterrupted) throw InterruptedException()
        val future = synchronized(lock) {
            if (releaseStarted || activeCalls != 0) return null
            val current = pinned ?: return null
            activeCalls++
            previewCalls++
            io.submit(Callable {
                synchronized(lock) {
                    if (releaseStarted || activeCalls > previewCalls) return@Callable null
                }
                block(current)
            })
        }
        try {
            return await(future)
        } finally {
            synchronized(lock) { activeCalls--; previewCalls--; finishUnused() }
        }
    }

    fun release(block: (C) -> Boolean): Boolean {
        val peer = synchronized(lock) {
            releaseStarted = true
            finishUnused()
            if (completed) return true
            if (activeCalls > previewCalls || releasing) return false
            releasing = true
            checkNotNull(pinned)
        }
        try {
            val ok = await(io.submit(Callable { block(peer) }))
            synchronized(lock) {
                if (ok) { completed = true; io.shutdown() }
            }
            return ok
        } finally { synchronized(lock) { releasing = false } }
    }

    private fun finishUnused() {
        if (notAdmitted && activeCalls == 0) { releaseStarted = true; pinned = null }
        if (releaseStarted && activeCalls == 0 && pinned == null && !completed) {
            completed = true
            io.shutdown()
        }
    }

    private fun <T> await(future: Future<T>): T {
        var interrupted = false
        try {
            while (true) {
                try { return future.get() }
                catch (_: InterruptedException) { interrupted = true }
                catch (e: ExecutionException) { throw (e.cause ?: e) }
            }
        } finally { if (interrupted) Thread.currentThread().interrupt() }
    }
}
