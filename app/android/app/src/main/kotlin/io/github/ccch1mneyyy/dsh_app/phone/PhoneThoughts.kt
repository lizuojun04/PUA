package io.github.ccch1mneyyy.dsh_app.phone

import java.util.concurrent.ConcurrentHashMap

object PhoneThoughts {
    private val bySession = ConcurrentHashMap<String, String>()

    @Volatile var listener: (() -> Unit)? = null

    fun set(session: String, text: String?) {
        val words = text?.trim()?.takeIf { it.isNotEmpty() }?.takeLast(MAX_CHARS)
        val changed = if (words == null) bySession.remove(session) != null else bySession.put(session, words) != words
        if (bySession.size > MAX_SESSIONS) bySession.keys.filter { it != session }.take(bySession.size - MAX_SESSIONS).forEach(bySession::remove)
        if (changed) listener?.invoke()
    }

    fun get(session: String?): String? = session?.let(bySession::get)

    fun clear() {
        if (bySession.isEmpty()) return
        bySession.clear()
        listener?.invoke()
    }

    const val MAX_CHARS = 600
    private const val MAX_SESSIONS = 8
}
