package io.github.ccch1mneyyy.dsh_app.phone.background

internal class TreeRegistration<C : Any>(private val unregisterClient: (C) -> Unit) {
    private var client: C? = null
    private var unregisterAttempts = 0L

    fun register(value: C, registerClient: (C) -> Unit) {
        check(client == null)
        client = value
        registerClient(value)
    }

    fun unregister() {
        val original = client ?: return
        unregisterAttempts++
        unregisterClient(original)
        client = null
    }

    fun close(disconnect: () -> Unit): Boolean {
        val before = unregisterAttempts
        runCatching { disconnect() }
        if (client != null && unregisterAttempts == before) runCatching { unregister() }
        return client == null
    }
}
