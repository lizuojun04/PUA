package io.github.ccch1mneyyy.dsh_app.pet

import android.animation.Animator
import android.animation.AnimatorListenerAdapter
import android.animation.ValueAnimator
import android.os.Handler
import android.view.animation.LinearInterpolator
import android.view.animation.PathInterpolator
import kotlin.random.Random

internal class EdgePeek(
    private val main: Handler,
    private val canPeek: () -> Boolean,
    private val onLook: (Boolean) -> Unit,
    private val onMove: () -> Unit,
    private val random: Random = Random.Default,
) {
    var out = 0f
        private set
    private var anim: ValueAnimator? = null
    private val next = Runnable { peek() }

    private var waiting = false

    fun schedule() {
        main.removeCallbacks(next)
        waiting = true
        main.postDelayed(next, random.nextLong(WAIT_MIN_MS, WAIT_MAX_MS))
    }

    fun keepUp() {
        if (!waiting && anim == null) schedule()
    }

    fun stop() {
        main.removeCallbacks(next)
        waiting = false
        anim?.cancel()
        anim = null
        out = 0f
    }

    private fun peek() {
        waiting = false
        if (!canPeek()) return schedule()
        val hold = random.nextLong(HOLD_MIN_MS, HOLD_MAX_MS).toFloat()
        val total = OUT_MS + hold + BACK_MS
        var looking = true
        onLook(true)
        anim = ValueAnimator.ofFloat(0f, total).apply {
            duration = total.toLong()
            interpolator = LinearInterpolator()
            addUpdateListener { a ->
                val ms = a.animatedValue as Float
                out = when {
                    ms < OUT_MS -> EASE.getInterpolation(ms / OUT_MS)
                    ms < OUT_MS + hold -> 1f
                    else -> 1f - EASE.getInterpolation(((ms - OUT_MS - hold) / BACK_MS).coerceAtMost(1f))
                }
                if (looking && ms >= OUT_MS + hold) {
                    looking = false
                    onLook(false)
                }
                onMove()
            }
            addListener(object : AnimatorListenerAdapter() {
                private var cancelled = false
                override fun onAnimationCancel(animation: Animator) { cancelled = true }
                override fun onAnimationEnd(animation: Animator) {
                    if (anim !== animation) return
                    anim = null
                    out = 0f
                    if (!cancelled) schedule()
                }
            })
            start()
        }
    }

    private companion object {
        const val WAIT_MIN_MS = 8_000L
        const val WAIT_MAX_MS = 20_000L
        const val HOLD_MIN_MS = 1_400L
        const val HOLD_MAX_MS = 2_600L
        const val OUT_MS = 480f
        const val BACK_MS = 560f
        val EASE = PathInterpolator(0.2f, 0f, 0f, 1f)
    }
}
