package io.github.ccch1mneyyy.dsh_app.files.saf

import java.io.Closeable

class RootMaintenanceActiveException : IllegalStateException("Ubuntu root maintenance mode is active")

class SafShareSaveException(cause: Throwable? = null) :
    IllegalStateException("could not save document sharing; retry the change", cause)

class SafShareState(workspace: Boolean = false, rootMaintenance: Boolean = false) {
    private val access = Any()
    private val requestLock = Any()
    @Volatile private var requests = Requests()
    @Volatile var workspaceEnabled: Boolean = workspace
        private set
    @Volatile var rootMaintenanceEnabled: Boolean = rootMaintenance
        private set
    @Volatile private var workspaceGeneration = 0L
    @Volatile private var rootGeneration = 0L
    @Volatile private var rootVerified = false

    val runtimeBlocked: Boolean get() = rootMaintenanceEnabled || requests.maintenanceChanges > 0
    val rootMaintenanceReady: Boolean get() = rootMaintenanceEnabled && rootVerified && requests.maintenanceChanges == 0

    fun requireRuntimeAvailable() {
        if (runtimeBlocked) throw RootMaintenanceActiveException()
    }

    fun beginRootChange() = changeRequest(Request.MAINTENANCE, 1)
    fun endRootChange() = changeRequest(Request.MAINTENANCE, -1)

    fun requestClose(scope: String): Closeable = request(when (scope) {
        "workspace" -> Request.WORKSPACE_CLOSE
        "rootfs" -> Request.ROOT_CLOSE
        else -> throw IllegalArgumentException("unknown document scope")
    })

    fun <T> withRootMutation(revoke: () -> Unit, changed: () -> Unit, action: () -> T): T {
        val mutation = request(Request.NAMESPACE)
        var failure: Throwable? = null
        try {
            changed()
            return synchronized(access) {
                workspaceGeneration++
                rootGeneration++
                revoke()
                action()
            }
        } catch (error: Throwable) {
            failure = error
            throw error
        } finally {
            mutation.close()
            try { changed() } catch (error: Throwable) {
                if (failure == null) throw error
                if (error !== failure) failure.addSuppressed(error)
            }
        }
    }

    fun generation(scope: String): Long = when (scope) {
        "workspace" -> workspaceGeneration
        "rootfs" -> rootGeneration
        else -> throw IllegalArgumentException("unknown document scope")
    }

    fun <T> withDocumentCall(action: () -> T): T {
        checkNamespaceRequest()
        return synchronized(access) {
            checkNamespaceRequest()
            action()
        }
    }

    fun <T> withAccess(
        scope: String,
        rootSafe: () -> Boolean,
        expectedGeneration: Long? = null,
        action: () -> T,
    ): T {
        checkRequests(scope)
        return synchronized(access) {
            checkRequests(scope)
            val enabled = when (scope) {
                "workspace" -> workspaceEnabled
                "rootfs" -> rootMaintenanceReady && rootSafe()
                else -> throw IllegalArgumentException("unknown document scope")
            }
            if (!enabled || expectedGeneration != null && expectedGeneration != generation(scope)) {
                throw SecurityException("document sharing is closed")
            }
            action()
        }
    }

    fun setWorkspace(
        enabled: Boolean,
        persist: (Boolean) -> Boolean,
        prepare: () -> Unit,
        revoke: () -> Unit,
        changed: () -> Unit,
    ) = withCloseRequest("workspace", enabled) {
        synchronized(access) {
            if (enabled) prepare()
            update("workspace", enabled, persist, revoke, changed)
        }
    }

    fun setRootMaintenance(
        enabled: Boolean,
        checkStopped: () -> Unit,
        persist: (Boolean) -> Boolean,
        revoke: () -> Unit,
        changed: () -> Unit,
        onEnabled: () -> Unit = {},
    ) = withCloseRequest("rootfs", enabled) {
        if (enabled) checkStopped()
        synchronized(access) { update("rootfs", enabled, persist, revoke, changed) }
        if (enabled) onEnabled()
    }

    fun confirmRootStopped() = synchronized(access) {
        if (rootMaintenanceEnabled) rootVerified = true
    }

    private fun checkRequests(scope: String) {
        val pending = requests
        val closing = when (scope) {
            "workspace" -> pending.workspaceCloses
            "rootfs" -> pending.rootCloses
            else -> throw IllegalArgumentException("unknown document scope")
        }
        if (closing > 0 || pending.namespaceChanges > 0) throw SecurityException("document sharing is closing or changing")
    }

    private fun checkNamespaceRequest() {
        if (requests.namespaceChanges > 0) throw SecurityException("document namespace is changing")
    }

    private fun <T> withCloseRequest(scope: String, enabled: Boolean, action: () -> T): T {
        val closing = if (enabled) null else requestClose(scope)
        try { return action() } finally { closing?.close() }
    }

    private fun request(kind: Request): Closeable {
        changeRequest(kind, 1)
        var released = false
        return Closeable {
            synchronized(requestLock) {
                if (!released) {
                    released = true
                    changeRequest(kind, -1)
                }
            }
        }
    }

    private fun changeRequest(kind: Request, delta: Int) = synchronized(requestLock) {
        requests = when (kind) {
            Request.WORKSPACE_CLOSE -> requests.copy(workspaceCloses = requests.workspaceCloses + delta)
            Request.ROOT_CLOSE -> requests.copy(rootCloses = requests.rootCloses + delta)
            Request.NAMESPACE -> requests.copy(namespaceChanges = requests.namespaceChanges + delta)
            Request.MAINTENANCE -> requests.copy(maintenanceChanges = requests.maintenanceChanges + delta)
        }
    }

    private enum class Request { WORKSPACE_CLOSE, ROOT_CLOSE, NAMESPACE, MAINTENANCE }
    private data class Requests(
        val workspaceCloses: Int = 0,
        val rootCloses: Int = 0,
        val namespaceChanges: Int = 0,
        val maintenanceChanges: Int = 0,
    )

    private fun update(
        scope: String,
        enabled: Boolean,
        persist: (Boolean) -> Boolean,
        revoke: () -> Unit,
        changed: () -> Unit,
    ) {
        try {
            if (!persist(enabled)) throw SafShareSaveException()
        } catch (error: Exception) {
            publish(scope, false)
            runCatching { persist(false) }
            runCatching { revoke() }
            changed()
            throw if (error is SafShareSaveException) error else SafShareSaveException(error)
        }
        publish(scope, enabled)
        try {
            if (!enabled) revoke()
        } finally {
            changed()
        }
    }

    private fun publish(scope: String, enabled: Boolean) {
        if (scope == "workspace") {
            workspaceEnabled = enabled
            if (!enabled) workspaceGeneration++
        } else {
            rootMaintenanceEnabled = enabled
            rootVerified = enabled
            if (!enabled) rootGeneration++
        }
    }
}
