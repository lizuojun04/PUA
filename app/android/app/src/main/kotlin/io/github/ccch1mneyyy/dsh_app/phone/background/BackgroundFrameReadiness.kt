package io.github.ccch1mneyyy.dsh_app.phone.background

internal object BackgroundFrameReadiness {
    const val CAPTURE_TIMEOUT_MS = 2_500L
    const val RETRY_WAIT_MS = 200L

    enum class Next { READY, RETRY, NOT_READY }

    fun next(black: Boolean, attempt: Int, remainingMs: Long): Next = when {
        !black -> Next.READY
        attempt == 0 && remainingMs > 0 -> Next.RETRY
        else -> Next.NOT_READY
    }

    fun retryWaitMs(remainingMs: Long): Long = minOf(RETRY_WAIT_MS, remainingMs.coerceAtLeast(0))
}
