package io.github.ccch1mneyyy.dsh_app.phone.a11y

import android.os.Looper
import android.os.SystemClock
import android.view.accessibility.AccessibilityEvent
import io.github.ccch1mneyyy.dsh_app.phone.runtime.RuntimeWaitClock

internal class EventClock(private val uptimeMillis: () -> Long = SystemClock::uptimeMillis) : RuntimeWaitClock {
    @Suppress("PLATFORM_CLASS_MAPPED_TO_KOTLIN")
    private val lock = Object()

    @Volatile var count = 0L
        private set

    @Volatile var coordinateRevision = 0L
        private set

    @Volatile var lastAt = 0L
        private set

    @Volatile var lastPackage: String? = null
        private set

    private val contentAt = java.util.concurrent.ConcurrentHashMap<String, Long>()

    fun tick(packageName: CharSequence?, eventType: Int?) {
        val content = eventType == AccessibilityEvent.TYPE_WINDOW_CONTENT_CHANGED ||
            eventType == AccessibilityEvent.TYPE_VIEW_TEXT_CHANGED
        synchronized(lock) {
            count++
            if (content || eventType == AccessibilityEvent.TYPE_VIEW_SCROLLED) coordinateRevision = count
            lastAt = uptimeMillis()
            if (packageName != null) {
                val pkg = packageName.toString()
                lastPackage = pkg
                if (content) contentAt[pkg] = count
            }
            lock.notifyAll()
        }
    }

    fun contentChangedSince(packageName: String?, since: Long): Boolean =
        packageName != null && (contentAt[packageName] ?: Long.MIN_VALUE) > since

    override fun nowMs(): Long = uptimeMillis()

    override fun stamp(): RuntimeWaitClock.Stamp = synchronized(lock) {
        RuntimeWaitClock.Stamp(count, lastAt)
    }

    override fun awaitChange(since: Long, deadlineMs: Long, cancelled: () -> Boolean) {
        if (Looper.myLooper() == Looper.getMainLooper()) return
        synchronized(lock) {
            while (count == since) {
                val left = deadlineMs - uptimeMillis()
                if (left <= 0 || cancelled()) return
                lock.wait(minOf(left, 100))
            }
        }
    }

    fun pause(ms: Long, cancelled: () -> Boolean = { false }) {
        if (Looper.myLooper() == Looper.getMainLooper()) return
        val end = uptimeMillis() + ms
        synchronized(lock) {
            while (true) {
                val left = end - uptimeMillis()
                if (left <= 0 || cancelled()) return
                lock.wait(minOf(left, 50))
            }
        }
    }
}
