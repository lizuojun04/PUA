package io.github.ccch1mneyyy.dsh_app.phone.a11y

internal object WindowContent {
    enum class RootGap { FRONT, PARTIAL }

    fun rootGap(readableWindows: List<UiWindow>): RootGap =
        if (readableWindows.isEmpty()) RootGap.FRONT else RootGap.PARTIAL

    fun unavailable(hidden: Boolean, unreadable: Boolean, windows: List<UiWindow>): Boolean =
        hidden || unreadable || windows.isEmpty()

    fun usable(root: UiNode?): Boolean {
        if (root == null) return false
        if (root.bounds.isEmpty) return root.children.any(::usable)
        if (!root.text.isNullOrBlank() || !root.desc.isNullOrBlank() || !root.hint.isNullOrBlank() ||
            root.clickable || root.longClickable || root.editable || root.scrollable || root.checkable ||
            root.rangeCurrent != null
        ) return true
        if (root.children.any(::usable)) return true
        val cls = root.className.substringAfterLast('.')
        if (root.children.isNotEmpty() || cls.isEmpty() || cls == "View" || cls == "ViewGroup" ||
            cls == "DecorView" || cls == "ComposeView" || cls == "AndroidComposeView" || cls.endsWith("Layout")
        ) return false
        if (cls.endsWith("SurfaceView") || cls == "TextureView" || cls.endsWith("WebView") || cls == "ImageView") return true
        return !root.className.startsWith("android.") && !root.className.startsWith("androidx.") &&
            !root.className.startsWith("com.android.")
    }

    fun keyboardShown(windowTypes: List<Int>?, inputMethodType: Int): Boolean? =
        windowTypes?.takeIf { it.isNotEmpty() }?.any { it == inputMethodType }
}

internal object ScreenshotClock {
    fun wallTime(timestamp: Long, uptimeMillis: Long, wallTimeMillis: Long): Long =
        wallTimeMillis - (uptimeMillis - timestamp)
}
