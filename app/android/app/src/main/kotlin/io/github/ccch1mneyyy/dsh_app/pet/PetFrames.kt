package io.github.ccch1mneyyy.dsh_app.pet

import kotlin.math.roundToInt

data class FramePx(val left: Int, val top: Int, val right: Int, val bottom: Int) {
    val width: Int get() = right - left
    val height: Int get() = bottom - top

    fun union(o: FramePx) = FramePx(minOf(left, o.left), minOf(top, o.top), maxOf(right, o.right), maxOf(bottom, o.bottom))

    fun contains(o: FramePx) = o.left >= left && o.top >= top && o.right <= right && o.bottom <= bottom

    fun contains(x: Float, y: Float) = x >= left && x < right && y >= top && y < bottom

    fun at(rest: WindowPos) = ScreenRect(rest.x + left, rest.y + top, rest.x + right, rest.y + bottom)
}

class PetFrames(
    val restBox: PetBox,
    val k: Float,
    private val heldAnim: PetAnimation?,
    grownAnims: Collection<PetAnimation> = emptyList(),
    bodyBox: PetBox = restBox,
    hitBoxes: Map<String, PetBox> = emptyMap(),
    fullReach: FramePx? = null,
) {
    val rest = FramePx(0, 0, (restBox.w * k).roundToInt(), (restBox.h * k).roundToInt())

    fun place(box: PetBox): FramePx {
        val x = box.x - restBox.x
        val y = box.y - restBox.y
        return FramePx(
            (x * k).roundToInt(), (y * k).roundToInt(),
            ((x + box.w) * k).roundToInt(), ((y + box.h) * k).roundToInt(),
        )
    }

    fun cell(anim: PetAnimation): FramePx = place(anim.box)

    val body: FramePx = place(bodyBox)

    fun art(shown: PetAnimation?): FramePx = shown?.let { body.union(cell(it)) } ?: body

    val held: FramePx = heldAnim?.let { rest.union(cell(it)) } ?: rest

    val grown: Map<String, FramePx> = grownAnims
        .filter { it.name != heldAnim?.name }
        .associate { it.name to rest.union(cell(it)) }
        .filterValues { it != rest }

    val reach: FramePx = fullReach ?: grown.values.fold(rest, FramePx::union)

    private val hits: Map<String, FramePx> = hitBoxes.mapValues { (_, box) -> rest.union(place(box)) }

    fun hit(shown: PetAnimation?): FramePx = shown?.let { hits[it.name] } ?: rest

    fun frameFor(shown: PetAnimation?, holding: Boolean, fadingFrom: PetAnimation? = null): FramePx {
        val next = when {
            holding || (heldAnim != null && shown?.name == heldAnim.name) -> held
            shown != null -> grown[shown.name] ?: rest
            else -> rest
        }
        return fadingFrom?.let { next.union(cell(it)) } ?: next
    }

    companion object {
        fun of(pack: PetPack, restBox: PetBox, k: Float): PetFrames {
            val shown = pack.usedAnimations(skipStates = setOf("roam")).mapNotNull { pack.animations[it] }
            return PetFrames(
                restBox, k, pack.reaction("drag"), shown, pack.contentBox,
                shown.associate { it.name to pack.hitBoxFor(it) },
            )
        }

        fun windowAt(rest: WindowPos, frame: FramePx) = WindowPos(rest.x + frame.left, rest.y + frame.top)

        fun restOf(window: WindowPos, frame: FramePx) = WindowPos(window.x - frame.left, window.y - frame.top)
    }
}
