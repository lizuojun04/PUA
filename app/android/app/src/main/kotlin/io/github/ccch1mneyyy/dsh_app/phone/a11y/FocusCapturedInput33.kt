package io.github.ccch1mneyyy.dsh_app.phone.a11y

import android.accessibilityservice.InputMethod
import android.annotation.TargetApi
import android.os.Looper
import android.os.SystemClock
import java.util.concurrent.atomic.AtomicBoolean

@TargetApi(33)
internal class FocusCapturedInput33 internal constructor(
    private val connection: InputMethod.AccessibilityInputConnection,
    private val observation: FocusInputObservation,
    private val adapter: Any,
    val snapshot: FocusInputObservation.Snapshot,
) {
    private val dispatched = AtomicBoolean(false)
    val attempted: Boolean get() = dispatched.get()

    fun currentBeforeDispatch(): Boolean = !attempted && observation.isCurrent(snapshot)
    fun sameEditor(): Boolean = observation.isEditorCurrent(adapter, snapshot)

    fun readBounded(deadlineUptimeMs: Long): FocusReadback.Sample? {
        check(Looper.myLooper() != Looper.getMainLooper())
        val afterAttempt = attempted
        fun current() = if (afterAttempt) sameEditor() else currentBeforeDispatch()
        if (Thread.currentThread().isInterrupted || SystemClock.uptimeMillis() >= deadlineUptimeMs || !current()) return null
        val knownSelection = observation.snapshot() ?: return null
        if (knownSelection.selectionStart >= 0 && knownSelection.selectionEnd >= 0 &&
            kotlin.math.abs(knownSelection.selectionEnd.toLong() - knownSelection.selectionStart) > 4096L) return null
        val result = connection.getSurroundingText(1024, 1024, 0) ?: return null
        if (Thread.currentThread().isInterrupted || SystemClock.uptimeMillis() >= deadlineUptimeMs || !current()) return null
        val text = result.text
        if (text.length > 4096) return null
        return FocusReadback.Sample(text.toString(), result.selectionStart, result.selectionEnd, result.offset)
    }

    fun commitOnce(text: String) {
        check(Looper.myLooper() != Looper.getMainLooper())
        check(!Thread.currentThread().isInterrupted && currentBeforeDispatch())
        check(dispatched.compareAndSet(false, true))
        connection.commitText(text, 1, null)
    }
}
