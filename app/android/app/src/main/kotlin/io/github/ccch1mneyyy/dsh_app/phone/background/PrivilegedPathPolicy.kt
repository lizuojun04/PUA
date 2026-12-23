package io.github.ccch1mneyyy.dsh_app.phone.background

object PrivilegedPathPolicy {
    val modes = listOf("off", "shizuku", "sui", "root", "adb")

    fun canonicalMode(requested: String, provider: String?): String? = when {
        requested !in modes -> null
        requested == "shizuku" && provider == "sui" -> "sui"
        else -> requested
    }

    fun legacyMode(mode: String): String = when (mode) {
        "sui" -> "shizuku"
        "shizuku", "adb" -> mode
        else -> "off"
    }

    fun legacyReady(mode: String, ready: Boolean): Boolean = legacyMode(mode) != "off" && ready

    fun legacyReason(mode: String, actualReason: String?, rootCompatibilityReason: String): String? =
        if (mode == "root" && actualReason == null) rootCompatibilityReason else actualReason

    fun closesOnInterrupt(starter: String): Boolean = starter != "root"

    fun sharesGrantChannel(mode: String, via: String): Boolean = when (via) {
        "shizuku", "sui" -> mode == "shizuku" || mode == "sui"
        "adb" -> mode == "adb"
        else -> false
    }

    fun recommended(
        mode: String,
        ready: Boolean,
        androidOk: Boolean,
        provider: String?,
        sharedRunning: Boolean,
        sharedGranted: Boolean,
        rootSelected: Boolean,
        rootConnected: Boolean,
        adbPaired: Boolean,
        wirelessDebugging: Boolean?,
    ): String {
        if (!androidOk) return "off"
        if (ready && mode != "off") return mode
        val shared = if (provider == "sui") "sui" else "shizuku"
        return when {
            sharedRunning && sharedGranted -> shared
            rootSelected && rootConnected -> "root"
            adbPaired && wirelessDebugging != false -> "adb"
            sharedRunning -> shared
            else -> "off"
        }
    }
}
