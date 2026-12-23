package io.github.ccch1mneyyy.dsh_app.media

internal class MediaPermissionQueue {
    var owner: Any = Any()
        private set
    private data class Waiter(val granted: () -> Unit, val denied: () -> Unit)
    private val waiters = mutableListOf<Waiter>()
    val waiting: Boolean get() = waiters.isNotEmpty()
    fun isCurrent(candidate: Any): Boolean = candidate === owner

    fun enqueue(candidate: Any, granted: () -> Unit, denied: () -> Unit): Boolean {
        if (!isCurrent(candidate)) { denied(); return false }
        val first = waiters.isEmpty()
        waiters.add(Waiter(granted, denied))
        return first
    }

    fun resolve(granted: Boolean) {
        val batch = waiters.toList()
        waiters.clear()
        for (waiter in batch) if (granted) waiter.granted() else waiter.denied()
    }

    fun retire() {
        owner = Any()
        resolve(false)
    }
}
