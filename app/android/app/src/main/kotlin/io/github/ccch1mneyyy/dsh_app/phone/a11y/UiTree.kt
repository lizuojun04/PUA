package io.github.ccch1mneyyy.dsh_app.phone.a11y

import io.github.ccch1mneyyy.dsh_app.phone.SensitiveWords


data class Box(val left: Int, val top: Int, val right: Int, val bottom: Int) {
    val width get() = right - left
    val height get() = bottom - top
    val centerX get() = (left + right) / 2
    val centerY get() = (top + bottom) / 2
    val isEmpty get() = width <= 0 || height <= 0
    val area: Long get() = if (isEmpty) 0L else width.toLong() * height

    fun contains(x: Int, y: Int) = x >= left && x < right && y >= top && y < bottom

    fun intersectsSegment(x: Int, y: Int, x2: Int = x, y2: Int = y): Boolean {
        if (isEmpty) return false
        var first = 0.0
        var last = 1.0
        var firstIncluded = true
        var lastIncluded = true
        fun clip(start: Int, end: Int, low: Int, high: Int): Boolean {
            val delta = end.toDouble() - start
            if (delta == 0.0) return start >= low && start < high
            val a = (low.toDouble() - start) / delta
            val b = (high.toDouble() - start) / delta
            val from = minOf(a, b)
            val to = maxOf(a, b)
            if (from > first) { first = from; firstIncluded = delta > 0 }
            else if (from == first) firstIncluded = firstIncluded && delta > 0
            if (to < last) { last = to; lastIncluded = delta < 0 }
            else if (to == last) lastIncluded = lastIncluded && delta < 0
            return first < last || first == last && firstIncluded && lastIncluded
        }
        return clip(x, x2, left, right) && clip(y, y2, top, bottom)
    }

    fun rowOverlap(other: Box): Double {
        val overlap = minOf(bottom, other.bottom) - maxOf(top, other.top)
        val shorter = minOf(height, other.height)
        return if (overlap <= 0 || shorter <= 0) 0.0 else overlap.toDouble() / shorter
    }

    fun intersect(other: Box) = Box(maxOf(left, other.left), maxOf(top, other.top), minOf(right, other.right), minOf(bottom, other.bottom))

    override fun toString() = "$left,$top,$right,$bottom"
}

object Scroll {
    const val FORWARD = 1
    const val BACKWARD = 2
    const val UP = 4
    const val DOWN = 8
    const val LEFT = 16
    const val RIGHT = 32
}

class UiNode(
    val ref: Int = -1,
    val className: String = "",
    val text: String? = null,
    val desc: String? = null,
    val hint: String? = null,
    val viewId: String? = null,
    val bounds: Box,
    val clickable: Boolean = false,
    val longClickable: Boolean = false,
    val editable: Boolean = false,
    val scrollable: Boolean = false,
    val checkable: Boolean = false,
    val checked: Boolean = false,
    val selected: Boolean = false,
    val focused: Boolean = false,
    val enabled: Boolean = true,
    val password: Boolean = false,
    val heading: Boolean = false,
    val showingHint: Boolean = false,
    val scroll: Int = 0,
    val roleHint: String? = null,
    val stateDesc: String? = null,
    val rangeCurrent: Float? = null,
    val rangeMax: Float? = null,
    val children: List<UiNode> = emptyList(),
    val rawChildCount: Int = -1,
    val actionClick: Boolean = false,
    internal val subtreeReadComplete: Boolean = false,
    val packageName: String? = null,
    val notificationMarker: Boolean = false,
)

enum class WindowKind { APP, SYSTEM }

class UiWindow(
    val id: Int,
    val kind: WindowKind,
    val packageName: String?,
    val title: String?,
    val bounds: Box,
    val root: UiNode?,
)

internal fun secretFieldBounds(windows: List<UiWindow>): List<Box> {
    val bounds = ArrayList<Box>()
    fun visit(node: UiNode) {
        val hint = node.hint?.takeIf { it.isNotBlank() } ?: node.text?.takeIf { node.showingHint }
        if (node.password || (node.editable && SensitiveWords.secretHit(hint, node.desc, node.viewId) != null)) {
            bounds += node.bounds
        }
        node.children.forEach(::visit)
    }
    windows.forEach { it.root?.let(::visit) }
    return bounds
}

class CollectedItems {
    private val items = ArrayList<String>()
    var chars = 0
        private set

    fun add(text: String): Boolean {
        if (items.any { it == text || (text.length >= 4 && it.contains(text)) }) return false
        val shorter = items.indexOfFirst { it.length >= 4 && text.contains(it) }
        if (shorter >= 0) {
            chars += text.length - items[shorter].length
            items[shorter] = text
            return true
        }
        items += text
        chars += text.length
        return true
    }

    internal data class PageRead(val added: Int, val found: Boolean, val stopReason: String?)

    internal fun readPage(texts: List<String>, until: String?, incomplete: Boolean): PageRead {
        var added = 0
        var found = false
        for (text in texts) if (add(text)) {
            added++
            if (until != null && text.contains(until, ignoreCase = true)) found = true
        }
        // l10n:keep agent screen result
        val stop = if (incomplete) "页面只读了一部分，无法确认列表是否到底" else null
        return PageRead(added, found, stop)
    }

    fun list(): List<String> = items.toList()
}
