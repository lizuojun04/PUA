package io.github.ccch1mneyyy.dsh_app.icons

internal object LauncherIcons {
    const val STATE_DEFAULT = 0
    const val STATE_ENABLED = 1
    const val STATE_DISABLED = 2

    const val MIST = "mist"
    const val NIGHT = "night"
    const val FROST = "frost"
    const val INK = "ink"

    val variants = listOf(MIST, NIGHT, FROST, INK)

    fun mipmapOf(variant: String): String = if (variant == MIST) "ic_launcher" else "ic_launcher_$variant"

    private const val PKG = "io.github.ccch1mneyyy.dsh_app"

    class Alias(val variant: String, val className: String, val enabledByManifest: Boolean) {
        override fun toString() = className.substringAfterLast('.')
    }

    val ORIGINAL = Alias(MIST, "$PKG.LauncherMist", enabledByManifest = true)

    val MIST_ALT = Alias(MIST, "$PKG.LauncherMistAlt", enabledByManifest = false)

    val aliases = listOf(
        ORIGINAL,
        MIST_ALT,
        Alias(NIGHT, "$PKG.LauncherNight", enabledByManifest = false),
        Alias(FROST, "$PKG.LauncherFrost", enabledByManifest = false),
        Alias(INK, "$PKG.LauncherInk", enabledByManifest = false),
    )

    fun isOn(alias: Alias, state: Int): Boolean = when (state) {
        STATE_ENABLED -> true
        STATE_DEFAULT -> alias.enabledByManifest
        else -> false
    }

    fun current(stateOf: (String) -> Int, chosen: String?): String {
        val on = aliases.filter { isOn(it, stateOf(it.className)) }
        if (chosen != null && on.any { it.variant == chosen }) return chosen
        return on.firstOrNull { it !== ORIGINAL }?.variant ?: MIST
    }

    fun settlePlan(stateOf: (String) -> Int, chosen: String?, originalInUse: Boolean): Plan {
        val target = chosen?.takeIf { it in variants } ?: current(stateOf, null)
        return plan(target, stateOf, originalInUse)
    }

    fun aliasFor(variant: String, stateOf: (String) -> Int): Alias =
        if (variant == MIST && isOn(ORIGINAL, stateOf(ORIGINAL.className))) ORIGINAL
        else aliases.first { it.variant == variant && it !== ORIGINAL }

    class Step(val className: String, val state: Int) {
        override fun toString() = "${className.substringAfterLast('.')}=$state"
    }

    class Plan(val target: Alias, val enable: List<Step>, val disable: List<Step>, val deferred: Boolean) {
        val isEmpty get() = enable.isEmpty() && disable.isEmpty()
    }

    fun plan(variant: String, stateOf: (String) -> Int, originalInUse: Boolean): Plan {
        require(variant in variants) { "unknown icon $variant" }
        val target = aliasFor(variant, stateOf)
        val enable = if (isOn(target, stateOf(target.className))) emptyList()
        else listOf(Step(target.className, if (target.enabledByManifest) STATE_DEFAULT else STATE_ENABLED))
        val disable = ArrayList<Step>()
        var deferred = false
        for (alias in aliases) {
            if (alias === target || !isOn(alias, stateOf(alias.className))) continue
            when {
                !alias.enabledByManifest -> disable += Step(alias.className, STATE_DEFAULT)
                originalInUse -> deferred = true
                else -> disable += Step(alias.className, STATE_DISABLED)
            }
        }
        return Plan(target, enable, disable, deferred)
    }

    class Task(
        val openedThrough: List<String?>,
        val activities: Int,
        val id: Int = -1,
        val topPackage: String? = null,
    ) {
        val openedThroughOriginal get() = ORIGINAL.className in openedThrough
    }

    fun originalInUse(tasks: List<Task>): Boolean =
        tasks.any { it.activities > 0 && it.openedThroughOriginal }

    fun keepOriginal(
        tasks: List<Task>,
        ownPackage: String,
        appVisible: Boolean,
        resumedTask: Int?,
        interactive: Boolean,
        locked: Boolean,
    ): Boolean {
        val open = tasks.filter { it.activities > 0 && it.openedThroughOriginal }
        if (open.isEmpty()) return false
        if (open.any { it.topPackage != ownPackage }) return true
        if (!interactive || locked) return true
        return appVisible && (resumedTask == null || open.any { it.id == resumedTask })
    }
}
