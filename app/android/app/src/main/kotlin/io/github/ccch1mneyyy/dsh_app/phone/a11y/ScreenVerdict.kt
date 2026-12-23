package io.github.ccch1mneyyy.dsh_app.phone.a11y

internal object ScreenVerdict {
    const val UNCHANGED = "界面没有明显变化。"
    const val SCROLL_END = "内容没有变化，可能已经到头了。"
    // l10n:keep agent screen result
    const val UNVERIFIABLE = "（动作已提交，但无法验证结果：缺少足够的可读内容，可能受敏感视图策略限制。）"
    // l10n:keep agent screen result
    const val UNSEEN_CHANGE = "（读到的文字没变，但这个应用刚报告了界面更新：有些显示（比如计算器的数字屏）读屏读不到，" +
        "不能据此认为没生效。能截图就截图核对；不能就按计划继续，最后请用户核对。不要直接重复这一步。）"
    const val KEYBOARD_HIDDEN = "键盘已收起。"
    const val KEYBOARD_SHOWN = "键盘已弹出。"

    fun note(comparable: Boolean, changed: Boolean, keyboard: String?, scrolled: Boolean, appReported: Boolean = false): String = when {
        !comparable -> listOfNotNull(keyboard, UNVERIFIABLE).joinToString("")
        keyboard != null -> keyboard
        changed -> ""
        scrolled -> SCROLL_END
        appReported -> UNSEEN_CHANGE
        else -> UNCHANGED
    }

    data class Effect(val note: String, val screenChanged: Boolean?)

    fun effect(observations: ActionObservations, current: ScreenObservation, numberedTap: Boolean,
               ok: Boolean, scrolled: Boolean, appReported: Boolean,
               admittedTap: ScreenObservation? = observations.beforeDispatch): Effect {
        val before = if (numberedTap) admittedTap else observations.published
        val comparable = before != null && current.comparableTo(before)
        val changed = before != null && current.changedFrom(before)
        val keyboard = before?.let(current::keyboardChange)
        val note = if (ok) note(comparable, changed, keyboard, scrolled, appReported)
            else unconfirmedActionNote(comparable, changed, keyboard)
        return Effect(note, screenChanged(comparable, changed, appReported))
    }

    fun screenChanged(comparable: Boolean, changed: Boolean, appReported: Boolean): Boolean? = when {
        !comparable -> null
        changed -> true
        appReported -> null
        else -> false
    }
}

internal fun unconfirmedActionNote(comparable: Boolean, changed: Boolean, keyboard: String?): String =
    keyboard ?: if (comparable && changed) "" else
        "（本次结果仍未确认，请先核对屏幕，不要自动重试。）" // l10n:keep agent result
