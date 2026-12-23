package io.github.ccch1mneyyy.dsh_app.runtime

internal class NetworkAccess {
    class Watch

    private var activeWatch: Watch? = null
    private var blocked = false
    private var since: Long? = null

    val isBlocked: Boolean
        @Synchronized get() = blocked

    val blockedAt: Long?
        @Synchronized get() = since

    @Synchronized
    fun startWatch(): Watch = Watch().also {
        activeWatch = it
        blocked = false
    }

    @Synchronized
    fun isCurrent(watch: Watch): Boolean = activeWatch === watch

    @Synchronized
    fun onBlocked(watch: Watch, nowBlocked: Boolean, inForeground: Boolean, now: Long = System.currentTimeMillis()): String? {
        if (activeWatch !== watch || nowBlocked == blocked) return null
        blocked = nowBlocked
        if (nowBlocked) since = now
        val where = if (inForeground) "app in foreground" else "app in background"
        return if (nowBlocked) {
            "[dsh-app] the system blocked this app's network ($where); engine requests fail until it is lifted"
        } else {
            "[dsh-app] the system lifted the network block ($where)"
        }
    }

    @Synchronized
    fun reset(watch: Watch) {
        if (activeWatch !== watch) return
        activeWatch = null
        blocked = false
    }

    companion object {
        private const val DATA_SAVER_OFF = 1
        private const val DATA_SAVER_EXEMPT = 2
        private const val DATA_SAVER_ON = 3

        fun policyLine(batteryExempt: Boolean, dataSaverStatus: Int, notifications: Boolean): String {
            val dataSaver = when (dataSaverStatus) {
                DATA_SAVER_OFF -> "off"
                DATA_SAVER_EXEMPT -> "on, app exempt"
                DATA_SAVER_ON -> "on"
                else -> "unknown"
            }
            return "[dsh-app] background policy: battery optimization ${if (batteryExempt) "off" else "on"}, " +
                "data saver $dataSaver, notifications ${if (notifications) "on" else "off"}"
        }
    }
}
