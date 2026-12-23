package io.github.ccch1mneyyy.dsh_app.phone

import java.util.concurrent.CountDownLatch
import java.util.concurrent.Callable
import java.util.concurrent.CancellationException
import java.util.concurrent.ExecutionException
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.Future
import java.util.concurrent.TimeUnit
import java.util.concurrent.TimeoutException
import java.util.concurrent.atomic.AtomicLong

class SerialWorker internal constructor(
    private val name: String,
    private val clock: () -> Long,
    private val awaitFinished: (CountDownLatch) -> Boolean,
) {
    constructor(name: String) : this(name, ::now, { it.await(1000, TimeUnit.MILLISECONDS) })

    class Scope internal constructor(private val clock: () -> Long = ::now) {
        internal val waited = AtomicLong()
        @Volatile internal var waitingSince = 0L

        fun <T> userWait(block: () -> T): T {
            val start = clock()
            waitingSince = start
            try {
                return block()
            } finally {
                waited.addAndGet(clock() - start)
                waitingSince = 0L
            }
        }

        internal fun charged(startedAt: Long, at: Long): Long {
            val since = waitingSince
            return at - startedAt - waited.get() - (if (since > 0) at - since else 0)
        }
    }

    sealed interface Outcome<out T> {
        class Done<T>(val value: T) : Outcome<T>
        class Failed(val error: Throwable) : Outcome<Nothing>
        class TimedOut(val queued: Boolean) : Outcome<Nothing>
        object Interrupted : Outcome<Nothing>
    }

    private enum class AdmissionState { QUEUED, RUNNING, CANCELLED }

    private val generation = AtomicLong()
    @Volatile private var executor: ExecutorService = newExecutor()
    private val current = java.util.concurrent.atomic.AtomicReference<Thread?>(null)
    private val retirementLock = Any()
    private var currentOwner: Any? = null
    private val ownerBodies = java.util.IdentityHashMap<Any, Int>()
    private val drainWaiters = java.util.IdentityHashMap<Any, MutableList<() -> Unit>>()
    private var retirementEpoch = 0L

    private fun newExecutor(): ExecutorService {
        val gen = generation.incrementAndGet()
        return Executors.newSingleThreadExecutor { r -> Thread(r, "$name-$gen").apply { isDaemon = true } }
    }

    fun <T> run(budgetMs: Long, maxTotalMs: Long, owner: Any? = null,
                callerDeadlineReached: () -> Boolean = { false }, job: (Scope) -> T): Outcome<T> {
        fun callerInterruption(queued: Boolean = false): Outcome<Nothing> =
            if (callerDeadlineReached()) Outcome.TimedOut(queued = queued) else Outcome.Interrupted
        val admittedEpoch = synchronized(retirementLock) { retirementEpoch }
        val scope = Scope(clock)
        val submitted = clock()
        var admission = AdmissionState.QUEUED
        var startedAt = 0L
        val finished = CountDownLatch(1)
        val exec = executor
        val future: Future<T> = try {
            exec.submit(Callable {
                val startTime = clock()
                val self = Thread.currentThread()
                var registered = false
                try {
                    synchronized(retirementLock) {
                        if (admission != AdmissionState.QUEUED || admittedEpoch != retirementEpoch || self.isInterrupted) {
                            admission = AdmissionState.CANCELLED
                            throw InterruptedException()
                        }
                        admission = AdmissionState.RUNNING
                        startedAt = startTime
                        current.set(self)
                        currentOwner = owner
                        if (owner != null) { ownerBodies[owner] = (ownerBodies[owner] ?: 0) + 1; registered = true }
                    }
                    job(scope)
                } finally {
                    val drained = synchronized(retirementLock) {
                        if (current.compareAndSet(self, null)) currentOwner = null
                        Thread.interrupted()
                        finished.countDown()
                        if (registered && owner != null) {
                            val remaining = checkNotNull(ownerBodies[owner]) - 1
                            if (remaining == 0) { ownerBodies.remove(owner); drainWaiters.remove(owner)?.toList().orEmpty() }
                            else { ownerBodies[owner] = remaining; emptyList() }
                        } else emptyList()
                    }
                    drained.forEach { runCatching(it) }
                }
            })
        } catch (e: java.util.concurrent.RejectedExecutionException) {
            return Outcome.Failed(e)
        }
        while (true) {
            try {
                val value = future.get(POLL_MS, TimeUnit.MILLISECONDS)
                return synchronized(retirementLock) {
                    if (admittedEpoch != retirementEpoch) Outcome.Interrupted else Outcome.Done(value)
                }
            } catch (_: TimeoutException) {
                val t = clock()
                val state = synchronized(retirementLock) { admission to startedAt }
                if (state.first != AdmissionState.RUNNING) {
                    if (t - submitted > maxTotalMs) {
                        val cancelledBeforeStart = synchronized(retirementLock) {
                            if (admission != AdmissionState.QUEUED) false
                            else { admission = AdmissionState.CANCELLED; true }
                        }
                        if (cancelledBeforeStart) {
                            val interrupted = if (Thread.currentThread().isInterrupted) callerInterruption(queued = true) else null
                            future.cancel(false)
                            return interrupted ?: Outcome.TimedOut(queued = true)
                        }
                    }
                    continue
                }
                if (scope.charged(state.second, t) > budgetMs || t - submitted > maxTotalMs) {
                    future.cancel(true)
                    val interrupted = abandonIfStuck(exec, finished) { callerInterruption() }
                    return interrupted ?: if (Thread.currentThread().isInterrupted) callerInterruption() else Outcome.TimedOut(queued = false)
                }
            } catch (e: ExecutionException) {
                val cause = e.cause ?: e
                return if (cause is InterruptedException) Outcome.Interrupted else Outcome.Failed(cause)
            } catch (_: CancellationException) {
                return if (synchronized(retirementLock) { admission != AdmissionState.RUNNING }) Outcome.TimedOut(queued = true) else Outcome.Interrupted
            } catch (e: InterruptedException) {
                val interrupted = callerInterruption()
                future.cancel(true)
                Thread.currentThread().interrupt()
                return interrupted
            }
        }
    }

    fun retire() = synchronized(retirementLock) {
        retirementEpoch++
        interruptCurrent()
    }

    fun interruptCurrent(owner: Any? = null) = synchronized(retirementLock) {
        if (owner == null || currentOwner === owner) current.get()?.interrupt()
    }

    fun afterDrained(owner: Any, action: () -> Unit) {
        val ready = synchronized(retirementLock) {
            if ((ownerBodies[owner] ?: 0) == 0) true
            else { drainWaiters.getOrPut(owner) { mutableListOf() }.add(action); false }
        }
        if (ready) action()
    }

    fun shutdown() {
        shutdown(executor)
    }

    private fun shutdown(exec: ExecutorService) {
        for (task in exec.shutdownNow()) {
            (task as Future<*>).cancel(false)
        }
    }

    private fun abandonIfStuck(exec: ExecutorService, finished: CountDownLatch,
                               callerInterruption: () -> Outcome<Nothing>): Outcome<Nothing>? {
        if (finished.count == 0L) return null
        val interrupted = try {
            if (awaitFinished(finished)) return null
            null
        } catch (_: InterruptedException) {
            val outcome = callerInterruption()
            Thread.currentThread().interrupt()
            outcome
        }
        synchronized(retirementLock) {
            if (finished.count != 0L && executor === exec) {
                current.set(null)
                currentOwner = null
                executor = newExecutor()
                shutdown(exec)
            }
        }
        return interrupted
    }

    companion object {
        private const val POLL_MS = 50L
        internal fun now(): Long = System.nanoTime() / 1_000_000
    }
}
