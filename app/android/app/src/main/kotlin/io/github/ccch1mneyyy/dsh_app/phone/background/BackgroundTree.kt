package io.github.ccch1mneyyy.dsh_app.phone.background

import io.github.ccch1mneyyy.dsh_app.phone.SafetyRules
import io.github.ccch1mneyyy.dsh_app.phone.SensitiveWords
import java.security.MessageDigest
import java.util.Base64


enum class Region { TOP, MIDDLE, BOTTOM }

data class ElementBounds(val left: Int, val top: Int, val right: Int, val bottom: Int)

data class Element(
    val id: Int,
    val role: String,
    val label: String,
    val region: Region,
    val indent: Int = 0,
    val states: List<String> = emptyList(),
    val sensitive: Boolean = false,
    val isNew: Boolean = false,
    val packageName: String? = null,
    val isPassword: Boolean = false,
    val isSecretField: Boolean = false,
    val isEditable: Boolean = false,
    val viewId: String? = null,
    val isScrollable: Boolean = false,
    val bounds: ElementBounds? = null,
    val inputLabel: String? = null,
    val isSearchField: Boolean = false,
    val nativeWindowId: Int? = null,
    val nativeBounds: ElementBounds? = null,
    val nativeChecked: Boolean? = null,
    val nativeLabelHash: String? = null,
    val nativeIdentityCount: Int? = null,
    val nativeCaptureComplete: Boolean = false,
    val nativeClassName: String? = null,
    internal val selectorRecordable: Boolean? = null,
    internal val selectorResolved: io.github.ccch1mneyyy.dsh_app.phone.runtime.PlanSelector.Literal? = null,
    internal val selectorResolvedRecordable: Boolean? = null,
)

object BackgroundTree {
    internal const val COMPACT_ELEMENT_LIMIT = 120
    const val LINE_CAP = 60
    const val SCREEN_CAP = 3000
    const val DETAIL_TEXT_BYTES = 32 * 1024
    const val DETAIL_PARCEL_BYTES = 128 * 1024

    internal fun detailPrefixCount(elements: List<Element>): Int {
        var textBytes = 1024L
        var wireBytes = 1024L
        for ((index, element) in elements.take(600).withIndex()) {
            val strings = listOf(element.role, element.label, element.viewId.orEmpty(), element.inputLabel.orEmpty()) +
                listOfNotNull(element.nativeLabelHash) + element.states
            if (strings.any { it.length > 4096 }) return index
            val nextWire = strings.sumOf { it.toByteArray(Charsets.UTF_8).size.toLong() + it.length * 2L + 16 } + 64
            val nextText = renderLine(element).toByteArray(Charsets.UTF_8).size.toLong() + 8
            if (wireBytes + nextWire > 96 * 1024 || textBytes + nextText > DETAIL_TEXT_BYTES) return index
            wireBytes += nextWire
            textBytes += nextText
        }
        return minOf(elements.size, 600)
    }

    internal data class WindowSelection(val index: Int, val scanOrder: List<Int>)

    internal fun selectApplicationWindow(packages: List<String?>, target: String): WindowSelection? {
        val index = packages.indexOfFirst { it == target }
        if (index < 0) return null
        return WindowSelection(index, listOf(index) + packages.indices.filter { it != index })
    }

    fun isSensitiveLabel(label: String): Boolean = SensitiveWords.confirmHit(label, null) != null

    fun isSecretHint(text: String): Boolean = SensitiveWords.secretHit(text, null, null) != null

    fun label(text: String, name: String, filled: Boolean, password: Boolean, secret: Boolean): String = when {
        password -> ""
        secret -> cap(if (filled) "$name ${SafetyRules.MASK}".trim() else name)
        else -> redact(cap(text))
    }

    fun labelHash(text: String, name: String, filled: Boolean, password: Boolean, secret: Boolean): String {
        val full = when {
            password -> ""
            secret -> if (filled) "$name ${SafetyRules.MASK}".trim() else name
            else -> text
        }
        val clean = redact(full.replace('\n', ' ').replace('\r', ' ').trim())
        val digest = MessageDigest.getInstance("SHA-256")
        for (char in clean) {
            digest.update((char.code ushr 8).toByte())
            digest.update(char.code.toByte())
        }
        return Base64.getEncoder().encodeToString(digest.digest())
    }

    fun inputLabel(description: String?, hint: String?, text: String?, showingHint: Boolean, viewId: String?): String? {
        val name = sequenceOf(description, hint, text.takeIf { showingHint },
            viewId?.substringAfterLast(":id/")?.substringAfterLast('/'))
            .firstOrNull { !it.isNullOrBlank() } ?: return null
        return cap(redact(name)).takeIf { it.isNotBlank() }
    }

    fun redact(text: String): String {
        var out = text
        out = Regex("(?<!\\d)\\d{17}[\\dXx](?!\\d)").replace(out) { m ->
            // l10n:keep model screen format and matchers
            "«身份证 ****" + m.value.takeLast(4) + "»"
        }
        out = Regex("(?<!\\d)(?:\\d[ -]?){12,18}\\d(?!\\d)").replace(out) { m ->
            val digits = m.value.filter(Char::isDigit)
            // l10n:keep model screen format and matchers
            "«银行卡 ****" + digits.takeLast(4) + "»"
        }
        return out
    }

    fun cap(text: String, max: Int = LINE_CAP): String {
        val clean = text.replace('\n', ' ').replace('\r', ' ').trim()
        if (clean.length <= max) return clean
        var end = max - 1
        if (end > 0 && Character.isHighSurrogate(clean[end - 1]) && Character.isLowSurrogate(clean[end])) end--
        return clean.take(end) + "…"
    }

    fun render(
        screenId: String,
        appLabel: String?,
        portrait: Boolean,
        keyboardUp: Boolean,
        elements: List<Element>,
        background: Boolean,
        poorTree: Boolean,
        overflow: Int? = null,
        detailed: Boolean = false,
        treeComplete: Boolean? = null,
        omittedByHost: Int = 0,
    ): String {
        val header = buildString {
            // l10n:keep model screen format and matchers
            append("屏幕 ").append(screenId)
            // l10n:keep model screen format and matchers
            if (background) append(" · 后台屏")
            appLabel?.let { append(" · ").append(it) }
            // l10n:keep model screen format and matchers
            append(" · ").append(if (portrait) "竖屏" else "横屏")
            // l10n:keep model screen format and matchers
            append(" · ").append(if (keyboardUp) "键盘弹出" else "键盘收起")
            // l10n:keep model screen format and matchers
            append(" · 共 ").append(elements.size).append(" 项")
        }
        val lines = ArrayList<String>()
        lines.add(header)
        // l10n:keep model screen format and matchers
        if (poorTree) lines.add("（本页文字信息不足，可能是游戏、画布或小程序）")
        var lastRegion: Region? = null
        for (e in elements) {
            if (e.region != lastRegion) {
                lines.add(regionLabel(e.region))
                lastRegion = e.region
            }
            lines.add(renderLine(e))
        }
        val totalOverflow = overflow?.toLong()?.plus(omittedByHost)
        // l10n:keep-begin bounded observation facts for the model and legacy consumer
        if (background) {
            val scan = when (treeComplete) {
                true -> "树扫描完整"
                false -> "树扫描未完整"
                null -> "树扫描未知"
            }
            val omitted = when {
                totalOverflow == null && omittedByHost > 0 -> "至少 $omittedByHost 项已读元素未列出，总数未知"
                totalOverflow == null -> "已读元素省略数未知"
                totalOverflow > 0 -> "另有 $totalOverflow 项已读元素未列出"
                else -> "已读元素全列出"
            }
            lines.add("（$scan；$omitted）")
        }
        if (totalOverflow != null && totalOverflow > 0) {
            if (detailed) lines.add("（本次已读取的元素中另有 $totalOverflow 项未列出；未列出的元素没有可用编号）")
            else if (!background) lines.add("  …另有 $totalOverflow 项，用 collect 或 scroll")
        }
        // l10n:keep-end
        // l10n:keep model screen format
        if (detailed && treeComplete == false) lines.add("（控件树扫描未完整结束；未读取的节点数量未知）")
        return lines.joinToString("\n")
    }

    private fun regionLabel(region: Region): String = when (region) {
        // l10n:keep model screen format and matchers
        Region.TOP -> "顶部"
        // l10n:keep model screen format and matchers
        Region.MIDDLE -> "中部"
        // l10n:keep model screen format and matchers
        Region.BOTTOM -> "底部"
    }

    private fun renderLine(e: Element): String {
        val sb = StringBuilder()
        sb.append("  ".repeat(1 + e.indent))
        if (e.isNew) sb.append("+ ")
        if (e.sensitive) sb.append("⚠ ")
        sb.append('[').append(e.id).append("] ")
        sb.append(e.role)
        val label = cap(e.label)
        if (label.isNotEmpty()) sb.append(' ').append(label)
        if (e.states.isNotEmpty()) sb.append("（").append(e.states.joinToString("，")).append("）")
        e.bounds?.let { sb.append(" @[").append(it.left).append(',').append(it.top)
            .append(',').append(it.right).append(',').append(it.bottom).append(']') }
        return sb.toString()
    }
}
