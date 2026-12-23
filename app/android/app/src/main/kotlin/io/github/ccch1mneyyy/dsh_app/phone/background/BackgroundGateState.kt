package io.github.ccch1mneyyy.dsh_app.phone.background

internal class BackgroundGateState {
    data class Snapshot(val connectionError: Int? = null)

    @Volatile var snapshot = Snapshot()
        private set

    @Synchronized fun reset() { snapshot = Snapshot() }

    @Synchronized fun connectionFailed(reason: Int, mayApply: () -> Boolean) {
        if (mayApply()) snapshot = Snapshot(reason)
    }

    @Synchronized fun connected(observed: Snapshot) {
        if (snapshot === observed && snapshot.connectionError != null) snapshot = Snapshot()
    }
}
