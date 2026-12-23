package io.github.ccch1mneyyy.dsh_app.phone.background

internal object SwipeGeometry {
    fun steps(duration: Int): Int = (duration / 16).coerceAtLeast(1)

    fun coordinate(start: Int, end: Int, step: Int, steps: Int): Int =
        (start + (end - start) * (step.toFloat() / steps)).toInt()
}
