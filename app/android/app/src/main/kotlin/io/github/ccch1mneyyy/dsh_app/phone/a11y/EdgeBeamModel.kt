// Portions derived from Libraries.dev Border beam and Distortion waves (https://github.com/Jakubantalik/Libraries.dev), MIT, Copyright (c) 2026 Jakub Antalik. See THIRD_PARTY_NOTICES.md.

package io.github.ccch1mneyyy.dsh_app.phone.a11y

import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.exp
import kotlin.math.floor
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt
import kotlin.math.sin


internal object EdgeBeamSpec {
    const val WIDTH_DP = 14f

    const val LINE_DP = 3f

    const val CORE_DP = 2.5f

    const val BLOOM_DP = 26f

    class Preset(val rim: Float, val line: Float, val core: Float, val bloom: Float)

    val DARK = Preset(rim = 0.9f, line = 0.55f, core = 0.95f, bloom = 0.6f)
    val LIGHT = Preset(rim = 0.75f, line = 0.45f, core = 0.85f, bloom = 0.5f)

    const val UNEVEN = 0.3f

    const val BEAMS = 2
    const val BEAM_LAP_S = 8.0

    const val BEAM_SHARE = 0.2f

    const val BEAM_GAIN = 0.35f

    const val CORE_REST = 0.75f

    const val BLOOM_REST = 0.6f

    const val CORE_WHITEN = 0.5f

    const val HUE_LAP_S = 24.0

    const val FADE_IN_MS = 600L
    const val FADE_OUT_MS = 500L

    const val STILL_MS = 500L

    const val CALM = 0.5

    const val CORNER_FALLBACK_DP = 28f

    const val FRAME_MS = 16L

    val REACH: Float get() = max(EdgeRim.MAX_THICKNESS, BLOOM_DP / WIDTH_DP) * 2.55f

    fun preset(dark: Boolean) = if (dark) DARK else LIGHT

    fun cornerPx(reported: Int?, density: Float): Float =
        reported?.takeIf { it > 0 }?.toFloat() ?: (CORNER_FALLBACK_DP * density)
}

internal object EdgeRim {
    const val COUNT = 7

    const val STRIDE = 4

    private val A = DoubleArray(COUNT) { hash(it.toDouble(), 12.9898, 1.3) }
    private val B = DoubleArray(COUNT) { hash(it.toDouble(), 78.233, 4.1) }
    private val C = DoubleArray(COUNT) { hash(it.toDouble(), 39.425, 2.7) }

    val MAX_THICKNESS: Float = even((B.maxOf { (0.2 + 2.6 * it) * 1.25 } + BASE).div(NORM).toFloat())

    fun perimeter(w: Float, h: Float, r: Float): Float {
        val ex = max(w / 2 - r, 0f)
        val ey = max(h / 2 - r, 0f)
        return (4 * (ex + ey + 0.5 * PI * r)).toFloat()
    }

    fun lumps(time: Double, perimeter: Float, density: Float, out: FloatArray) {
        val t = time * EdgeBeamSpec.CALM
        val p = perimeter.toDouble()
        for (i in 0 until COUNT) {
            val fi = i.toDouble()
            val centre = p * (fi + 0.35 * A[i]) / COUNT + t * (-22 + 44 * B[i]) * density
            val breath = 0.25 * sin(t * (1.1 + 1.2 * A[i]) + fi * 2.4)
            out[i * STRIDE] = (centre - p * floor(centre / p)).toFloat()
            out[i * STRIDE + 1] = (p / COUNT * (0.2 + 0.25 * C[i])).toFloat()
            out[i * STRIDE + 2] = ((0.2 + 2.6 * B[i]) * (1 + breath)).toFloat()
            out[i * STRIDE + 3] = 0f
        }
    }

    fun driftDpPerS(i: Int): Double = (-22 + 44 * B[i]) * EdgeBeamSpec.CALM

    fun thickness(s: Float, perimeter: Float, lumps: FloatArray): Float {
        var t = BASE
        for (i in 0 until COUNT) {
            var ds = (s - lumps[i * STRIDE]).toDouble()
            ds -= perimeter * floor(ds / perimeter + 0.5)
            val k = ds / lumps[i * STRIDE + 1]
            t += lumps[i * STRIDE + 2] * exp(-k * k)
        }
        return min(even(max((t / NORM).toFloat(), 0.04f)), MAX_THICKNESS)
    }

    fun even(raw: Float): Float = 1f + EdgeBeamSpec.UNEVEN * (raw - 1f)

    fun hug(inset: Float, thickness: Float, widthPx: Float): Float {
        val k = inset / (widthPx * thickness)
        return exp(-k * k)
    }

    private const val BASE = 0.08
    private const val NORM = 1.0498

    private fun hash(i: Double, a: Double, b: Double): Double {
        val x = sin(i * a + b) * 43758.5453
        return x - floor(x)
    }
}

internal object EdgeFlow {
    fun head(time: Double, perimeter: Float): Float {
        val lap = time / EdgeBeamSpec.BEAM_LAP_S
        return (perimeter * (lap - floor(lap))).toFloat()
    }

    fun at(s: Float, perimeter: Float, head: Float): Float {
        val sigma = perimeter * EdgeBeamSpec.BEAM_SHARE
        var b = 0f
        for (k in 0 until EdgeBeamSpec.BEAMS) {
            var ds = (s - head - perimeter * k / EdgeBeamSpec.BEAMS).toDouble()
            ds -= perimeter * floor(ds / perimeter + 0.5)
            val q = ds / sigma
            b += exp(-q * q).toFloat()
        }
        return b.coerceAtMost(1f)
    }

    fun hue(time: Double): Float {
        val lap = time / EdgeBeamSpec.HUE_LAP_S
        return (9 * (lap - floor(lap))).toFloat()
    }
}

internal object EdgeBeamPalette {
    fun edge(seed: Int, dark: Boolean): IntArray = fromSeed(seed).map {
        val (h, s, _) = hsl(it)
        fromHsl(h, (s * 1.45f).coerceIn(0.6f, 0.88f), if (dark) 0.62f else 0.5f)
    }.toIntArray()

    fun fromSeed(seed: Int): IntArray {
        val (hue, s, _) = hsl(seed)
        val sat = (s * 0.85f).coerceIn(0.4f, 0.6f)
        fun tone(shift: Float, s: Float, l: Float) = fromHsl(((hue + shift) % 360f + 360f) % 360f, s.coerceIn(0f, 1f), l)
        return intArrayOf(
            tone(0f, sat, 0.62f),
            tone(-24f, sat * 0.9f, 0.66f),
            tone(18f, sat, 0.6f),
            tone(-10f, sat * 1.1f, 0.58f),
            tone(32f, sat * 0.85f, 0.66f),
            tone(-36f, sat, 0.62f),
            tone(8f, sat * 0.9f, 0.7f),
            tone(-16f, sat, 0.6f),
            tone(26f, sat, 0.64f),
        )
    }

    fun hsl(argb: Int): Triple<Float, Float, Float> {
        val r = (argb shr 16 and 0xFF) / 255f
        val g = (argb shr 8 and 0xFF) / 255f
        val b = (argb and 0xFF) / 255f
        val max = maxOf(r, g, b)
        val min = minOf(r, g, b)
        val delta = max - min
        val hue = when {
            max == 0f || delta == 0f -> 0f
            max == r -> 60f * ((((g - b) / delta) % 6f + 6f) % 6f)
            max == g -> 60f * ((b - r) / delta + 2f)
            else -> 60f * ((r - g) / delta + 4f)
        }
        val l = (max + min) / 2f
        val s = if (l == 1f) 0f else (delta / (1f - abs(2f * l - 1f))).coerceIn(0f, 1f)
        return Triple(hue, s, l)
    }

    fun fromHsl(hue: Float, s: Float, l: Float): Int {
        val chroma = (1f - abs(2f * l - 1f)) * s
        val secondary = chroma * (1f - abs((hue / 60f) % 2f - 1f))
        val match = l - chroma / 2f
        val (r, g, b) = when {
            hue < 60f -> Triple(chroma, secondary, 0f)
            hue < 120f -> Triple(secondary, chroma, 0f)
            hue < 180f -> Triple(0f, chroma, secondary)
            hue < 240f -> Triple(0f, secondary, chroma)
            hue < 300f -> Triple(secondary, 0f, chroma)
            else -> Triple(chroma, 0f, secondary)
        }
        fun ch(v: Float) = ((v + match) * 255f).roundToInt().coerceIn(0, 255)
        return (0xFF shl 24) or (ch(r) shl 16) or (ch(g) shl 8) or ch(b)
    }
}

internal object BeamMath {
    fun cubicBezier(x1: Double, y1: Double, x2: Double, y2: Double, x: Double): Double {
        if (x <= 0) return 0.0
        if (x >= 1) return 1.0
        var lo = 0.0
        var hi = 1.0
        var t = x
        repeat(30) {
            val mt = 1 - t
            val bx = 3 * mt * mt * t * x1 + 3 * mt * t * t * x2 + t * t * t
            if (bx < x) lo = t else hi = t
            t = (lo + hi) / 2
        }
        val mt = 1 - t
        return 3 * mt * mt * t * y1 + 3 * mt * t * t * y2 + t * t * t
    }

    fun ease(x: Double) = cubicBezier(0.25, 0.1, 0.25, 1.0, x)
}

internal class BeamRamp(val from: Float, val to: Float, val start: Long, val ms: Long) {
    fun at(now: Long): Float {
        if (ms <= 0) return to
        val p = ((now - start).toDouble() / ms).coerceIn(0.0, 1.0)
        return (from + (to - from) * BeamMath.ease(p)).toFloat()
    }

    fun done(now: Long) = now - start >= ms

    companion object {
        fun still(v: Float) = BeamRamp(v, v, 0L, 0L)
    }
}

internal class EdgeBeamClock(private val motion: Boolean) {
    private var fade = BeamRamp.still(0f)
    private var still = BeamRamp.still(0f)
    private var last = -1L

    var phase = 0.0
        private set

    fun show(on: Boolean, now: Long) {
        val target = if (on) 1f else 0f
        if (fade.to == target) return
        fade = BeamRamp(fade.at(now), target, now, if (!motion) 0 else if (on) EdgeBeamSpec.FADE_IN_MS else EdgeBeamSpec.FADE_OUT_MS)
    }

    fun pause(paused: Boolean, now: Long) {
        val target = if (paused) 1f else 0f
        if (still.to == target) return
        still = BeamRamp(still.at(now), target, now, if (motion) EdgeBeamSpec.STILL_MS else 0)
    }

    var fadeNow = 0f
        private set
    var stillNow = 0f
        private set

    fun frame(now: Long) {
        stillNow = still.at(now)
        fadeNow = fade.at(now)
        if (motion && last >= 0) phase += (now - last).coerceIn(0, 100) / 1000.0 * (1f - stillNow)
        last = now
    }

    fun rest() { last = -1L }

    fun animating(now: Long, drifts: Boolean = true): Boolean =
        !fade.done(now) || !still.done(now) || (drifts && motion && fade.to > 0f && still.to < 1f)

    fun gone(now: Long): Boolean = fade.to == 0f && fade.done(now)
}
