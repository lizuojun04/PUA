package io.github.ccch1mneyyy.dsh_app.phone.a11y

import android.accessibilityservice.AccessibilityService
import android.accessibilityservice.InputMethod
import android.annotation.TargetApi
import android.view.inputmethod.EditorInfo
import android.view.accessibility.AccessibilityNodeInfo
import android.os.Looper

@TargetApi(33)
internal class FocusInputMethod33(
    private val service: AccessibilityService,
    private val observation: FocusInputObservation,
) : InputMethod(service) {
    private var token = observation.replaceAdapter()

    fun reconnect() {
        check(Looper.myLooper() == Looper.getMainLooper())
        token = observation.replaceAdapter()
    }

    fun capture(): FocusCapturedInput33? {
        check(Looper.myLooper() == Looper.getMainLooper())
        val snapshot = observation.snapshot() ?: return null
        if (!observation.isEditorCurrent(token, snapshot)) return null
        val connection = currentInputConnection ?: return null
        return FocusCapturedInput33(connection, observation, token, snapshot)
    }

    override fun onStartInput(attribute: EditorInfo, restarting: Boolean) {
        val window = try {
            service.findFocus(AccessibilityNodeInfo.FOCUS_INPUT)?.takeIf {
                it.isFocused && it.isEditable && it.packageName?.toString() == attribute.packageName &&
                    it.viewIdResourceName == service.packageManager.getResourcesForApplication(
                        attribute.packageName).getResourceName(attribute.fieldId)
            }?.windowId?.takeIf { it >= 0 }
        } catch (_: Exception) { null }
        observation.start(token, FocusInputObservation.Editor(
            attribute.packageName, attribute.fieldId, attribute.inputType, attribute.imeOptions, window),
            attribute.initialSelStart, attribute.initialSelEnd)
    }

    override fun onFinishInput() {
        observation.finish(token)
    }

    override fun onUpdateSelection(oldSelStart: Int, oldSelEnd: Int, newSelStart: Int,
        newSelEnd: Int, candidatesStart: Int, candidatesEnd: Int) {
        observation.selection(token, newSelStart, newSelEnd, candidatesStart, candidatesEnd)
    }
}
