// Portions derived from Libraries.dev Border beam and Distortion waves (https://github.com/Jakubantalik/Libraries.dev), MIT, Copyright (c) 2026 Jakub Antalik. See THIRD_PARTY_NOTICES.md.

package io.github.ccch1mneyyy.dsh_app.phone.a11y

import android.content.Context
import android.graphics.BlurMaskFilter
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.Path
import android.graphics.PixelFormat
import android.graphics.RectF
import android.graphics.RuntimeShader
import android.graphics.Shader
import android.graphics.SweepGradient
import android.os.Build
import android.os.SystemClock
import android.util.Log
import android.view.Choreographer
import android.view.Gravity
import android.view.RoundedCorner
import android.view.View
import android.view.WindowManager
import androidx.annotation.RequiresApi
import kotlin.math.roundToInt

internal class EdgeBeam(private val context: Context, private val wm: WindowManager) {
    private val view = BeamView(context)
    private var clock = EdgeBeamClock(motion = true)
    private var scheduled = false
    private var drawnAt = 0L
    private var removeWhenGone = false

    val root: View get() = view
    val attached: Boolean get() = view.isAttachedToWindow

    private val params = WindowManager.LayoutParams(
        WindowManager.LayoutParams.MATCH_PARENT,
        WindowManager.LayoutParams.MATCH_PARENT,
        WindowManager.LayoutParams.TYPE_ACCESSIBILITY_OVERLAY,
        WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE or WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
            WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN or WindowManager.LayoutParams.FLAG_LAYOUT_NO_LIMITS,
        PixelFormat.TRANSLUCENT,
    ).apply {
        gravity = Gravity.TOP or Gravity.START
        if (Build.VERSION.SDK_INT >= 28) {
            layoutInDisplayCutoutMode = if (Build.VERSION.SDK_INT >= 30) WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_ALWAYS
            else WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
        }
        if (Build.VERSION.SDK_INT >= 30) setFitInsetsTypes(0)
    }

    private val frame = Choreographer.FrameCallback { onFrame() }

    fun attach(title: CharSequence, dark: Boolean, seed: Int, hidden: Boolean): Boolean {
        view.setLook(dark, seed)
        if (attached) return true
        val motion = OverlayMotion.on()
        clock = EdgeBeamClock(motion)
        view.travels = motion
        removeWhenGone = false
        view.show(0f, 0f, 0.0)
        view.visibility = if (hidden) View.INVISIBLE else View.VISIBLE
        params.title = title
        fitScreen()
        return try {
            wm.addView(view, params)
            true
        } catch (e: Exception) {
            Log.w(TAG, "edge rim addView failed", e)
            false
        }
    }

    fun set(on: Boolean, paused: Boolean) {
        if (!attached) return
        if (on) removeWhenGone = false
        val now = SystemClock.uptimeMillis()
        clock.show(on, now)
        clock.pause(paused, now)
        schedule()
    }

    fun setHidden(hidden: Boolean) {
        if (!attached) return
        val v = if (hidden) View.INVISIBLE else View.VISIBLE
        if (view.visibility == v) return
        view.visibility = v
        schedule()
    }

    fun detach(animated: Boolean) {
        if (!attached) return
        if (!animated) { remove(); return }
        clock.show(false, SystemClock.uptimeMillis())
        removeWhenGone = true
        schedule()
    }

    fun relayout() {
        if (!attached) return
        fitScreen()
        try { wm.updateViewLayout(view, params) } catch (e: Exception) { Log.w(TAG, "edge rim update failed", e) }
    }

    private fun fitScreen() {
        if (Build.VERSION.SDK_INT >= 30) {
            val b = wm.currentWindowMetrics.bounds
            params.width = b.width()
            params.height = b.height()
            if (Build.VERSION.SDK_INT >= 31) {
                val insets = wm.currentWindowMetrics.windowInsets
                fun r(pos: Int) = insets.getRoundedCorner(pos)?.radius ?: 0
                view.corner = maxOf(
                    r(RoundedCorner.POSITION_TOP_LEFT), r(RoundedCorner.POSITION_TOP_RIGHT),
                    r(RoundedCorner.POSITION_BOTTOM_RIGHT), r(RoundedCorner.POSITION_BOTTOM_LEFT),
                )
            }
        } else {
            params.width = WindowManager.LayoutParams.MATCH_PARENT
            params.height = WindowManager.LayoutParams.MATCH_PARENT
        }
    }

    private fun remove() {
        if (scheduled) Choreographer.getInstance().removeFrameCallback(frame)
        scheduled = false
        removeWhenGone = false
        try { wm.removeView(view) } catch (_: Exception) {}
    }

    private fun schedule() {
        if (scheduled || !attached) return
        scheduled = true
        Choreographer.getInstance().postFrameCallback(frame)
    }

    private fun onFrame() {
        scheduled = false
        if (!attached) return
        val now = SystemClock.uptimeMillis()
        if (removeWhenGone && clock.gone(now)) { remove(); return }
        val animating = clock.animating(now, view.drifts)
        if (!animating || now - drawnAt >= EdgeBeamSpec.FRAME_MS) {
            clock.frame(now)
            view.show(clock.fadeNow, clock.stillNow, clock.phase)
            drawnAt = now
        }
        if (animating) schedule() else clock.rest()
    }

    private class BeamView(context: Context) : View(context) {
        private var dark = true
        private var seed = 0
        private var looked = false
        private var fade = 0f
        private var still = 0f
        private var phase = 0.0

        var travels = true
            set(value) {
                if (value == field) return
                field = value
                if (width > 0) build(width, height)
            }

        var corner = 0
            set(value) {
                if (value == field) return
                field = value
                if (width > 0) build(width, height)
            }

        private val blurred = Build.VERSION.SDK_INT >= 28

        private val density = resources.displayMetrics.density
        private val band = Path()
        private val ring = Path()
        private val line = Path()
        private val rimPaint = Paint(Paint.ANTI_ALIAS_FLAG)
        private val bandPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.STROKE }
        private val linePaint = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.STROKE }
        private val core = Path()
        private val corePaint = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.STROKE }
        private val lumps = FloatArray(EdgeRim.COUNT * EdgeRim.STRIDE)
        private var perimeter = 0f
        private val rim: Shader? = if (Build.VERSION.SDK_INT >= 33) RimShader.create() else null

        val drifts: Boolean get() = rim != null

        init {
            importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_NO
        }

        fun setLook(dark: Boolean, seed: Int) {
            if (looked && dark == this.dark && seed == this.seed) return
            looked = true
            this.dark = dark
            this.seed = seed
            if (width > 0) build(width, height)
            invalidate()
        }

        fun show(fade: Float, still: Float, phase: Double) {
            this.fade = fade
            this.still = still
            this.phase = phase
            val shader = rim
            if (shader != null && Build.VERSION.SDK_INT >= 33) RimShader.frame(shader, phase, perimeter, density, still, lumps)
            invalidate()
        }

        override fun onSizeChanged(w: Int, h: Int, oldw: Int, oldh: Int) {
            if (w > 0 && h > 0) build(w, h)
        }

        private fun build(w: Int, h: Int) {
            val palette = EdgeBeamPalette.edge(seed, dark)
            val p = EdgeBeamSpec.preset(dark)
            val r = EdgeBeamSpec.cornerPx(corner.takeIf { it > 0 }, density)
            val widthPx = EdgeBeamSpec.WIDTH_DP * density
            val linePx = EdgeBeamSpec.LINE_DP * density
            val corePx = EdgeBeamSpec.CORE_DP * density
            val screen = RectF(0f, 0f, w.toFloat(), h.toFloat())
            perimeter = EdgeRim.perimeter(w.toFloat(), h.toFloat(), r)
            if (Build.VERSION.SDK_INT >= 33) {
                val shader = rim
                if (shader != null) {
                    val reach = EdgeBeamSpec.REACH * widthPx
                    band.reset()
                    band.fillType = Path.FillType.EVEN_ODD
                    band.addRoundRect(screen, r, r, Path.Direction.CW)
                    band.addRect(inset(screen, reach), Path.Direction.CW)
                    val bloomPx = EdgeBeamSpec.BLOOM_DP * density
                    RimShader.look(shader, w, h, r, widthPx, linePx, corePx, bloomPx, reach, p, dark, travels, palette)
                    RimShader.frame(shader, phase, perimeter, density, still, lumps)
                    rimPaint.shader = shader
                    return
                }
            }
            val colours = IntArray(palette.size + 1) { palette[it % palette.size] }
            ring.reset()
            ring.addRoundRect(screen, r, r, Path.Direction.CW)
            line.reset()
            line.addRoundRect(inset(screen, linePx / 2), r - linePx / 2, r - linePx / 2, Path.Direction.CW)
            linePaint.strokeWidth = linePx
            linePaint.shader = SweepGradient(w / 2f, h / 2f, colours, null)
            core.reset()
            core.addRoundRect(inset(screen, corePx / 2), r - corePx / 2, r - corePx / 2, Path.Direction.CW)
            corePaint.strokeWidth = corePx
            corePaint.shader = SweepGradient(w / 2f, h / 2f, colours, null)
            if (blurred) {
                bandPaint.strokeWidth = 2 * widthPx
                bandPaint.shader = SweepGradient(w / 2f, h / 2f, colours, null)
                bandPaint.maskFilter = BlurMaskFilter(widthPx, BlurMaskFilter.Blur.NORMAL)
            }
        }

        override fun onDraw(canvas: Canvas) {
            if (fade <= 0f || width == 0) return
            val p = EdgeBeamSpec.preset(dark)
            if (rim != null) {
                draw(canvas, band, rimPaint, fade)
                return
            }
            if (blurred) {
                draw(canvas, ring, bandPaint, p.rim / (1f + EdgeBeamSpec.BEAM_GAIN) * fade * (1f - still))
                draw(canvas, core, corePaint, p.core * EdgeBeamSpec.CORE_REST * fade * (1f - still))
                draw(canvas, line, linePaint, p.line * fade * still)
            } else {
                draw(canvas, line, linePaint, p.line * fade)
            }
        }

        private fun draw(canvas: Canvas, path: Path, paint: Paint, alpha: Float) {
            if (alpha <= ALPHA_FLOOR) return
            paint.alpha = (alpha.coerceIn(0f, 1f) * 255).roundToInt()
            canvas.drawPath(path, paint)
        }

        private fun inset(r: RectF, by: Float) = RectF(r.left + by, r.top + by, r.right - by, r.bottom - by)
    }

    @RequiresApi(33)
    private object RimShader {
        fun create(): Shader? = try {
            RuntimeShader(AGSL)
        } catch (e: IllegalArgumentException) {
            Log.w(TAG, "edge rim shader refused", e)
            null
        }

        fun look(
            s: Shader, w: Int, h: Int, radius: Float, width: Float, line: Float, core: Float, bloom: Float, reach: Float,
            p: EdgeBeamSpec.Preset, dark: Boolean, travels: Boolean, palette: IntArray,
        ) {
            s as RuntimeShader
            val perimeter = EdgeRim.perimeter(w.toFloat(), h.toFloat(), radius)
            s.setFloatUniform("size", w.toFloat(), h.toFloat())
            s.setFloatUniform("radius", radius)
            s.setFloatUniform("width", width)
            s.setFloatUniform("line", line)
            s.setFloatUniform("core", core)
            s.setFloatUniform("reach", reach)
            s.setFloatUniform("peaks", p.rim, p.line, p.core, EdgeBeamSpec.CORE_REST)
            s.setFloatUniform("bloom", bloom, p.bloom)
            s.setFloatUniform("bloomRest", EdgeBeamSpec.BLOOM_REST)
            s.setFloatUniform("uneven", EdgeBeamSpec.UNEVEN)
            s.setFloatUniform("maxThick", EdgeRim.MAX_THICKNESS)
            s.setFloatUniform("gain", EdgeBeamSpec.BEAM_GAIN)
            s.setFloatUniform("whiten", if (dark) EdgeBeamSpec.CORE_WHITEN else 0f)
            s.setFloatUniform("beamOn", if (travels) 1f else 0f)
            s.setFloatUniform("sigma", perimeter * EdgeBeamSpec.BEAM_SHARE)
            s.setFloatUniform("perimeter", perimeter)
            val rgb = FloatArray(palette.size * 4)
            palette.forEachIndexed { i, c ->
                rgb[i * 4] = (c shr 16 and 0xFF) / 255f
                rgb[i * 4 + 1] = (c shr 8 and 0xFF) / 255f
                rgb[i * 4 + 2] = (c and 0xFF) / 255f
                rgb[i * 4 + 3] = 1f
            }
            s.setFloatUniform("palette", rgb)
        }

        fun frame(s: Shader, phase: Double, perimeter: Float, density: Float, still: Float, lumps: FloatArray) {
            s as RuntimeShader
            EdgeRim.lumps(phase, perimeter, density, lumps)
            s.setFloatUniform("lumps", lumps)
            s.setFloatUniform("head", EdgeFlow.head(phase, perimeter))
            s.setFloatUniform("hue", EdgeFlow.hue(phase))
            s.setFloatUniform("still", still)
        }

        private const val AGSL = """
uniform float2 size;
uniform float radius;
uniform float width;
uniform float line;
uniform float core;
uniform float2 bloom;
uniform float bloomRest;
uniform float uneven;
uniform float maxThick;
uniform float reach;
uniform float4 peaks;
uniform float gain;
uniform float whiten;
uniform float beamOn;
uniform float sigma;
uniform float perimeter;
uniform float head;
uniform float hue;
uniform float still;
uniform float4 lumps[7];
uniform float4 palette[9];

float perimeterAt(float2 p, float2 h, float r) {
    float ex = max(h.x - r, 0.0);
    float ey = max(h.y - r, 0.0);
    float arc = 1.5707963 * r;
    float ax = abs(p.x);
    float ay = abs(p.y);
    if (ax > ex && ay > ey) {
        float2 v = p - float2(sign(p.x) * ex, sign(p.y) * ey);
        float a = 0.0;
        float base = 0.0;
        if (p.x >= 0.0 && p.y < 0.0) { a = atan(v.x, -v.y); base = ex; }
        else if (p.x >= 0.0) { a = atan(v.y, v.x); base = ex + arc + 2.0 * ey; }
        else if (p.y >= 0.0) { a = atan(-v.x, v.y); base = 3.0 * ex + 2.0 * arc + 2.0 * ey; }
        else { a = atan(-v.y, -v.x); base = 3.0 * ex + 3.0 * arc + 4.0 * ey; }
        return base + r * clamp(a, 0.0, 1.5707963);
    }
    bool side = ax > ex ? true : (ay > ey ? false : (h.x - ax) < (h.y - ay));
    if (side) {
        return p.x >= 0.0 ? ex + arc + (p.y + ey) : 3.0 * ex + 3.0 * arc + 2.0 * ey + (ey - p.y);
    }
    return p.y < 0.0 ? (p.x >= 0.0 ? p.x : perimeter + p.x) : ex + 2.0 * arc + 2.0 * ey + (ex - p.x);
}

half4 main(float2 xy) {
    float2 h = size * 0.5;
    float2 p = xy - h;
    float2 q = abs(p) - (h - radius);
    float inset = max(-(length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - radius), 0.0);
    if (inset > reach) return half4(0.0);
    float s = perimeterAt(p, h, radius);
    float t = 0.08;
    for (int i = 0; i < 7; i++) {
        float ds = s - lumps[i].x;
        ds -= perimeter * floor(ds / perimeter + 0.5);
        float k = ds / lumps[i].y;
        t += lumps[i].z * exp(-k * k);
    }
    float beam = 0.0;
    for (int b = 0; b < 2; b++) {
        float ds = s - head - perimeter * 0.5 * float(b);
        ds -= perimeter * floor(ds / perimeter + 0.5);
        float k = ds / sigma;
        beam += exp(-k * k);
    }
    beam = min(beam, 1.0) * beamOn * (1.0 - still);
    float rimK = inset / (width * min(1.0 + uneven * (max(t / 1.0498, 0.04) - 1.0), maxThick));
    float lineK = inset / line;
    float coreK = inset / core;
    float rimA = mix(exp(-rimK * rimK) * peaks.x * (1.0 + gain * beam) / (1.0 + gain), exp(-lineK * lineK) * peaks.y, still);
    float coreA = exp(-coreK * coreK) * peaks.z * mix(peaks.w, 1.0, beam) * (1.0 - still);
    float bloomK = inset / bloom.x;
    rimA = (1.0 - (1.0 - rimA) * (1.0 - exp(-bloomK * bloomK) * bloom.y * mix(bloomRest, 1.0, beam) * (1.0 - still)))
        * (1.0 - smoothstep(reach * 0.8, reach, inset));
    float u = s / perimeter * 9.0 + hue;
    u -= 9.0 * floor(u / 9.0);
    float fu = floor(u);
    int i0 = int(fu);
    float m = u - fu;
    m = m * m * (3.0 - 2.0 * m);
    float4 c0 = palette[0];
    float4 c1 = palette[0];
    for (int j = 0; j < 9; j++) {
        if (j == i0) c0 = palette[j];
        if (j == i0 + 1) c1 = palette[j];
    }
    float3 rgb = mix(c0.rgb, c1.rgb, m);
    float3 coreRgb = mix(rgb, float3(1.0), whiten * beam);
    float a = coreA + rimA * (1.0 - coreA);
    return half4(half3(coreRgb * coreA + rgb * rimA * (1.0 - coreA)), half(a));
}
"""
    }

    companion object {
        private const val TAG = "DshA11y"
        private const val ALPHA_FLOOR = 0.004f
    }
}
