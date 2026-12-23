package io.github.ccch1mneyyy.dsh_app.launch

import io.github.ccch1mneyyy.dsh_app.runtime.RuntimeController

internal object LaunchEngine {
    fun cold(runningAtLaunch: Boolean, started: Boolean?, phaseNow: String?): Boolean =
        !runningAtLaunch && (started ?: (phaseNow == RuntimeController.Phase.STARTING.wire))
}

internal object LaunchGeometry {
    const val ICON_DP = 160f

    private const val SPLASH_DPI_SCALE = 160f / 108f * 1.2f

    fun iconPx(density: Float): Int {
        val f = ICON_DP * density
        val px = (f + 0.5f).toInt()
        return if (px == 0 && f > 0f) 1 else px
    }

    fun iconDpi(sdk: Int, densityDpi: Int): Int =
        if (sdk >= SPLASH_SDK) (0.5f + SPLASH_DPI_SCALE * densityDpi).toInt() else densityDpi

    fun centred(extent: Int, size: Int): Int = (extent - size) / 2

    fun relative(
        iconLeft: Int,
        iconTop: Int,
        iconWidth: Int,
        iconHeight: Int,
        viewLeft: Int,
        viewTop: Int,
        density: Float,
    ): List<Double> = listOf(
        (iconLeft - viewLeft) / density.toDouble(),
        (iconTop - viewTop) / density.toDouble(),
        iconWidth / density.toDouble(),
        iconHeight / density.toDouble(),
    )

    fun inPlace(left: Int, top: Int, width: Int, height: Int, viewWidth: Int, viewHeight: Int, iconPx: Int): Boolean =
        iconPx > 0 && width == iconPx && height == iconPx &&
            left == centred(viewWidth, iconPx) && top == centred(viewHeight, iconPx)

    const val SPLASH_SDK = 31

    fun sinceStart(processStart: Long?, mark: Long): Long? {
        if (processStart == null || processStart <= 0 || mark < processStart) return null
        val ms = mark - processStart
        return if (ms < LAUNCH_WINDOW_MS) ms else null
    }

    fun line(marks: Map<String, Long>): String? {
        if (marks.isEmpty()) return null
        val parts = marks.entries.joinToString(", ") { (name, ms) -> "${label(name)} $ms ms" }
        return "[dsh-app] launch: $parts"
    }

    private fun label(name: String) = when (name) {
        "firstFrame" -> "first frame"
        "handedOver" -> "handed over"
        "ready" -> "ready"
        "gone" -> "gone"
        else -> name
    }

    private const val LAUNCH_WINDOW_MS = 30_000L
}
