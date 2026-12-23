package io.github.ccch1mneyyy.dsh_app.phone.a11y

import java.util.EnumSet

class FoldClock(val dimMs: Long = DIM_MS, val foldMs: Long = FOLD_MS, val cardMs: Long = CARD_MS) {
    enum class Form { BALL, CAPSULE, CARD }

    enum class Hold { CONFIRM, HANDOFF, EDITING, STOPPED }

    enum class Tick { NONE, DIM, FOLD, COLLAPSE }

    var autoFold = false
        private set

    var running = false
        private set

    var form = Form.CAPSULE
        private set

    val folded: Boolean get() = form == Form.BALL

    val expanded: Boolean get() = form == Form.CARD

    var byHand = false
        private set

    var dimmed = false
        private set

    var dimAt: Long? = null
        private set

    var foldAt: Long? = null
        private set

    var collapseAt: Long? = null
        private set

    val nextAt: Long? get() = listOfNotNull(dimAt, foldAt, collapseAt).minOrNull()

    private val holds: EnumSet<Hold> = EnumSet.noneOf(Hold::class.java)

    val held: Boolean get() = holds.isNotEmpty()

    fun isHeld(hold: Hold): Boolean = hold in holds

    fun start(now: Long) {
        if (running) return
        running = true
        form = Form.CAPSULE
        byHand = false
        dimmed = false
        arm(now)
    }

    fun touch(now: Long): Boolean {
        if (!running) return false
        val was = dimmed
        dimmed = false
        arm(now)
        return was
    }

    fun expand(now: Long): Boolean {
        if (!running || form != Form.CAPSULE || holds.any { it in COLLAPSING }) return false
        form = Form.CARD
        dimmed = false
        arm(now)
        return true
    }

    fun collapse(now: Long): Boolean {
        if (!running || form != Form.CARD || Hold.EDITING in holds) return false
        form = Form.CAPSULE
        arm(now)
        return true
    }

    fun hold(hold: Hold, @Suppress("UNUSED_PARAMETER") now: Long): Boolean {
        holds += hold
        dimmed = false
        dimAt = null
        foldAt = null
        collapseAt = null
        if (!running) return false
        if (form == Form.CARD && hold in COLLAPSING) {
            form = Form.CAPSULE
            return true
        }
        if (form == Form.BALL && !byHand && hold in OPENING) {
            form = Form.CAPSULE
            return true
        }
        return false
    }

    fun release(hold: Hold, now: Long) {
        if (!holds.remove(hold)) return
        arm(now)
    }

    fun foldByHand(now: Long): Boolean {
        if (!running || form == Form.BALL || Hold.STOPPED in holds) return false
        form = Form.BALL
        byHand = true
        dimmed = false
        arm(now)
        return true
    }

    fun unfold(now: Long): Boolean {
        if (!running || form != Form.BALL) return false
        form = Form.CAPSULE
        byHand = false
        dimmed = false
        arm(now)
        return true
    }

    fun setAutoFold(on: Boolean, now: Long) {
        if (autoFold == on) return
        autoFold = on
        arm(now)
    }

    fun tick(now: Long): Tick {
        if (!running || held) return Tick.NONE
        collapseAt?.let { at ->
            if (now >= at && form == Form.CARD) {
                form = Form.CAPSULE
                arm(now)
                return Tick.COLLAPSE
            }
        }
        foldAt?.let { at ->
            if (now >= at && form == Form.CAPSULE) {
                form = Form.BALL
                byHand = false
                dimmed = false
                arm(now)
                return Tick.FOLD
            }
        }
        dimAt?.let { at ->
            if (now >= at && form != Form.CARD && !dimmed) {
                dimmed = true
                dimAt = null
                return Tick.DIM
            }
        }
        return Tick.NONE
    }

    fun reset() {
        running = false
        form = Form.CAPSULE
        byHand = false
        dimmed = false
        dimAt = null
        foldAt = null
        collapseAt = null
    }

    private fun arm(now: Long) {
        dimAt = null
        foldAt = null
        collapseAt = null
        if (!running || held) return
        when (form) {
            Form.CARD -> if (autoFold) collapseAt = now + cardMs
            Form.CAPSULE -> if (autoFold) foldAt = now + foldMs else if (!dimmed) dimAt = now + dimMs
            Form.BALL -> if (!dimmed) dimAt = now + dimMs
        }
    }

    companion object {
        const val DIM_MS = 3_000L

        const val FOLD_MS = 3_500L

        const val CARD_MS = 8_000L

        val OPENING: Set<Hold> = EnumSet.of(Hold.CONFIRM, Hold.HANDOFF, Hold.EDITING)

        val COLLAPSING: Set<Hold> = EnumSet.of(Hold.CONFIRM, Hold.HANDOFF, Hold.STOPPED)
    }
}
