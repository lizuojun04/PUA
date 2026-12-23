package io.github.ccch1mneyyy.dsh_app.pet

import kotlin.random.Random

object FrameClock {
    fun frameAt(anim: PetAnimation, elapsedMs: Long): Int {
        val total = anim.totalMs
        if (total <= 0) return 0
        if (!anim.loop && elapsedMs >= total) return anim.frames.lastIndex
        var t = if (elapsedMs < 0) 0 else elapsedMs % total
        for ((i, f) in anim.frames.withIndex()) {
            if (t < f.ms) return i
            t -= f.ms
        }
        return anim.frames.lastIndex
    }

    fun nextBoundary(anim: PetAnimation, elapsedMs: Long): Long? {
        val total = anim.totalMs
        if (total <= 0) return null
        val e = elapsedMs.coerceAtLeast(0)
        if (!anim.loop && e >= total) return null
        val cycle = e / total
        var t = cycle * total
        for (f in anim.frames) {
            t += f.ms
            if (t > e) return t
        }
        return (cycle + 1) * total
    }

    fun nextChange(anim: PetAnimation, elapsedMs: Long): Long? {
        val now = frameAt(anim, elapsedMs)
        var t = elapsedMs
        repeat(anim.frames.size) {
            val b = nextBoundary(anim, t) ?: return null
            if (anim.frames[frameAt(anim, b)].cell != anim.frames[now].cell) return b - elapsedMs
            t = b
        }
        return nextBoundary(anim, elapsedMs)?.minus(elapsedMs)
    }
}

class IdleRhythm(private val random: Random = Random.Default) {
    fun nextDelayMs(): Long = MIN_GAP_MS + random.nextLong(MAX_GAP_MS - MIN_GAP_MS + 1)

    fun pick(pool: List<PetIdleItem>): PetIdleItem? {
        if (pool.isEmpty()) return null
        var r = random.nextInt(pool.sumOf { it.weight })
        for (item in pool) {
            if (r < item.weight) return item
            r -= item.weight
        }
        return pool.last()
    }

    companion object {
        const val MIN_GAP_MS = 8_000L
        const val MAX_GAP_MS = 15_000L
    }
}

class PetPlayer(private val random: Random = Random.Default) {
    data class Frame(val anim: PetAnimation, val index: Int, val nextInMs: Long?)

    private val rhythm = IdleRhythm(random)
    private var primary: PetAnimation? = null
    private var calm = false
    private var calmPool: List<PetIdleItem> = emptyList()
    private var playing: PetAnimation? = null
    private var playStart = 0L
    private var playUntil = Long.MAX_VALUE
    private var nextPlayAt = Long.MAX_VALUE
    private var reaction: PetAnimation? = null
    private var reactionStart = 0L
    private var reactionLoops = false

    var still = false

    fun setState(
        primary: PetAnimation,
        calmPool: List<PetIdleItem>?,
        bonus: PetBonus?,
        now: Long,
        playMs: (PetAnimation) -> Long = { if (it.loop) 2 * it.totalMs else it.totalMs },
    ) {
        this.primary = primary
        calm = calmPool != null
        this.calmPool = calmPool.orEmpty()
        if (calm) {
            playing = null
            nextPlayAt = now + rhythm.nextDelayMs()
        } else {
            val b = bonus?.takeIf { it.anims.isNotEmpty() && random.nextFloat() < it.chance }
            val variant = b?.anims?.get(random.nextInt(b.anims.size))
            playing = variant ?: primary
            playStart = now
            playUntil = if (variant != null) now + playMs(variant) else Long.MAX_VALUE
        }
    }

    fun react(anim: PetAnimation, loop: Boolean, now: Long) {
        reaction = anim
        reactionStart = now
        reactionLoops = loop
    }

    fun endReaction() {
        reaction = null
    }

    val reacting: Boolean get() = reaction != null

    fun frame(now: Long): Frame? {
        reaction?.let { r ->
            val e = now - reactionStart
            if (reactionLoops || e < r.totalMs) {
                val end = if (reactionLoops) null else r.totalMs - e
                if (still) return Frame(r, 0, end)
                val next = FrameClock.nextChange(r, e)
                return Frame(r, FrameClock.frameAt(r, e), listOfNotNull(next, end).minOrNull())
            }
            reaction = null
        }
        val p = primary ?: return null
        if (!calm) {
            if (playing !== p && now >= playUntil) {
                playing = p
                playStart = playUntil
                playUntil = Long.MAX_VALUE
            }
            val a = playing ?: p
            val end = if (playUntil == Long.MAX_VALUE) null else playUntil - now
            if (still) return Frame(a, 0, end)
            val e = now - playStart
            return Frame(a, FrameClock.frameAt(a, e), listOfNotNull(FrameClock.nextChange(a, e), end).minOrNull())
        }
        if (still) return Frame(p, 0, null)
        playing?.let { a ->
            if (now < playUntil) {
                val e = now - playStart
                val next = listOfNotNull(FrameClock.nextChange(a, e), playUntil - now).minOrNull()
                return Frame(a, FrameClock.frameAt(a, e), next)
            }
            playing = null
            nextPlayAt = now + rhythm.nextDelayMs()
        }
        if (now >= nextPlayAt) {
            val item = rhythm.pick(calmPool)
            if (item != null) {
                playing = item.anim
                playStart = now
                playUntil = now + item.ms
                return frame(now)
            }
            nextPlayAt = now + rhythm.nextDelayMs()
        }
        return Frame(p, 0, nextPlayAt - now)
    }
}
