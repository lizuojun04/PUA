package io.github.ccch1mneyyy.dsh_app.phone.background

import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.TimeoutException

internal class ProbeActivitySession {
    private var started = false
    private var finisher: (() -> Unit)? = null
    private val destroyed = CountDownLatch(1)
    private val cleanup = ProbeCleanup {
        val finish = synchronized(this) {
            if (!started) destroyed.countDown()
            finisher
        }
        finish?.invoke()
    }
    val isSealed: Boolean get() = cleanup.isSealed

    @Synchronized fun starting() {
        check(!isSealed && !started)
        started = true
    }

    @Synchronized fun rejected() {
        check(finisher == null)
        destroyed.countDown()
    }

    fun connected(finish: () -> Unit): Boolean {
        val closeNow = synchronized(this) {
            if (finisher != null) return false
            finisher = finish
            isSealed
        }
        if (closeNow) finish()
        return true
    }

    @Synchronized fun detached() {
        if (finisher != null) destroyed.countDown()
    }

    fun close(timeoutMs: Long = 2_000) {
        cleanup.close(onUiThread = true, post = { false })
        if (!destroyed.await(timeoutMs, TimeUnit.MILLISECONDS)) throw TimeoutException()
    }
}
