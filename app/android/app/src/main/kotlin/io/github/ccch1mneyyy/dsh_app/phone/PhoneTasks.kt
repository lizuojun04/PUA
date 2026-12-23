package io.github.ccch1mneyyy.dsh_app.phone

import java.util.concurrent.CopyOnWriteArrayList

internal class OperatorWriteRetry(
    private val alreadyPending: (target: Pair<String?, String>, beforeDriver: Boolean) -> Boolean,
    private val reserve: (Pair<String?, String>) -> Unit,
    private val settle: (Pair<String?, String>) -> Unit,
) {
    private var selected: Pair<String?, String>? = null
    private var enteredDriver = false
    private var awaitingDriverReturn = false
    private var currentStageRefused = false
    private var earlierWritePossible = false
    private var currentStageTarget: Pair<String?, String>? = null
    private val earlierTargets = mutableSetOf<Pair<String?, String>>()
    private var returnedWithoutProof = false

    @Synchronized fun stoppedBeforeWrite(): Boolean = currentStageRefused && !earlierWritePossible
    private val reconfirm = mutableSetOf<Pair<String?, String>>()

    @Synchronized fun needsConfirmation(pkg: String?, word: String?): Boolean {
        val kind = when (word) {
            "发送", "提交", "send", "submit" -> "submit" // l10n:keep native target classification
            "付款", "支付", "pay", "payment" -> "pay" // l10n:keep native target classification
            "删除", "delete" -> "delete" // l10n:keep native target classification
            "发布", "publish", "post" -> "publish" // l10n:keep native target classification
            "购买", "purchase", "buy" -> "buy" // l10n:keep native target classification
            "下单", "place order" -> "place order" // l10n:keep native target classification
            "转账", "transfer" -> "transfer" // l10n:keep native target classification
            "清空", "clear all" -> "clear all" // l10n:keep native target classification
            "卸载", "uninstall" -> "uninstall" // l10n:keep native target classification
            "注销", "unregister" -> "unregister" // l10n:keep native target classification
            "退出登录", "logout", "signout", "log out", "sign out" -> "logout" // l10n:keep native target classification
            "授权", "authorize" -> "authorize" // l10n:keep native target classification
            "拨打", "dial", "call" -> "dial" // l10n:keep native target classification
            else -> word
        }
        selected = kind?.let { pkg to it }
        if (awaitingDriverReturn) currentStageTarget = selected
        val target = selected ?: return false
        if (alreadyPending(target, !awaitingDriverReturn)) reconfirm.add(target)
        return target in reconfirm
    }

    @Synchronized fun enterDriver() {
        if (enteredDriver && !currentStageRefused) {
            earlierWritePossible = true
            currentStageTarget?.let(earlierTargets::add)
        }
        enteredDriver = true
        awaitingDriverReturn = true
        currentStageRefused = false
        currentStageTarget = selected
    }

    @Synchronized fun noWrite() { currentStageRefused = true }

    @Synchronized fun driverReturned(result: ActionResult) {
        awaitingDriverReturn = false
        if (result.staleSnapshot || result.targetMatchRefused || result.stoppedBeforeWrite) noWrite()
        else returnedWithoutProof = true
    }

    @Synchronized fun conclude(verified: Boolean, uncertain: Boolean) {
        if (!enteredDriver) return
        val targets = earlierTargets.toMutableSet()
        if (!currentStageRefused) currentStageTarget?.let(targets::add)
        if (verified) targets.forEach(settle)
        else if (uncertain || returnedWithoutProof) targets.forEach(reserve)
    }

}

class PhoneTasks(
    private val clock: () -> Long = System::currentTimeMillis,
    val idleMs: Long = 30 * 60_000L,
    val stopHoldMs: Long = 30_000L,
    private val idSource: (() -> Long)? = null,
) {
    enum class StopSource { USER, SCREEN_OFF, ENVIRONMENT }

    data class Snapshot(
        val id: Long,
        val active: Boolean,
        val app: String?,
        val paused: Boolean,
        val stopped: Boolean,
        val stopReason: String?,
        val waived: Boolean = false,
        internal val lifecycle: Long = 0,
        val interrupted: Boolean = false,
        val stopSource: StopSource? = null,
    ) {
        fun toMap(): Map<String, Any?> =
            linkedMapOf("id" to id, "active" to active, "app" to app, "paused" to paused, "stopped" to stopped,
                "waived" to waived, "interrupted" to interrupted, "stopSource" to stopSource?.name)
    }

    sealed interface Begin {
        class Go(internal val owner: Owner, val newTask: Boolean) : Begin {
            val taskId: Long get() = owner.taskId
        }
        class Refused(val message: String) : Begin
    }

    private val lock = Object()
    private var nextId = 1L
    private var taskId = 0L
    private var lifecycle = 0L
    private var admissionEpoch = 0L
    private var active = false
    private var lastCallAt = 0L
    private var stoppedUntil = 0L
    private var stopReason: String? = null
    private var stopSource: StopSource? = null
    private var interrupted = false
    private val approved = LinkedHashSet<String>()
    private val grants = LinkedHashSet<String>()
    private val uncertainOperatorWrites = mutableMapOf<Pair<String?, String>, Any>()
    private var waived = false
    private var visualLifecycle = -1L
    private val visualScopes = mutableMapOf<PhoneScreen, VisualScope>()
    private val visualGrants = mutableMapOf<PhoneScreen, VisualScope>()
    private val notified = HashSet<String>()
    private var app: String? = null
    private var paused = false
    private val interjections = ArrayList<String>()
    private var inFlight = 0
    private val listeners = CopyOnWriteArrayList<(Snapshot) -> Unit>()

    fun addListener(l: (Snapshot) -> Unit) {
        listeners += l
    }

    fun removeListener(l: (Snapshot) -> Unit) {
        listeners -= l
    }

    internal fun admissionEpoch(): Long = synchronized(lock) { admissionEpoch }

    fun begin(expectedEpoch: Long? = null): Begin {
        var started = false
        val result: Begin
        synchronized(lock) {
            if (expectedEpoch != null && expectedEpoch != admissionEpoch) return Begin.Refused(STOPPED_MESSAGE)
            val now = clock()
            if (now < stoppedUntil) {
                if (stopSource == StopSource.USER) stoppedUntil = now + stopHoldMs
                return Begin.Refused(if (stopSource == StopSource.USER) STOPPED_MESSAGE else ENV_STOPPED_MESSAGE)
            }
            interrupted = false
            if (active && !paused && now - lastCallAt > idleMs) endLocked()
            if (!active) {
                active = true
                taskId = idSource?.invoke() ?: nextId++
                lifecycle++
                stopReason = null
                started = true
            }
            lastCallAt = now
            result = Begin.Go(Owner(taskId, lifecycle, true), started)
        }
        if (started) fire()
        return result
    }

    fun touch(owner: Owner?) = synchronized(lock) {
        if (owner != null && currentLocked(owner)) lastCallAt = clock()
    }

    fun expireIdle(): Boolean {
        val ended = synchronized(lock) { expireIdleLocked(clock()) } ?: return false
        fire(ended)
        return true
    }

    private fun expireIdleLocked(now: Long): Snapshot? {
        if (!idleLocked(now)) return null
        endLocked()
        return snapshotLocked(now)
    }

    internal class Change internal constructor(val snapshot: Snapshot)

    internal fun stopForOwner(owner: Owner, reason: String, source: StopSource = StopSource.USER): Change? = synchronized(lock) {
        if (!currentLocked(owner)) return null
        stopLocked(reason, source = source)
    }

    internal fun stopForSnapshot(expected: Snapshot, reason: String): Change? = synchronized(lock) {
        if (taskId != expected.id || lifecycle != expected.lifecycle) return null
        stopLocked(reason)
    }

    private fun stopLocked(reason: String, now: Long = clock(), source: StopSource = StopSource.USER): Change {
        interrupted = (now < stoppedUntil && interrupted) || (active && !idleLocked(now))
        admissionEpoch++
        if (active) endLocked() else lifecycle++
        stoppedUntil = now + stopHoldMs
        stopReason = reason
        stopSource = source
        paused = false
        lock.notifyAll()
        return Change(snapshotLocked(now))
    }

    internal fun resumeForSnapshot(expected: Snapshot): Change? = synchronized(lock) {
        if (taskId != expected.id || lifecycle != expected.lifecycle) return null
        if (clock() < stoppedUntil) {
            lifecycle++
            stoppedUntil = 0L
            stopReason = null
        }
        interrupted = false
        if (paused) {
            paused = false
            if (active) lastCallAt = clock()
        }
        lock.notifyAll()
        Change(snapshot())
    }

    internal fun publish(change: Change) = fire(change.snapshot)

    internal fun stopDeferred(reason: String, source: StopSource = StopSource.USER): Change = synchronized(lock) { stopLocked(reason, source = source) }

    internal fun stopActiveDeferred(reason: String, source: StopSource = StopSource.ENVIRONMENT): Change = synchronized(lock) {
        val now = clock()
        if (active && !idleLocked(now)) return stopLocked(reason, now, source)
        admissionEpoch++
        if (active) endLocked() else lifecycle++
        lock.notifyAll()
        Change(snapshotLocked(now))
    }

    fun stop(reason: String, source: StopSource = StopSource.USER) {
        publish(stopDeferred(reason, source))
    }

    fun endTask() {
        synchronized(lock) {
            if (!active) return
            endLocked()
            lock.notifyAll()
        }
        fire()
    }

    fun callStarted() = synchronized(lock) {
        inFlight++
    }

    fun callEnded(owner: Owner?) = synchronized(lock) {
        if (owner != null && currentLocked(owner)) lastCallAt = clock()
        if (inFlight > 0) inFlight--
    }

    val callsInFlight: Int get() = synchronized(lock) { inFlight }

    fun finish(expectedTaskId: Long? = null): Boolean = finishScope(expectedTaskId) != null

    fun finishScope(expectedTaskId: Long? = null): Owner? {
        val owner: Owner
        synchronized(lock) {
            if (expectedTaskId != null && expectedTaskId != taskId) return null
            if (inFlight > 0) return null
            val stopped = clock() < stoppedUntil
            if (!active && !stopped) return null
            if (active) endLocked() else lifecycle++
            stoppedUntil = 0L
            stopReason = null
            interrupted = false
            owner = Owner(taskId, lifecycle, false)
            lock.notifyAll()
        }
        fire()
        return owner
    }

    class Owner internal constructor(val taskId: Long, internal val lifecycle: Long, internal val active: Boolean)

    internal fun closeAdmissions(): Owner? = synchronized(lock) {
        admissionEpoch++
        activeOwner()
    }

    fun activeOwner(expectedTaskId: Long? = null): Owner? = synchronized(lock) {
        if (!active || idleLocked(clock()) || clock() < stoppedUntil ||
            (expectedTaskId != null && expectedTaskId != taskId)) return null
        Owner(taskId, lifecycle, true)
    }

    fun beforeTaskOwner(): Owner? {
        val ended = synchronized(lock) {
            val now = clock()
            if (now < stoppedUntil) return null
            if (!active) return Owner(taskId, lifecycle, false)
            expireIdleLocked(now) ?: return null
        }
        val owner = Owner(ended.id, ended.lifecycle, false)
        fire(ended)
        return owner.takeIf(::isCurrent)
    }

    internal fun operatorRetry(owner: Owner, existingOnly: Boolean = false): OperatorWriteRetry {
        val token = Any()
        val observed = mutableMapOf<Pair<String?, String>, Any?>()
        return OperatorWriteRetry(
            alreadyPending = { target, beforeDriver -> synchronized(lock) {
                currentLocked(owner) && uncertainOperatorWrites[target].let { latest ->
                    if (beforeDriver) observed[target] = latest
                    latest != null && latest !== token
                }
            } },
            reserve = { target -> synchronized(lock) {
                val latest = uncertainOperatorWrites[target]
                if (currentLocked(owner) && (if (latest == null) !existingOnly else latest === observed[target])) {
                    uncertainOperatorWrites[target] = token
                }
            } },
            settle = { target -> synchronized(lock) {
                val latest = uncertainOperatorWrites[target]
                if (currentLocked(owner) && latest != null && (latest === token || latest === observed[target])) {
                    uncertainOperatorWrites.remove(target)
                }
            } },
        )
    }

    fun isCurrent(owner: Owner): Boolean = synchronized(lock) { currentLocked(owner) }

    fun runIfCurrent(owner: Owner, action: () -> Unit): Boolean = synchronized(lock) {
        if (!currentLocked(owner)) return false
        action()
        true
    }

    inner class SystemDispatch internal constructor(private val owner: Owner, private val allowed: () -> Boolean) {
        private var startCommitted = false
        private var noticeCommitted = false

        fun commitStart(): Boolean = synchronized(lock) {
            if (startCommitted || paused || !owner.active || !currentLocked(owner) || Thread.currentThread().isInterrupted) return false
            if (!allowed()) return false
            startCommitted = true
            true
        }

        fun commitNotice(): Boolean = synchronized(lock) {
            if (!startCommitted || noticeCommitted || !currentLocked(owner) || Thread.currentThread().isInterrupted) return false
            noticeCommitted = true
            true
        }
    }

    fun systemDispatch(owner: Owner, allowed: () -> Boolean = { true }): SystemDispatch = SystemDispatch(owner, allowed)

    private fun currentLocked(owner: Owner): Boolean =
        owner.taskId == taskId && owner.lifecycle == lifecycle && owner.active == active &&
            clock() >= stoppedUntil && (!active || !idleLocked(clock()))

    fun invalidateOwners() {
        synchronized(lock) { lifecycle++; admissionEpoch++ }
        fire()
    }

    fun cancelPending() {
        synchronized(lock) {
            lifecycle++
            admissionEpoch++
            paused = false
            stoppedUntil = 0L
            stopReason = null
            interrupted = false
            lock.notifyAll()
        }
        fire()
    }

    fun confirmIfCurrent(owner: Owner, pkg: String? = null, waiveTask: Boolean = false, grant: String? = null,
                         packages: Set<String> = emptySet()): Boolean {
        var changed = false
        synchronized(lock) {
            if (!owner.active || !currentLocked(owner)) return false
            if (pkg != null) approved += pkg
            approved += packages
            if (grant != null) grants += grant
            if (waiveTask && !waived) { waived = true; changed = true }
        }
        if (changed) fire()
        return true
    }

    fun hasGrant(pkg: String?, kind: String): Boolean = synchronized(lock) { grantKey(pkg, kind) in grants }

    fun syncVisualScope(owner: Owner, screen: PhoneScreen, scope: VisualScope?): Boolean = synchronized(lock) {
        if (!owner.active || !currentLocked(owner)) return false
        resetVisualLocked()
        val value = scope?.takeIf { it.screen == screen }
        if (visualScopes[screen] != value) visualGrants.remove(screen)
        if (value == null) visualScopes.remove(screen) else visualScopes[screen] = value
        true
    }

    fun hasVisualGrant(owner: Owner, scope: VisualScope): Boolean = synchronized(lock) {
        owner.active && currentLocked(owner) && visualLifecycle == lifecycle &&
            visualScopes[scope.screen] == scope && visualGrants[scope.screen] == scope
    }

    fun confirmVisualIfCurrent(owner: Owner, scope: VisualScope): Boolean = synchronized(lock) {
        if (!owner.active || !currentLocked(owner) || visualLifecycle != lifecycle || visualScopes[scope.screen] != scope) return false
        visualGrants[scope.screen] = scope
        true
    }

    private fun resetVisualLocked() {
        if (visualLifecycle != lifecycle) {
            visualScopes.clear(); visualGrants.clear(); visualLifecycle = lifecycle
        }
    }

    fun stopIfCurrent(owner: Owner, reason: String): Boolean {
        val change = stopForOwner(owner, reason) ?: return false
        publish(change)
        return true
    }

    fun runIfInactive(expectedTaskId: Long, action: () -> Unit): Boolean = synchronized(lock) {
        if (taskId != expectedTaskId || active) return false
        action()
        true
    }

    fun runIfInactive(snapshot: Snapshot, action: () -> Unit): Boolean = synchronized(lock) {
        if (taskId != snapshot.id || lifecycle != snapshot.lifecycle || active) return false
        action()
        true
    }

    fun clearStop() {
        synchronized(lock) {
            lifecycle++
            stoppedUntil = 0L
            stopReason = null
            interrupted = false
        }
        fire()
    }

    fun setPaused(value: Boolean) {
        synchronized(lock) {
            if (paused == value) return
            paused = value
            if (!value && active) lastCallAt = clock()
            lock.notifyAll()
        }
        fire()
    }

    fun setPausedIfCurrent(owner: Owner, value: Boolean): Boolean {
        var changed = false
        synchronized(lock) {
            if (!owner.active || !currentLocked(owner)) return false
            if (paused != value) {
                paused = value
                if (!value) lastCallAt = clock()
                lock.notifyAll()
                changed = true
            }
        }
        if (changed) fire()
        return true
    }

    val isPaused: Boolean get() = synchronized(lock) { paused }

    fun awaitResume(timeoutMs: Long): Boolean {
        val deadline = clock() + timeoutMs
        synchronized(lock) {
            val id = if (active) taskId else 0L
            while (paused) {
                val left = deadline - clock()
                if (left <= 0) return false
                lock.wait(minOf(left, 1000L))
            }
            if (id != 0L && (!active || taskId != id)) return false
            return clock() >= stoppedUntil
        }
    }

    internal fun awaitResumeForCall(timeoutMs: Long): Boolean = try {
        awaitResume(timeoutMs)
    } catch (_: InterruptedException) {
        Thread.currentThread().interrupt()
        false
    }

    internal fun pauseWaitRefusal(owner: Owner, resumed: Boolean, admitted: Boolean = true): Pair<String, String>? =
        synchronized(lock) {
            if (admitted && !Thread.currentThread().isInterrupted && currentLocked(owner)) {
                return if (resumed) null else PAUSE_TIMEOUT_MESSAGE to "paused"
            }
            if (taskId == owner.taskId && lifecycle == owner.lifecycle + 1 && clock() < stoppedUntil) {
                when (stopSource) {
                    StopSource.USER -> return (STOPPED_MESSAGE + "。") to "stopped"
                    StopSource.ENVIRONMENT, StopSource.SCREEN_OFF -> return (ENV_STOPPED_MESSAGE + "。") to "interrupted"
                    null -> Unit
                }
            }
            // l10n:keep agent interruption result
            "原任务或本次调用已失效，本次操作没有继续执行。" to "interrupted"
        }

    val isActive: Boolean get() = synchronized(lock) { active }

    fun isStopped(): Boolean = synchronized(lock) { clock() < stoppedUntil }

    fun isApproved(pkg: String): Boolean = synchronized(lock) { pkg in approved }

    fun approve(pkg: String) = synchronized(lock) {
        approved += pkg
    }

    val isWaived: Boolean get() = synchronized(lock) { waived }

    fun waive() {
        synchronized(lock) {
            if (!active || waived) return
            waived = true
        }
        fire()
    }

    fun firstNotice(kind: String): Boolean = synchronized(lock) { notified.add(kind) }

    fun setApp(label: String?) {
        synchronized(lock) {
            if (label == null || app == label) return
            app = label
        }
        fire()
    }

    fun setAppIfCurrent(owner: Owner, label: String?): Boolean {
        var changed = false
        synchronized(lock) {
            if (!owner.active || !currentLocked(owner)) return false
            if (label != null && app != label) { app = label; changed = true }
        }
        if (changed) fire()
        return true
    }

    fun interject(text: String) {
        val t = text.trim()
        if (t.isEmpty()) return
        synchronized(lock) {
            interjections += t
            while (interjections.size > 5) interjections.removeAt(0)
        }
    }

    fun interjectIfCurrent(owner: Owner, text: String): Boolean {
        val value = text.trim()
        if (value.isEmpty()) return false
        synchronized(lock) {
            if (!owner.active || !currentLocked(owner)) return false
            interjections += value
            while (interjections.size > 5) interjections.removeAt(0)
        }
        return true
    }

    fun drainInterjections(): List<String> = synchronized(lock) {
        val out = interjections.toList()
        interjections.clear()
        out
    }

    fun snapshot(): Snapshot = synchronized(lock) { snapshotLocked(clock()) }

    private fun snapshotLocked(now: Long): Snapshot {
        val idle = idleLocked(now)
        val stopped = now < stoppedUntil
        if (!stopped) interrupted = false
        return Snapshot(taskId, active && !idle, if (active && !idle) app else null, paused, stopped, stopReason,
            active && !idle && waived, lifecycle, interrupted, if (stopped) stopSource else null)
    }

    private fun idleLocked(now: Long): Boolean = active && !paused && inFlight == 0 && now - lastCallAt > idleMs

    private fun endLocked() {
        lifecycle++
        active = false
        approved.clear()
        grants.clear()
        uncertainOperatorWrites.clear()
        visualScopes.clear(); visualGrants.clear(); visualLifecycle = lifecycle
        waived = false
        notified.clear()
        interjections.clear()
        app = null
        paused = false
    }

    private fun fire(s: Snapshot = snapshot()) {
        for (l in listeners) {
            try {
                l(s)
            } catch (_: Exception) {
            }
        }
    }

    companion object {
        // l10n:keep agent stop protocol
        const val STOPPED_MESSAGE = "你停止了本轮手机操作，本轮不再执行手机动作；下一轮会恢复，届时会重新向你确认"

        // l10n:keep agent cancel protocol
        const val CANCELLED_MESSAGE = "这一条手机动作已取消，没有执行；本轮其他手机操作不受影响"

        // l10n:keep agent environment-stop protocol
        const val ENV_STOPPED_MESSAGE = "手机操控被系统中断（熄屏或无障碍断开），本轮不再执行手机动作；恢复后下一轮会重新向你确认"

        // l10n:keep agent pause timeout protocol
        const val PAUSE_TIMEOUT_MESSAGE = "本次手机操作等待恢复已满 10 分钟，没有继续执行。请告诉用户，恢复后可以继续。"

        // l10n:keep agent run-end protocol
        const val RUN_ENDED_MESSAGE = "本轮已结束，这条手机动作没有执行；下一轮会恢复，届时会重新向你确认"

        // l10n:keep agent no-gate protocol
        const val NO_CONFIRM_MESSAGE = "这一条需要你确认，但现在无法弹出确认界面，没有执行；本轮其他手机操作不受影响。请允许 DSH 发通知，或开启无障碍"

        fun grantKey(pkg: String?, kind: String): String = (pkg ?: "") + "\u0000" + kind
    }
}

class ActionLog(private val capacity: Int = 300, private val clock: () -> Long = System::currentTimeMillis) {
    data class Entry(val time: Long, val tool: String, val app: String?, val summary: String, val decision: String)

    private val entries = ArrayDeque<Entry>()

    fun add(tool: String, app: String?, summary: String, decision: String) = synchronized(entries) {
        entries.addLast(Entry(clock(), tool, app, summary, decision))
        while (entries.size > capacity) entries.removeFirst()
    }

    fun toMaps(limit: Int): List<Map<String, Any?>> = synchronized(entries) {
        entries.reversed().take(limit.coerceIn(0, capacity)).map {
            linkedMapOf("time" to it.time, "tool" to it.tool, "app" to it.app, "summary" to it.summary, "decision" to it.decision)
        }
    }

    fun last(): Entry? = synchronized(entries) { entries.lastOrNull() }
}
