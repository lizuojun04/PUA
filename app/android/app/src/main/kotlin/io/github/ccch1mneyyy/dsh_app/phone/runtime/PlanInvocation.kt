package io.github.ccch1mneyyy.dsh_app.phone.runtime

import io.github.ccch1mneyyy.dsh_app.phone.PhoneTasks

internal class PlanInvocation {
    private data class Hooks(val begin: () -> Unit, val finish: (PhonePlanResult) -> Unit)
    private var hooks: Hooks? = null
    private var attached = false
    private var started = false
    private var closed = false
    private var pending: PhonePlanResult? = null

    fun attach(begin: () -> Unit = {}, finish: (PhonePlanResult) -> Unit) {
        val late = synchronized(this) {
            check(!attached)
            attached = true
            if (closed) pending.also { pending = null }
            else { hooks = Hooks(begin, finish); null }
        }
        late?.let(finish)
    }

    fun begin(): Boolean = synchronized(this) {
        if (closed) return false
        check(attached)
        if (!started) {
            started = true
            checkNotNull(hooks).begin()
        }
        true
    }

    fun closeOnce(result: PhonePlanResult): Boolean {
        val finish = synchronized(this) {
            if (closed) return false
            closed = true
            val callback = hooks?.finish
            hooks = null
            if (!attached) pending = result
            callback
        }
        finish?.invoke(result)
        return true
    }
}

internal class PlanCallCompletion(
    private val cursor: (PhoneTasks.Owner) -> Int? = { null },
    private val record: (PhoneTasks.Owner, PhonePlan, PhonePlanResult, Int?, Int?) -> Unit,
) {
    private data class Bound(val owner: PhoneTasks.Owner, val plan: PhonePlan, val start: Int?)
    private data class Delivery(val bound: Bound, val result: PhonePlanResult, val end: Int?)
    private var bound: Bound? = null
    private var attached = false
    private var closed = false
    private var terminal: PhonePlanResult? = null

    @Volatile
    var warnings: List<String> = emptyList()
        private set

    @Volatile
    var sourceReadDenied: Boolean = false
        private set

    fun markSourceReadDenied() = synchronized(this) {
        if (!closed) sourceReadDenied = true
    }

    fun bind(owner: PhoneTasks.Owner, plan: PhonePlan) {
        val delivery = synchronized(this) {
            check(!attached)
            attached = true
            val value = Bound(owner, plan, cursor(owner))
            if (closed) Delivery(value, checkNotNull(terminal), value.start)
            else { bound = value; warnings = plan.warnings; null }
        }
        delivery?.let(::deliver)
    }

    fun begin(): Boolean = synchronized(this) {
        if (closed) return false
        bound?.plan?.invocation?.begin() ?: true
    }

    fun closeOnce(result: PhonePlanResult): PhonePlanResult {
        val delivery = synchronized(this) {
            if (closed) return checkNotNull(terminal)
            closed = true
            val completed = if (sourceReadDenied && !result.sourceReadDenied) result.copy(sourceReadDenied = true) else result
            terminal = completed
            val value = bound
            bound = null
            if (value == null) null else Delivery(value, completed, cursor(value.owner))
        }
        delivery?.let(::deliver)
        return checkNotNull(terminal)
    }

    private fun deliver(value: Delivery) {
        runCatching { value.bound.plan.invocation?.closeOnce(value.result) }
        runCatching { record(value.bound.owner, value.bound.plan, value.result, value.bound.start, value.end) }
    }
}
