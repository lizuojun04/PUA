package io.github.ccch1mneyyy.dsh_app.pet

import io.github.ccch1mneyyy.dsh_app.phone.Json
import kotlin.math.roundToInt
import kotlin.random.Random

data class PetFrame(val cell: Int, val ms: Int)

enum class PetSize(val dp: Float) {
    SMALL(22f),
    MEDIUM(30f),
    LARGE(40f);

    companion object {
        fun fromName(name: String?): PetSize = when (name) {
            "small" -> SMALL
            "large" -> LARGE
            else -> MEDIUM
        }

        const val CUSTOM_MIN = 15f
        const val CUSTOM_MAX = 90f

        fun customDp(key: String?): Float? =
            key?.removePrefix("custom:")?.takeIf { it != key }?.toFloatOrNull()?.takeIf { it.isFinite() }?.coerceIn(CUSTOM_MIN, CUSTOM_MAX)

        fun dpOf(key: String?): Float = customDp(key) ?: fromName(key).dp
    }
}

data class PetBox(val x: Float, val y: Float, val w: Float, val h: Float) {
    val right: Float get() = x + w
    val bottom: Float get() = y + h

    fun union(o: PetBox): PetBox {
        val l = minOf(x, o.x)
        val t = minOf(y, o.y)
        return PetBox(l, t, maxOf(right, o.right) - l, maxOf(bottom, o.bottom) - t)
    }
}

data class PetAnimation(
    val name: String,
    val sheet: String,
    val frameW: Int,
    val frameH: Int,
    val cols: Int,
    val box: PetBox,
    val frames: List<PetFrame>,
    val loop: Boolean,
) {
    val totalMs: Long = frames.sumOf { it.ms.toLong() }
    val cells: Int get() = (frames.maxOfOrNull { it.cell } ?: 0) + 1
    val rows: Int get() = (cells + cols - 1) / cols
}

data class PetTier(val min: Int, val anim: String)

data class PetIdleItem(val anim: PetAnimation, val ms: Long, val weight: Int)

data class PetBonus(val anims: List<PetAnimation>, val chance: Float)

class PetPack(
    val id: String,
    val name: String,
    val pixelArt: Boolean,
    val scale: Int,
    val canvasW: Int,
    val canvasH: Int,
    val anchorX: Float,
    val baseline: Float,
    val contentBox: PetBox,
    val animations: Map<String, PetAnimation>,
    val states: Map<String, List<String>>,
    val tiers: Map<String, List<PetTier>>,
    val reactions: Map<String, List<String>>,
    val playMs: Map<String, Long>,
    val wideBox: PetBox?,
    val idlePool: List<PetIdleItem>,
    val bonus: Map<String, PetBonus>?,
    private val defaultHitBox: PetBox? = null,
    private val hitBoxByAnim: Map<String, PetBox> = emptyMap(),
) {
    fun hitBoxFor(anim: PetAnimation): PetBox = hitBoxByAnim[anim.name] ?: defaultHitBox ?: contentBox

    fun primary(state: String, tier: Int): PetAnimation {
        tiers[state]?.let { list ->
            list.firstOrNull { tier >= it.min }?.let { t -> animations[t.anim]?.let { return it } }
        }
        states[state]?.firstOrNull()?.let { animations[it] }?.let { return it }
        if (state != IDLE) return primary(IDLE, 0)
        return idlePool.firstOrNull()?.anim ?: animations.values.first()
    }

    fun bonusOf(state: String, tier: Int): PetBonus? {
        bonus?.let { return it[state] }
        if (state == IDLE) return null
        val rest = states[state].orEmpty().mapNotNull { animations[it] }.drop(1)
        return if (rest.isEmpty()) null else PetBonus(rest, 1f / 3)
    }

    fun reaction(kind: String): PetAnimation? = reactions[kind]?.firstOrNull()?.let { animations[it] }

    fun reaction(kind: String, random: Random): PetAnimation? =
        reactions[kind]?.takeIf { it.isNotEmpty() }?.let { animations[it[random.nextInt(it.size)]] }

    fun playMsOf(anim: PetAnimation): Long = playMs[anim.name] ?: (if (anim.loop) 2 * anim.totalMs else anim.totalMs)

    fun unionBox(names: Collection<String>): PetBox =
        names.mapNotNull { animations[it]?.box }.reduceOrNull(PetBox::union) ?: contentBox

    fun usedAnimations(skipStates: Set<String> = emptySet()): Set<String> {
        val names = LinkedHashSet<String>()
        states.filterKeys { it !in skipStates }.values.forEach(names::addAll)
        tiers.filterKeys { it !in skipStates }.values.forEach { list -> list.forEach { names += it.anim } }
        reactions.values.forEach { names += it }
        if (IDLE !in skipStates) idlePool.forEach { names += it.anim.name }
        bonus.orEmpty().filterKeys { it !in skipStates }.values.forEach { b -> b.anims.forEach { names += it.name } }
        return names
    }

    fun windowBox(): PetBox = wideBox?.union(primary(IDLE, 0).box) ?: unionBox(usedAnimations(skipStates = setOf("roam")))

    val crisp: Boolean get() = pixelArt && scale == 1

    fun screenScale(size: PetSize, density: Float): Float =
        if (pixelArt) devicePixels(size, density).toFloat() else size.dp * density / contentBox.h

    fun screenScale(key: String, density: Float): Float {
        val dp = PetSize.customDp(key) ?: return screenScale(PetSize.fromName(key), density)
        return if (pixelArt) (dp.toDouble() * density / contentBox.h).roundToInt().coerceAtLeast(1).toFloat() else dp * density / contentBox.h
    }

    fun devicePixels(size: PetSize, density: Float): Int {
        fun at(s: PetSize): Int = (s.dp.toDouble() * density / contentBox.h).roundToInt().coerceAtLeast(1)
        val small = at(PetSize.SMALL)
        val medium = maxOf(small + 1, at(PetSize.MEDIUM))
        val large = maxOf(medium + 1, at(PetSize.LARGE))
        return when (size) {
            PetSize.SMALL -> small
            PetSize.MEDIUM -> medium
            PetSize.LARGE -> large
        }
    }

    companion object {
        const val IDLE = "idle"

        private val NUMBERED_REACTION = Regex("^(.*?)(\\d+)$")

        val STATES = setOf(
            "idle", "thinking", "working", "juggling", "sweeping", "notification",
            "attention", "error", "carrying", "sleeping", "waking", "roam",
        )

        fun parse(text: String): PetPack {
            val root = Json.parse(text) as? Map<*, *> ?: bad("not an object")
            if (num(root["schema"])?.toInt() != 1) bad("schema must be 1")
            val id = (root["id"] as? String)?.takeIf { it.isNotBlank() } ?: bad("missing id")
            val scale = num(root["scale"])?.toInt()?.takeIf { it >= 1 } ?: bad("missing scale")
            val canvas = root["canvas"] as? Map<*, *> ?: bad("missing canvas")
            val canvasW = num(canvas["w"])?.toInt()?.takeIf { it > 0 } ?: bad("bad canvas")
            val canvasH = num(canvas["h"])?.toInt()?.takeIf { it > 0 } ?: bad("bad canvas")
            val animsRaw = root["animations"] as? Map<*, *> ?: bad("missing animations")
            val animations = LinkedHashMap<String, PetAnimation>()
            for ((k, v) in animsRaw) {
                val name = k as? String ?: bad("bad animation name")
                val a = v as? Map<*, *> ?: bad("bad animation $name")
                val sheet = a["sheet"] as? String ?: bad("$name: no sheet")
                if (sheet.contains('/') || sheet.contains('\\') || sheet.startsWith('.')) bad("$name: bad sheet")
                val box = box(a["box"]) ?: bad("$name: no box")
                val fw = num(a["frameW"])?.toInt() ?: bad("$name: no frameW")
                val fh = num(a["frameH"])?.toInt() ?: bad("$name: no frameH")
                if (fw != (box.w * scale).toInt() || fh != (box.h * scale).toInt()) bad("$name: cell ≠ box × scale")
                val cols = num(a["cols"])?.toInt()?.takeIf { it >= 1 } ?: bad("$name: no cols")
                val frames = (a["frames"] as? List<*>).orEmpty().map { f ->
                    val m = f as? Map<*, *> ?: bad("$name: bad frame")
                    val cell = num(m["i"])?.toInt()?.takeIf { it >= 0 } ?: bad("$name: bad frame index")
                    val ms = num(m["ms"])?.toInt()?.takeIf { it > 0 } ?: bad("$name: bad frame time")
                    PetFrame(cell, ms)
                }
                if (frames.isEmpty()) bad("$name: no frames")
                animations[name] = PetAnimation(name, sheet, fw, fh, cols, box, frames, a["loop"] != false)
            }
            if (animations.isEmpty()) bad("no animations")
            fun ref(name: Any?, where: String): String =
                (name as? String)?.takeIf { it in animations } ?: bad("$where names a missing animation")
            val states = LinkedHashMap<String, List<String>>()
            (root["states"] as? Map<*, *>)?.forEach { (k, v) ->
                val list = (v as? List<*>).orEmpty().map { ref(it, "states.$k") }
                if (k is String && list.isNotEmpty()) states[k] = list
            }
            val tiers = LinkedHashMap<String, List<PetTier>>()
            (root["tiers"] as? Map<*, *>)?.forEach { (k, v) ->
                val list = (v as? List<*>).orEmpty().map { t ->
                    val m = t as? Map<*, *> ?: bad("tiers.$k")
                    PetTier(num(m["min"])?.toInt() ?: 1, ref(m["anim"], "tiers.$k"))
                }.sortedByDescending { it.min }
                if (k is String && list.isNotEmpty()) tiers[k] = list
            }
            val reactions = LinkedHashMap<String, List<String>>()
            (root["reactions"] as? Map<*, *>)?.forEach { (k, v) ->
                if (k is String) {
                    val names = (v as? List<*> ?: listOf(v)).map { ref(it, "reactions.$k") }
                    if (names.isNotEmpty()) reactions[k] = names
                }
            }
            for (k in reactions.keys.toList()) {
                val m = NUMBERED_REACTION.matchEntire(k) ?: continue
                val n = m.groupValues[2].toIntOrNull() ?: continue
                if (n < 2) continue
                val base = m.groupValues[1]
                val list = reactions[base] ?: continue
                reactions[base] = list + reactions.getValue(k)
                reactions.remove(k)
            }
            (root["roam"] as? Map<*, *>)?.get("anim")?.let { ref(it, "roam") }
            val playMs = LinkedHashMap<String, Long>()
            ((root["timings"] as? Map<*, *>)?.get("playMs") as? Map<*, *>)?.forEach { (k, v) ->
                val ms = num(v)?.toLong()
                if (k is String && ms != null && ms > 0) playMs[k] = ms
            }
            val hits = root["hitBoxes"] as? Map<*, *>
            val wideBox = box(hits?.get("wide"))
            val sleepingBox = box(hits?.get("sleeping"))
            val hitBoxByAnim = LinkedHashMap<String, PetBox>()
            if (wideBox != null) (hits?.get("wideAnims") as? List<*>).orEmpty().filterIsInstance<String>().forEach { hitBoxByAnim[it] = wideBox }
            if (sleepingBox != null) (hits?.get("sleepingAnims") as? List<*>).orEmpty().filterIsInstance<String>().forEach { hitBoxByAnim[it] = sleepingBox }
            (hits?.get("byAnim") as? Map<*, *>)?.forEach { (k, v) -> box(v)?.let { b -> if (k is String) hitBoxByAnim[k] = b } }
            val poolRaw = root["idlePool"].let { (it as? Map<*, *>)?.get("anims") ?: it } as? List<*>
            val idlePool = poolRaw?.map { item ->
                val m = item as? Map<*, *> ?: bad("idlePool")
                val anim = animations.getValue(ref(m["anim"], "idlePool"))
                PetIdleItem(anim, num(m["ms"])?.toLong()?.takeIf { it > 0 } ?: (2 * anim.totalMs), (num(m["weight"])?.toInt() ?: 1).coerceAtLeast(1))
            } ?: states[IDLE].orEmpty().drop(1).map { name ->
                val anim = animations.getValue(name)
                PetIdleItem(anim, playMs[name] ?: (2 * anim.totalMs), 1)
            }
            val bonus = if ("bonus" in root.keys) LinkedHashMap<String, PetBonus>() else null
            (root["bonus"] as? Map<*, *>)?.forEach { (k, v) ->
                val m = v as? Map<*, *> ?: return@forEach
                val anims = (m["anims"] as? List<*>).orEmpty().map { animations.getValue(ref(it, "bonus.$k")) }
                val chance = (num(m["chance"])?.toFloat() ?: 0f).coerceIn(0f, 1f)
                if (k is String) bonus?.put(k, PetBonus(anims, chance))
            }
            val anchor = root["anchor"] as? Map<*, *>
            val firstBox = animations.values.first().box
            return PetPack(
                id = id,
                name = (root["name"] as? String) ?: id,
                pixelArt = root["pixelArt"] == true,
                scale = scale,
                canvasW = canvasW,
                canvasH = canvasH,
                anchorX = num(anchor?.get("x"))?.toFloat() ?: (canvasW / 2f),
                baseline = num(anchor?.get("baseline"))?.toFloat() ?: canvasH.toFloat(),
                contentBox = box(root["contentBox"]) ?: firstBox,
                animations = animations,
                states = states,
                tiers = tiers,
                reactions = reactions,
                playMs = playMs,
                wideBox = wideBox,
                idlePool = idlePool,
                bonus = bonus,
                defaultHitBox = box(hits?.get("default")),
                hitBoxByAnim = hitBoxByAnim,
            )
        }

        private fun bad(why: String): Nothing = throw PetPackException(why)

        private fun num(v: Any?): Number? = v as? Number

        private fun box(v: Any?): PetBox? {
            val m = v as? Map<*, *> ?: return null
            val x = num(m["x"])?.toFloat() ?: return null
            val y = num(m["y"])?.toFloat() ?: return null
            val w = num(m["w"])?.toFloat()?.takeIf { it > 0 } ?: return null
            val h = num(m["h"])?.toFloat()?.takeIf { it > 0 } ?: return null
            return PetBox(x, y, w, h)
        }
    }
}

class PetPackException(message: String) : Exception(message)
