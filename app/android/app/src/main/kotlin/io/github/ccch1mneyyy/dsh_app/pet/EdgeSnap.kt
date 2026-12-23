package io.github.ccch1mneyyy.dsh_app.pet

import kotlin.math.abs
import kotlin.math.roundToInt

data class SafeArea(
    val screenW: Int,
    val screenH: Int,
    val left: Int,
    val top: Int,
    val right: Int,
    val bottom: Int,
)

enum class Side { LEFT, RIGHT }

data class Dock(val side: Side, val yFraction: Float) {
    companion object {
        val DEFAULT = Dock(Side.RIGHT, 0.62f)
    }
}

data class WindowPos(val x: Int, val y: Int)

data class ScreenRect(val left: Int, val top: Int, val right: Int, val bottom: Int) {
    val width: Int get() = right - left
    val height: Int get() = bottom - top
    val centerX: Int get() = (left + right) / 2
    val centerY: Int get() = (top + bottom) / 2

    fun intersects(o: ScreenRect) = left < o.right && o.left < right && top < o.bottom && o.top < bottom
}

enum class Tail { DOWN, UP, LEFT, RIGHT }

data class BubblePlacement(val pos: WindowPos, val w: Int, val h: Int, val tailAt: Int, val tail: Tail) {
    val rect: ScreenRect get() = ScreenRect(pos.x, pos.y, pos.x + w, pos.y + h)
}

object EdgeSnap {
    const val FLING_PX_PER_S = 1200f

    fun minX(area: SafeArea, margin: Int) = area.left + margin
    fun maxX(area: SafeArea, w: Int, margin: Int) = maxOf(minX(area, margin), area.screenW - area.right - margin - w)
    fun minY(area: SafeArea, margin: Int) = area.top + margin
    fun maxY(area: SafeArea, h: Int, margin: Int) = maxOf(minY(area, margin), area.screenH - area.bottom - margin - h)

    fun sideFor(x: Int, w: Int, area: SafeArea, velocityX: Float): Side {
        if (abs(velocityX) >= FLING_PX_PER_S) return if (velocityX < 0) Side.LEFT else Side.RIGHT
        val center = x + w / 2f
        return if (center < area.screenW / 2f) Side.LEFT else Side.RIGHT
    }

    fun dockFor(x: Int, y: Int, w: Int, h: Int, area: SafeArea, margin: Int, velocityX: Float = 0f): Dock {
        val side = sideFor(x, w, area, velocityX)
        val lo = minY(area, margin)
        val hi = maxY(area, h, margin)
        val f = if (hi <= lo) 0f else ((y - lo).toFloat() / (hi - lo)).coerceIn(0f, 1f)
        return Dock(side, f)
    }

    fun position(dock: Dock, w: Int, h: Int, area: SafeArea, margin: Int): WindowPos {
        val x = if (dock.side == Side.LEFT) minX(area, margin) else maxX(area, w, margin)
        val lo = minY(area, margin)
        val hi = maxY(area, h, margin)
        val y = lo + ((hi - lo) * dock.yFraction.coerceIn(0f, 1f)).roundToInt()
        return WindowPos(x, y)
    }

    fun hug(dock: Dock, w: Int, h: Int, area: SafeArea, margin: Int, inset: Int, tucked: Boolean): WindowPos {
        val inner = area.left
        val outer = area.screenW - area.right
        val x = when {
            tucked && dock.side == Side.LEFT -> inner - w / 2
            tucked -> outer - (w - w / 2)
            dock.side == Side.LEFT -> inner + inset
            else -> outer - inset - w
        }
        return WindowPos(x, position(dock, w, h, area, margin).y)
    }

    fun position(dock: Dock, reach: FramePx, area: SafeArea, margin: Int): WindowPos =
        PetFrames.restOf(position(dock, reach.width, reach.height, area, margin), reach)

    fun tucked(dock: Dock, restW: Int, reach: FramePx, area: SafeArea, margin: Int): WindowPos {
        val x = if (dock.side == Side.LEFT) area.left - restW / 2 else area.screenW - area.right - (restW - restW / 2)
        return WindowPos(x, position(dock, reach, area, margin).y)
    }

    fun peek(at: WindowPos, side: Side, w: Int): WindowPos {
        val out = (w * PEEK_SHARE).roundToInt()
        return WindowPos(if (side == Side.LEFT) at.x + out else at.x - out, at.y)
    }

    const val PEEK_SHARE = 0.22f

    fun dockFor(rest: WindowPos, restW: Int, reach: FramePx, area: SafeArea, margin: Int, velocityX: Float = 0f): Dock {
        val at = PetFrames.windowAt(rest, reach)
        val f = dockFor(at.x, at.y, reach.width, reach.height, area, margin).yFraction
        return Dock(sideFor(rest.x, restW, area, velocityX), f)
    }

    fun clampDrag(x: Int, y: Int, w: Int, h: Int, area: SafeArea): WindowPos = WindowPos(
        x.coerceIn(0, maxOf(0, area.screenW - w)),
        y.coerceIn(area.top, maxOf(area.top, area.screenH - area.bottom - h)),
    )

    fun carry(restStart: WindowPos, dx: Int, dy: Int, frame: FramePx, area: SafeArea): WindowPos {
        val at = PetFrames.windowAt(restStart, frame)
        return clampDrag(at.x + dx, at.y + dy, frame.width, frame.height, area)
    }

    fun bubble(
        body: ScreenRect, art: ScreenRect, side: Side, bw: Int, bh: Int, tailH: Int,
        area: SafeArea, gap: Int, margin: Int, tailInset: Int,
    ): BubblePlacement {
        val left = area.left + margin
        val right = area.screenW - area.right - margin
        val top = area.top + margin
        val bottom = area.screenH - area.bottom - margin
        fun inner(w: Int) = (if (side == Side.RIGHT) body.right - w else body.left).coerceIn(left, maxOf(left, right - w))
        fun along(len: Int, at: Int, inset: Int) = at.coerceIn(inset, maxOf(inset, len - inset))
        val tall = bh + tailH
        val above = art.top - gap - tall
        if (above >= top) {
            val x = inner(bw)
            return BubblePlacement(WindowPos(x, above), bw, tall, along(bw, body.centerX - x, tailInset), Tail.DOWN)
        }
        val wide = bw + tailH
        val besideX = if (side == Side.RIGHT) art.left - gap - wide else art.right + gap
        if (besideX >= left && besideX + wide <= right) {
            val y = (body.centerY - bh / 2).coerceIn(top, maxOf(top, bottom - bh))
            val tail = along(bh, body.centerY - y, minOf(tailInset, bh / 2))
            return BubblePlacement(WindowPos(besideX, y), wide, bh, tail, if (side == Side.RIGHT) Tail.RIGHT else Tail.LEFT)
        }
        val x = inner(bw)
        val y = (art.bottom + gap).coerceIn(top, maxOf(top, bottom - tall))
        return BubblePlacement(WindowPos(x, y), bw, tall, along(bw, body.centerX - x, tailInset), Tail.UP)
    }

    fun dismissCenter(area: SafeArea, size: Int, gap: Int): WindowPos =
        WindowPos(area.left + (area.screenW - area.left - area.right) / 2, area.screenH - area.bottom - gap - size / 2)

    fun overDismiss(pos: WindowPos, w: Int, h: Int, target: WindowPos, radius: Int): Boolean {
        val dx = (pos.x + w / 2 - target.x).toLong()
        val dy = (pos.y + h / 2 - target.y).toLong()
        return dx * dx + dy * dy <= radius.toLong() * radius
    }
}
