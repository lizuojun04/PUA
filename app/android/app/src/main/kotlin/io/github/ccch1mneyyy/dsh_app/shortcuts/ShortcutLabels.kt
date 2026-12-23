package io.github.ccch1mneyyy.dsh_app.shortcuts

internal object ShortcutLabels {
    const val SHORT = 10
    const val LONG = 25

    fun short(title: String): String = clip(title, SHORT)

    fun long(title: String): String = clip(title, LONG)

    fun clip(title: String, max: Int): String {
        val text = title.replace(Regex("\\s+"), " ").trim()
        val count = text.codePointCount(0, text.length)
        if (count <= max) return text
        val end = text.offsetByCodePoints(0, max - 1)
        return text.substring(0, end).trimEnd() + "…"
    }
}
