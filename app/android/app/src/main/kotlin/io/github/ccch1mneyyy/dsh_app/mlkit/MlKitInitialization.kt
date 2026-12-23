package io.github.ccch1mneyyy.dsh_app.mlkit

internal class MlKitInitialization {
    private var attempted = false
    private var succeeded = false

    @Synchronized
    fun ensureInitialized(initialize: () -> Unit) {
        if (succeeded) return
        check(!attempted) { "ML Kit initialization unavailable" }
        attempted = true
        initialize()
        succeeded = true
    }
}
