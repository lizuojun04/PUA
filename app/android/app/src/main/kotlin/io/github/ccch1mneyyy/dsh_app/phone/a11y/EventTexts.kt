package io.github.ccch1mneyyy.dsh_app.phone.a11y

import android.os.Build
import android.view.accessibility.AccessibilityEvent
import android.view.accessibility.AccessibilityNodeInfo

internal class EventTexts {
    private val store = EventTextStore<AccessibilityEvent, AccessibilityNodeInfo>({ it.windowId }) { event ->
        try { if (Build.VERSION.SDK_INT >= 33) event.getSource(0) else event.source } catch (_: Exception) { null }
    }

    fun record(event: AccessibilityEvent) {
        if (event.eventType != AccessibilityEvent.TYPE_VIEW_TEXT_SELECTION_CHANGED &&
            event.eventType != AccessibilityEvent.TYPE_VIEW_TEXT_CHANGED) return
        if (event.isPassword) return
        @Suppress("DEPRECATION")
        val copy = if (Build.VERSION.SDK_INT >= 30) AccessibilityEvent(event) else AccessibilityEvent.obtain(event)
        store.add(copy, event.text.joinToString(""))
    }

    fun text(node: AccessibilityNodeInfo): String? = store.text(node, node.windowId)
}

internal class EventTextStore<E : Any, K : Any>(private val windowOf: (E) -> Int, private val sourceOf: (E) -> K?) {
    private class Pending<E>(val event: E, val text: String, val seq: Long)
    private class Known(val window: Int, val text: String)

    private val lock = Any()
    private val resolving = Any()
    private var seq = 0L
    private val pending = ArrayDeque<Pending<E>>()
    private val lostAt = HashMap<Int, Long>()
    private val known = object : LinkedHashMap<K, Known>(16, 0.75f, true) {
        override fun removeEldestEntry(eldest: MutableMap.MutableEntry<K, Known>?) = size > MAX_KNOWN
    }

    fun add(event: E, text: String) = synchronized(lock) {
        pending.addLast(Pending(event, text, ++seq))
        while (pending.size > MAX_PENDING) {
            val lost = pending.removeFirst()
            val window = windowOf(lost.event)
            known.values.removeAll { it.window == window }
            lostAt[window] = lost.seq
        }
    }

    fun text(key: K, window: Int): String? = synchronized(resolving) {
        val mine = synchronized(lock) {
            val out = pending.filter { windowOf(it.event) == window }
            if (out.isNotEmpty()) pending.removeAll { windowOf(it.event) == window }
            out
        }
        for (p in mine) {
            val source = sourceOf(p.event) ?: continue
            synchronized(lock) {
                if (p.seq > (lostAt[window] ?: 0L)) known[source] = Known(window, p.text)
            }
        }
        synchronized(lock) { known[key]?.text }
    }

    private companion object {
        const val MAX_PENDING = 32
        const val MAX_KNOWN = 64
    }
}
