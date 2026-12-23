package io.github.ccch1mneyyy.dsh_app.phone.a11y

import io.github.ccch1mneyyy.dsh_app.pet.Dock
import io.github.ccch1mneyyy.dsh_app.pet.EdgeSnap
import io.github.ccch1mneyyy.dsh_app.pet.SafeArea
import io.github.ccch1mneyyy.dsh_app.pet.Side
import io.github.ccch1mneyyy.dsh_app.pet.WindowPos
import kotlin.math.abs
import kotlin.math.ceil
import kotlin.math.roundToInt


internal data class StatusLine(
    val text: String,
    val waived: Boolean,
    val acting: Boolean,
)

internal class StatusLines(waivedFormat: String, actingFormat: String) {
    private val waived = prefixOf(waivedFormat)
    private val acting = prefixOf(actingFormat)

    fun parse(raw: String): StatusLine {
        val whole = raw.trim()
        var t = whole
        var isWaived = false
        if (waived != null && t.startsWith(waived)) {
            isWaived = true
            t = t.substring(waived.length).trim()
        }
        var isActing = false
        if (acting != null && t.startsWith(acting)) {
            isActing = true
            t = t.substring(acting.length).trim()
        }
        return StatusLine(t.ifEmpty { whole }, isWaived, isActing)
    }

    companion object {
        fun prefixOf(format: String): String? {
            for (arg in ARGS) if (format.endsWith(arg)) return format.dropLast(arg.length).takeIf { it.isNotBlank() }
            return null
        }

        private val ARGS = listOf("%1\$s", "%s")
    }
}

internal class StepHistory(private val capacity: Int = CAPACITY) {
    private val steps = ArrayDeque<String>()

    var count = 0
        private set

    fun add(line: StatusLine) {
        if (!line.acting || steps.lastOrNull() == line.text) return
        count++
        steps.addLast(line.text)
        while (steps.size > capacity + 1) steps.removeFirst()
    }

    fun before(current: StatusLine?, limit: Int): List<String> {
        val list = steps.toMutableList()
        if (current != null && current.acting && list.lastOrNull() == current.text) list.removeAt(list.lastIndex)
        return list.asReversed().take(limit.coerceAtLeast(0))
    }

    fun clear() {
        steps.clear()
        count = 0
    }

    companion object {
        const val CAPACITY = 5
    }
}

internal enum class Slot { MARK, LINE, PAUSE, BACK }

internal object CapsuleMetrics {
    const val HEIGHT_DP = 48
    const val RADIUS_DP = 24

    const val KEY_DP = 48

    const val DISC_DP = 36
    const val KEY_GAP_DP = 4

    const val LOCK_DP = 14
    const val LOCK_GAP_DP = 6

    const val CHEVRON_DP = 14
    const val CHEVRON_GAP_DP = 6
    const val LINE_END_DP = 6

    const val STOPPED_END_DP = 20

    const val MIN_DP = 120
    const val MAX_DP = 400
    const val STEP_DP = 8

    const val EDGE_DP = 12

    fun slots(stopped: Boolean): List<Slot> =
        if (stopped) listOf(Slot.MARK, Slot.LINE) else listOf(Slot.MARK, Slot.LINE, Slot.PAUSE, Slot.BACK)

    fun contentDp(textDp: Float, lock: Boolean, stopped: Boolean, chevron: Boolean = !stopped): Float {
        var w = KEY_DP + textDp
        if (lock) w += LOCK_DP + LOCK_GAP_DP
        if (chevron) w += CHEVRON_GAP_DP + CHEVRON_DP
        w += if (stopped) STOPPED_END_DP.toFloat() else (LINE_END_DP + KEY_DP + KEY_GAP_DP + KEY_DP).toFloat()
        return w
    }

    fun maxPx(screenW: Int, density: Float): Int =
        minOf(screenW - (2 * EDGE_DP * density).roundToInt(), (MAX_DP * density).roundToInt()).coerceAtLeast((MIN_DP * density).roundToInt())

    fun widthPx(contentPx: Float, screenW: Int, density: Float): Int {
        val step = STEP_DP * density
        val stepped = (ceil(contentPx / step) * step).roundToInt()
        return stepped.coerceIn((MIN_DP * density).roundToInt(), maxPx(screenW, density))
    }

    fun steps(screenHeightDp: Float): Int = when {
        screenHeightDp < 560f -> 1
        screenHeightDp < 720f -> 3
        else -> StepHistory.CAPACITY
    }
}

internal class CapsuleWidth(private val slack: Int, private val shrinkAfterMs: Long = SHRINK_AFTER_MS) {
    var width = 0
        private set

    private var narrower = 0
    private var since: Long? = null

    val shrinkAt: Long? get() = since?.let { it + shrinkAfterMs }

    fun offer(wanted: Int, now: Long): Boolean {
        if (width == 0 || wanted >= width) {
            since = null
            if (wanted == width) return false
            width = wanted
            return true
        }
        if (width - wanted <= slack) {
            since = null
            return false
        }
        val start = since
        if (start == null) {
            since = now
            narrower = wanted
            return false
        }
        narrower = maxOf(narrower, wanted)
        if (now - start < shrinkAfterMs) return false
        since = null
        width = narrower
        return true
    }

    fun force(wanted: Int): Boolean {
        since = null
        if (width == wanted) return false
        width = wanted
        return true
    }

    fun reset() {
        width = 0
        since = null
    }

    companion object {
        const val SHRINK_AFTER_MS = 1_200L
    }
}

internal class HoldToStop(val armMs: Long = ARM_MS, val fillMs: Long = FILL_MS) {
    enum class State { IDLE, PRESSED, FILLING, FIRED, DRAGGING }

    enum class Release { TAP, CANCELLED, DRAG, STOP, STOPPED, NONE }

    var state = State.IDLE
        private set

    private var downAt = 0L

    fun down(now: Long) {
        state = State.PRESSED
        downAt = now
    }

    fun moved() {
        if (state == State.PRESSED || state == State.FILLING) state = State.DRAGGING
    }

    fun tick(now: Long): Boolean {
        if (state != State.PRESSED && state != State.FILLING) return false
        val held = now - downAt
        if (held >= armMs + fillMs) {
            state = State.FIRED
            return true
        }
        if (held >= armMs) state = State.FILLING
        return false
    }

    fun progress(now: Long): Float = when (state) {
        State.PRESSED, State.FILLING -> ((now - downAt - armMs).toFloat() / fillMs).coerceIn(0f, 1f)
        State.FIRED -> 1f
        else -> 0f
    }

    fun nextAt(): Long? = when (state) {
        State.PRESSED -> downAt + armMs
        State.FILLING -> downAt + armMs + fillMs
        else -> null
    }

    fun up(now: Long): Release {
        val closedNow = tick(now)
        val r = when (state) {
            State.PRESSED -> Release.TAP
            State.FILLING -> Release.CANCELLED
            State.DRAGGING -> Release.DRAG
            State.FIRED -> if (closedNow) Release.STOP else Release.STOPPED
            State.IDLE -> Release.NONE
        }
        state = State.IDLE
        return r
    }

    fun cancel() {
        state = State.IDLE
    }

    companion object {
        const val ARM_MS = 300L

        const val FILL_MS = 700L
    }
}

internal enum class CapsuleAnchor { LEFT, CENTRE, RIGHT }

internal data class CapsuleSpot(val anchor: CapsuleAnchor = CapsuleAnchor.CENTRE, val fraction: Float = CapsulePlacement.TOP)

internal object CapsulePlacement {
    const val TOP = 0f

    const val CENTRE = 0.72f
    const val GAP_DP = 12
    const val EDGE_DP = CapsuleMetrics.EDGE_DP

    const val FOLD_OUT_DP = 32

    fun centreY(area: SafeArea, headerH: Int, gap: Int, obstacleTop: Int? = null, fraction: Float = CENTRE, cardH: Int = 0): Int {
        val top = area.top
        val bottom = area.screenH - area.bottom
        var base = top + ((bottom - top) * fraction).roundToInt()
        if (cardH > 0) base = maxOf(base, top + gap + cardH - headerH / 2)
        val limit = minOf(bottom, obstacleTop ?: bottom) - gap - headerH / 2
        val floor = top + gap + headerH / 2
        return maxOf(floor, minOf(base, limit))
    }

    fun clampCentre(area: SafeArea, centreY: Int, headerH: Int, gap: Int): Int =
        centreY.coerceIn(area.top + gap + headerH / 2, maxOf(area.top + gap + headerH / 2, area.screenH - area.bottom - gap - headerH / 2))

    fun fractionFor(area: SafeArea, centreY: Int, headerH: Int, gap: Int): Float {
        val h = area.screenH - area.bottom - area.top
        if (h <= 0) return TOP
        return (clampCentre(area, centreY, headerH, gap) - area.top).toFloat() / h
    }

    fun opensDown(area: SafeArea, centreY: Int): Boolean = centreY * 2 < area.top + (area.screenH - area.bottom)

    fun cardRoomBelow(area: SafeArea, centreY: Int, headerH: Int, gap: Int, obstacleTop: Int? = null): Int =
        minOf(area.screenH - area.bottom, obstacleTop ?: Int.MAX_VALUE) - gap - (centreY - headerH / 2)

    fun liftForCard(area: SafeArea, centreY: Int, headerH: Int, gap: Int, obstacleTop: Int?, cardH: Int): Int {
        if (obstacleTop == null || cardH <= 0) return centreY
        val floor = area.top + gap + headerH / 2
        return maxOf(floor, minOf(centreY, obstacleTop - gap - cardH + headerH / 2))
    }

    fun windowTopY(centreY: Int, headerH: Int, padTop: Int) = centreY - headerH / 2 - padTop

    fun roomW(area: SafeArea): Int = area.screenW - area.left - area.right

    fun capsuleLeft(anchor: CapsuleAnchor, area: SafeArea, capW: Int, edge: Int): Int = when (anchor) {
        CapsuleAnchor.LEFT -> area.left + edge
        CapsuleAnchor.CENTRE -> (area.screenW - capW) / 2
        CapsuleAnchor.RIGHT -> area.screenW - area.right - edge - capW
    }

    fun leftIn(anchor: CapsuleAnchor, extentW: Int, capW: Int): Int = when (anchor) {
        CapsuleAnchor.LEFT -> 0
        CapsuleAnchor.CENTRE -> (extentW - capW) / 2
        CapsuleAnchor.RIGHT -> extentW - capW
    }

    fun windowX(capLeft: Int, padX: Int, leftInSurface: Int) = capLeft - padX - leftInSurface

    fun anchorFor(capLeft: Int, capW: Int, area: SafeArea, edge: Int, velocityX: Float): CapsuleAnchor {
        if (abs(velocityX) >= EdgeSnap.FLING_PX_PER_S) return if (velocityX < 0) CapsuleAnchor.LEFT else CapsuleAnchor.RIGHT
        return CapsuleAnchor.entries.minBy { abs(capsuleLeft(it, area, capW, edge) - capLeft) }
    }

    fun foldSide(capLeft: Int, capW: Int, screenW: Int, out: Int, velocityX: Float): Side? {
        val pastLeft = -capLeft
        val pastRight = capLeft + capW - screenW
        return when {
            pastLeft >= out || (pastLeft > 0 && velocityX <= -EdgeSnap.FLING_PX_PER_S) -> Side.LEFT
            pastRight >= out || (pastRight > 0 && velocityX >= EdgeSnap.FLING_PX_PER_S) -> Side.RIGHT
            else -> null
        }
    }

    fun cardRoom(area: SafeArea, centreY: Int, headerH: Int, gap: Int): Int = centreY + headerH / 2 - (area.top + gap)

    fun bodyHeight(natural: Int, maxCard: Int, headerPart: Int): Int = minOf(natural, (maxCard - headerPart).coerceAtLeast(0))

    fun windowY(screenH: Int, centreY: Int, headerH: Int, padBottom: Int) = screenH - (centreY + headerH / 2) - padBottom

    fun windowTop(screenH: Int, y: Int, windowH: Int) = screenH - y - windowH
}

internal object BallGeometry {
    fun margin(edge: Int, pad: Int) = edge - pad

    fun dockLevel(area: SafeArea, size: Int, margin: Int, centreY: Int, side: Side = Side.RIGHT): Dock {
        val lo = EdgeSnap.minY(area, margin)
        val hi = EdgeSnap.maxY(area, size, margin)
        val f = if (hi <= lo) 0f else ((centreY - size / 2 - lo).toFloat() / (hi - lo)).coerceIn(0f, 1f)
        return Dock(side, f)
    }

    fun tucked(pos: WindowPos, side: Side, area: SafeArea, pad: Int, ball: Int): WindowPos =
        WindowPos(if (side == Side.LEFT) area.left - ball / 2 - pad else area.screenW - area.right - ball / 2 - pad, pos.y)

    fun above(pos: WindowPos, size: Int, limit: Int?, minY: Int): WindowPos =
        if (limit == null || pos.y + size <= limit) pos else WindowPos(pos.x, maxOf(minY, limit - size))

    fun circleLeft(left: Int, right: Int, ball: Int, side: Side?) = when (side) {
        Side.RIGHT -> right - ball
        Side.LEFT -> left
        null -> (left + right - ball) / 2
    }

    fun topCentre(area: SafeArea, size: Int, centreY: Int) = WindowPos((area.screenW - size) / 2, centreY - size / 2)

    fun nearTopCentre(cx: Int, cy: Int, area: SafeArea, ball: Int): Boolean =
        cy < area.top + 2 * ball && abs(cx - area.screenW / 2) < area.screenW / 6

    fun ballOver(windowX: Int, windowY: Int, padX: Int, padTop: Int, circleLeft: Int, circleTop: Int, pad: Int) =
        WindowPos(windowX + padX + circleLeft - pad, windowY + padTop + circleTop - pad)
}

internal object CardMetrics {
    const val CONFIRM_DP = 472
    const val HANDOFF_DP = 492

    fun windowWidthPx(displayW: Int, density: Float, capDp: Int): Int =
        minOf(displayW - (CapsuleMetrics.EDGE_DP * density).roundToInt(), (capDp * density).roundToInt())
}

internal object Elapsed {
    fun format(ms: Long): String {
        val total = (ms.coerceAtLeast(0) / 1000)
        val h = total / 3600
        val m = total / 60 % 60
        val sec = total % 60
        return if (h > 0) "%d:%02d:%02d".format(h, m, sec) else "%d:%02d".format(m, sec)
    }

    const val WIDEST = "00:00"
}

internal object ScreenWindow {
    const val SMALL_DP = 116
    const val LARGE_DP = 176

    const val FRAME_DP = 5
    const val FOOTER_DP = 64
    const val RADIUS_DP = 22
    const val VIEW_RADIUS_DP = 17

    const val CENTRE = 0.4f

    const val DEFAULT_ASPECT = 20f / 9f

    fun viewHeight(widthPx: Int, aspect: Float, maxPx: Int): Int {
        val a = if (aspect.isFinite() && aspect > 0.5f && aspect < 4f) aspect else DEFAULT_ASPECT
        return (widthPx * a).roundToInt().coerceAtMost(maxPx).coerceAtLeast(widthPx / 2)
    }

    fun left(side: Side, area: SafeArea, windowW: Int, edge: Int): Int =
        if (side == Side.LEFT) area.left + edge else area.screenW - area.right - edge - windowW

    fun top(fraction: Float, area: SafeArea, windowH: Int, gap: Int): Int {
        val lo = area.top + gap
        val hi = area.screenH - area.bottom - gap - windowH
        val centre = area.top + (area.screenH - area.top - area.bottom) * fraction
        return (centre - windowH / 2f).roundToInt().coerceIn(lo, maxOf(lo, hi))
    }

    fun fractionFor(top: Int, area: SafeArea, windowH: Int): Float {
        val room = (area.screenH - area.top - area.bottom).coerceAtLeast(1)
        return ((top + windowH / 2f - area.top) / room).coerceIn(0f, 1f)
    }

    fun sideFor(left: Int, windowW: Int, screenW: Int, velocityX: Float): Side = when {
        velocityX > FLING -> Side.RIGHT
        velocityX < -FLING -> Side.LEFT
        left + windowW / 2 < screenW / 2 -> Side.LEFT
        else -> Side.RIGHT
    }

    private const val FLING = 1200f
}
