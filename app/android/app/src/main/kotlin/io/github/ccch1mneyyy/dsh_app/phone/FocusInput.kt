package io.github.ccch1mneyyy.dsh_app.phone

import java.util.concurrent.atomic.AtomicReference

class FocusObservation internal constructor(val elementId: Int) {
    private val reply = AtomicReference<PhoneReplyCommit?>(null)

    internal fun bind(commit: PhoneReplyCommit): Boolean = reply.compareAndSet(null, commit)

    internal val committed: Boolean get() = reply.get()?.committed == true
}

interface FocusInput : AutoCloseable {
    enum class Method { INPUT_METHOD, CLIPBOARD }
    val method: Method get() = Method.INPUT_METHOD
    val target: TargetInfo

    fun perform(text: String, allowed: () -> Boolean): ActionResult

    override fun close()
}

internal class PreparedInputFocus(private val required: Boolean) {
    var changed = false
        private set

    fun permits(focused: () -> Boolean): Boolean {
        if (!required) return true
        if (changed) return false
        return focused().also { if (!it) changed = true }
    }
}
