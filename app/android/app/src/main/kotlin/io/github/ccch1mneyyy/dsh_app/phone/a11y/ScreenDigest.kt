package io.github.ccch1mneyyy.dsh_app.phone.a11y

internal object ScreenDigest {
    // l10n:keep agent screen format
    private const val NOTE = "提示："
    // l10n:keep agent screen format
    private val ZONES = setOf("顶部", "中部", "底部")
    // l10n:keep agent screen format matcher
    private val ELEMENT_LINE = Regex("""^\s*(?:列表\s+|[+⚠]*)\[(\d+)\]""")
    private val ELEMENT_ID = Regex("""(?:^|\s)[+⚠]*\[(\d+)\]""")

    fun text(previousId: String?, previous: FormattedScreen?, currentId: String, current: FormattedScreen, canReuse: Boolean = true, observationChanged: Boolean = false): String {
        val full = current.text
        if (previous == null || previousId == null || !canReuse || previous.elements.isEmpty() || current.elements.isEmpty()) return full
        if (previous.elements.any { it.coordinate != null } || current.elements.any { it.coordinate != null }) return full
        if (previous.elements.size != current.elements.size) return appended(previousId, previous, current) ?: full
        val elements = current.elements
        val changed = ArrayList<Int>()
        for (index in elements.indices) {
            val old = previous.elements[index]
            val now = elements[index]
            if (old.packageName != now.packageName || old.windowId != now.windowId ||
                old.parentId != now.parentId || old.listId != now.listId) return full
            if (old.observationKey != now.observationKey || old.sensitiveWord != now.sensitiveWord) {
                changed += index + 1
                if (changed.size > elements.size / 3) return full
            }
        }
        if (changed.isEmpty() && observationChanged) return full
        // l10n:keep agent screen format
        if (changed.isEmpty()) return "${headAndNotes(current)}\n（与 $previousId 相同，编号不变）"
        val keep = keepWithAncestors(current, changed)
        val out = changedLines(current, keep)
        // l10n:keep agent screen format
        out.append("（变化摘要：其余 ${elements.size - changed.size} 项与 $previousId 相同，编号不变）")
        return out.toString().takeIf { it.length < full.length } ?: full
    }

    private fun appended(previousId: String, previous: FormattedScreen, current: FormattedScreen): String? {
        if (current.elements.size <= previous.elements.size || previous.hidden != 0 || current.hidden != 0) return null
        val context = previous.elements.first().let { it.packageName to it.windowId }
        if ((previous.elements + current.elements).any { (it.packageName to it.windowId) != context || it.password || it.secret }) return null
        val oldByKey = previous.elements.associateBy { it.key }
        val newByKey = current.elements.associateBy { it.key }
        if (oldByKey.size != previous.elements.size || newByKey.size != current.elements.size) return null
        if (previous.elements.any { old -> newByKey[old.key]?.id != old.id }) return null

        val changed = current.elements.filter { now ->
            val old = oldByKey[now.key]
            old == null || old.observationKey != now.observationKey || old.listId != now.listId ||
                old.parentId != now.parentId || old.sensitiveWord != now.sensitiveWord
        }
        if (changed.size * 3 > current.elements.size) return null

        val keep = keepWithAncestors(current, changed.map { it.id })
        val out = changedLines(current, keep)
        // l10n:keep agent screen format
        out.append("（变化摘要：其余 ${current.elements.size - changed.size} 项与 $previousId 相同，编号不变）")
        return out.toString().takeIf { it.length < current.text.length }
    }

    private fun keepWithAncestors(current: FormattedScreen, ids: List<Int>): Set<Int> {
        val keep = mutableSetOf<Int>()
        fun include(id: Int?) {
            if (id == null || !keep.add(id)) return
            val element = current.element(id)!!
            include(element.listId)
            include(element.parentId)
        }
        ids.forEach { include(it) }
        return keep
    }

    private fun changedLines(current: FormattedScreen, keep: Set<Int>): StringBuilder {
        val out = StringBuilder()
        var zone: String? = null
        for ((index, line) in current.text.split('\n').withIndex()) {
            // l10n:keep a middle list is its own header, even when its row is unchanged
            if (line.startsWith("列表 [")) zone = null
            val id = ELEMENT_LINE.find(line)?.groupValues?.get(1)?.toIntOrNull()
            when {
                index == 0 || line.startsWith(NOTE) -> out.append(line).append('\n')
                id != null -> if (ELEMENT_ID.findAll(line).any { it.groupValues[1].toIntOrNull() in keep }) {
                    zone?.let { out.append(it).append('\n') }
                    zone = null
                    out.append(line).append('\n')
                }
                // l10n:keep agent screen format
                line.trim() in ZONES -> zone = line
            }
        }
        return out
    }

    private fun headAndNotes(screen: FormattedScreen): String =
        screen.text.split('\n').filterIndexed { index, line -> index == 0 || line.startsWith(NOTE) }.joinToString("\n")
}
