package io.github.ccch1mneyyy.dsh_app.phone.runtime

internal interface RuntimeWaitClock {
    data class Stamp(val count: Long, val atMs: Long)
    fun nowMs(): Long
    fun stamp(): Stamp
    fun awaitChange(since: Long, deadlineMs: Long, cancelled: () -> Boolean)
}

internal data class RuntimeWaitResult<T>(val value: T, val waitMs: Long, val waitedFor: WaitedFor,
                                       val yieldedForLocalAction: Boolean = false) {
    fun candidates(condition: ConditionCheck?): List<PlanCandidate> =
        if (waitedFor == WaitedFor.EXPECT && condition is ConditionCheck.Ambiguous) condition.candidates else emptyList()
}

internal class RuntimeWaiter(private val clock: RuntimeWaitClock) {
    fun <T> await(
        since: Long,
        firstMs: Long,
        quietMs: Long,
        timeoutMs: Long,
        cancelled: () -> Boolean,
        read: () -> T,
        ready: (T) -> Boolean,
        same: (T, T) -> Boolean,
        changed: (T) -> Boolean,
        expect: ((T) -> Boolean)? = null,
        unfinishedMs: Long = 0,
        fixedFallback: Boolean = false,
        yieldForLocalAction: ((T) -> Boolean)? = null,
        refreshIncomplete: Boolean = false,
        start: Long = clock.nowMs(),
    ): RuntimeWaitResult<T> {
        val settleDeadline = start + timeoutMs
        var deadline = settleDeadline
        var unfinished = false
        var cursor = clock.stamp().count
        if (cancelled()) throw InterruptedException()
        var value = read()
        var stableAt = clock.nowMs() + CONFIRM_MS
        var confirmed = false
        fun result(reason: WaitedFor, yielded: Boolean = false) =
            RuntimeWaitResult(value, clock.nowMs() - start, reason, yielded)
        fun timedOut(): RuntimeWaitResult<T> {
            if (refreshIncomplete && expect == null && !ready(value) && clock.nowMs() < deadline) {
                if (cancelled()) throw InterruptedException()
                value = read()
                if (cancelled()) throw InterruptedException()
            }
            return result(WaitedFor.TIMEOUT)
        }
        while (true) {
            if (cancelled()) throw InterruptedException()
            val now = clock.nowMs()
            if (expect != null && now <= deadline && expect(value)) {
                if (cancelled()) throw InterruptedException()
                if (clock.nowMs() > deadline) return result(WaitedFor.TIMEOUT)
                return result(WaitedFor.EXPECT)
            }
            if (cancelled()) throw InterruptedException()
            if (clock.nowMs() < deadline && yieldForLocalAction?.invoke(value) == true) {
                if (cancelled()) throw InterruptedException()
                if (clock.nowMs() >= deadline) return result(WaitedFor.TIMEOUT)
                return result(WaitedFor.NONE, yielded = true)
            }
            val stamp = clock.stamp()
            val legacyAt = minOf(settleDeadline,
                if (fixedFallback || stamp.count == since) start + firstMs else stamp.atMs + quietMs)
            val usable = ready(value)
            if (expect == null && !usable && !unfinished && now >= legacyAt) {
                if (unfinishedMs == 0L) return timedOut()
                unfinished = true
                deadline = minOf(now, settleDeadline) + unfinishedMs
            }
            if (clock.nowMs() >= deadline) return timedOut()
            if (expect == null && usable) {
                val stable = if (changed(value)) confirmed && now >= stableAt else now >= legacyAt
                if (stable) {
                    if (cancelled()) throw InterruptedException()
                    if (clock.nowMs() >= deadline) return timedOut()
                    return result(WaitedFor.STABLE)
                }
            }
            val next = when {
                expect != null || unfinished && !usable -> deadline
                !usable -> legacyAt
                changed(value) -> stableAt
                else -> legacyAt
            }
            clock.awaitChange(cursor, minOf(next, deadline), cancelled)
            if (cancelled()) throw InterruptedException()
            cursor = clock.stamp().count
            val current = read()
            confirmed = usable && ready(current) && same(value, current)
            if (!confirmed) stableAt = clock.nowMs() + CONFIRM_MS
            value = current
        }
    }

    companion object {
        internal const val CONFIRM_MS = 100L
    }
}
