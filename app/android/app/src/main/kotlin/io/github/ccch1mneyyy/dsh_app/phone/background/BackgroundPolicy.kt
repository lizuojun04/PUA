package io.github.ccch1mneyyy.dsh_app.phone.background


object BackgroundPolicy {
    enum class Viewport(val preset: String, val width: Int, val height: Int) {
        PORTRAIT("portrait", 720, 1600), LANDSCAPE("landscape", 1600, 720);
        companion object {
            fun parse(value: Any?): Viewport? = entries.firstOrNull { it.preset == value }
        }
    }

    const val MIN_SDK = 34

    enum class Unready { OFF, ANDROID, SWITCHING, CHANNEL, UNKNOWN_MODE }

    fun unready(mode: String, androidOk: Boolean, switching: Boolean, channelReason: String?): Unready? = when {
        mode == "off" -> Unready.OFF
        mode !in setOf("shizuku", "sui", "root", "adb") -> Unready.UNKNOWN_MODE
        !androidOk -> Unready.ANDROID
        switching -> Unready.SWITCHING
        channelReason != null -> Unready.CHANNEL
        else -> null
    }

    data class Capacity(val effective: Int, val reason: String?)

    fun capacity(mode: String, androidOk: Boolean, busy: Boolean, peerLimit: Int, configured: Int): Capacity = when {
        mode == "off" -> Capacity(0, "off")
        !androidOk -> Capacity(0, "unsupported")
        busy -> Capacity(0, "busy")
        peerLimit <= 0 -> Capacity(0, "connectionRequired")
        peerLimit < configured -> Capacity(peerLimit, "transportSerial")
        else -> Capacity(configured, null)
    }

    fun displaySize(shortSide: Int, aspectW: Int, aspectH: Int): IntArray {
        val short = (shortSide / 2 * 2).coerceIn(360, 1080)
        val w = minOf(aspectW, aspectH).coerceAtLeast(1)
        val h = maxOf(aspectW, aspectH).coerceAtLeast(1)
        var long = (short.toLong() * h / w).toInt()
        long = (long / 2 * 2).coerceIn(short, short * 3)
        return intArrayOf(short, long)
    }

    fun mustHandBack(secure: Boolean, locked: Boolean): Boolean = secure || locked

    fun needsConfirm(flags: Int, label: String, submit: Boolean, firstInApp: Boolean): Boolean {
        if (firstInApp) return true
        if (submit) return true
        if (flags and Proto.FLAG_SENSITIVE != 0) return true
        return BackgroundTree.isSensitiveLabel(label)
    }
}
