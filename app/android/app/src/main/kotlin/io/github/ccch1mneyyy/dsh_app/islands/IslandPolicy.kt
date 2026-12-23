package io.github.ccch1mneyyy.dsh_app.islands

object IslandPolicy {
    const val TRIM_LOW = 10

    const val TRIM_COMPLETE = 80

    fun textZoom(percent: Int): Int = percent.coerceIn(50, 300)

    fun forwardsTrim(level: Int): Boolean = level >= TRIM_LOW && level != 20

    fun webViewId(raw: Any?): Long? = when (raw) {
        is Int -> raw.toLong()
        is Long -> raw
        else -> null
    }
}
