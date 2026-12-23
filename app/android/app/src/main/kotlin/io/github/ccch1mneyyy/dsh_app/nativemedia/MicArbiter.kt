package io.github.ccch1mneyyy.dsh_app.nativemedia

object MicArbiter {
    fun interface Holder {
        fun yieldMic()
    }

    private var plugin: Holder? = null
    private var dictation = 0
    private val unfinished = HashSet<Int>()

    var dictating = false
        private set

    fun beginDictation(): Int {
        val holder = plugin
        plugin = null
        holder?.yieldMic()
        dictating = true
        return (++dictation).also { unfinished += it }
    }

    fun endDictation(token: Int) {
        unfinished.remove(token)
        dictating = unfinished.isNotEmpty()
    }

    fun acquire(holder: Holder): Boolean {
        if (dictating) return false
        plugin = holder
        return true
    }

    fun release(holder: Holder) {
        if (plugin === holder) plugin = null
    }

    internal fun reset() {
        plugin = null
        unfinished.clear()
        dictating = false
    }
}
