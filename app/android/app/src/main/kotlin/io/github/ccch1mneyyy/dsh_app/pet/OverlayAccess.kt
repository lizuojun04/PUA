package io.github.ccch1mneyyy.dsh_app.pet

enum class OverlayHost { ACCESSIBILITY, APPLICATION, NONE }

enum class OverlayPermission(val wire: String) {
    ACCESSIBILITY("accessibility"),
    GRANTED("granted"),
    BLOCKED("blocked"),
    DENIED("denied"),
}

enum class AddResult { OK, FAILED }

object OverlayAccess {
    fun permission(
        a11yConnected: Boolean, canDraw: Boolean, lastAdd: AddResult?, a11yFailed: Boolean = false,
    ): OverlayPermission = when {
        a11yFailed && !canDraw -> OverlayPermission.DENIED
        a11yConnected -> OverlayPermission.ACCESSIBILITY
        lastAdd == AddResult.OK -> OverlayPermission.GRANTED
        lastAdd == AddResult.FAILED -> if (canDraw) OverlayPermission.BLOCKED else OverlayPermission.DENIED
        canDraw -> OverlayPermission.GRANTED
        else -> OverlayPermission.DENIED
    }

    fun host(a11yConnected: Boolean, lastAdd: AddResult?, a11yFailed: Boolean = false, canDraw: () -> Boolean = { false }): OverlayHost = when {
        a11yConnected && !a11yFailed -> OverlayHost.ACCESSIBILITY
        a11yFailed && !canDraw() -> OverlayHost.NONE
        lastAdd == AddResult.FAILED -> OverlayHost.NONE
        else -> OverlayHost.APPLICATION
    }

    fun retry(lastAdd: AddResult?, failedAt: Long, now: Long, canDraw: Boolean, canDrawChanged: Boolean): Boolean =
        lastAdd != AddResult.FAILED || canDrawChanged || (canDraw && now - failedAt >= RETRY_MS)

    const val RETRY_MS = 60_000L
}

internal class AccessibilityOverlayRetry {
    private var connection: Any? = null
    private var failedAt: Long? = null

    fun failed(service: Any, now: Long) {
        connection = service
        failedAt = now
    }

    fun remaining(service: Any?, now: Long): Long? {
        if (connection !== service) {
            connection = service
            failedAt = null
        }
        return failedAt?.let { (OverlayAccess.RETRY_MS - (now - it)).takeIf { delay -> delay > 0 } }
    }
}
