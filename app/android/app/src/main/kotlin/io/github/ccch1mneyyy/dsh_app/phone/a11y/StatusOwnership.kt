package io.github.ccch1mneyyy.dsh_app.phone.a11y

import io.github.ccch1mneyyy.dsh_app.phone.TaskControls

internal class StatusOwnership {
    private var current: ((() -> Unit) -> Boolean)? = null

    var controls: TaskControls? = null
        private set

    var editingControls: TaskControls? = null
        private set

    fun beginEditing(): Boolean {
        editingControls = controls
        return editingControls != null
    }

    fun endEditing() { editingControls = null }

    fun publish(ifCurrent: (() -> Unit) -> Boolean): Boolean = publish(ifCurrent) { null }

    fun publish(ifCurrent: (() -> Unit) -> Boolean, capture: () -> TaskControls?): Boolean {
        var captured: TaskControls? = null
        if (!ifCurrent { captured = capture() }) return false
        val shown = captured
        current = ifCurrent
        controls = shown
        val editor = editingControls
        if (editor != null && (shown == null || editor.taskId != shown.taskId || editor.lifecycle != shown.lifecycle)) {
            editingControls = null
        }
        return true
    }

    fun clear() { current = null; controls = null; editingControls = null }

    fun takeStale(): Boolean {
        val owner = current ?: return false
        if (owner {} || controls?.isCurrentDisplay() == true) return false
        clear()
        return true
    }
}
