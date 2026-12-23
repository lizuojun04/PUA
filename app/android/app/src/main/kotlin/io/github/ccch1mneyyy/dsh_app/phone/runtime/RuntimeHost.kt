package io.github.ccch1mneyyy.dsh_app.phone.runtime

import io.github.ccch1mneyyy.dsh_app.phone.ScreenSnapshot
import io.github.ccch1mneyyy.dsh_app.phone.a11y.FormattedScreen
import io.github.ccch1mneyyy.dsh_app.phone.a11y.ScreenElement

data class RuntimeFrame(
    val snapshot: ScreenSnapshot,
    val formatted: FormattedScreen,
    val observationKeys: List<String>,
    val complete: Boolean,
    val hasSecretFields: Boolean = false,
    val treeNodeVisits: Long? = null,
    internal val observationMetadataKeys: Set<String> = emptySet(),
    val targetComplete: Boolean = complete,
    internal val unpublishedOcrTexts: Set<String> = emptySet(),
    internal val lastReturnedElementId: Int = 0,
    internal val mayOmitTargetWindows: Boolean = false,
) {
    internal fun mayOmitScope(selector: PlanSelector) = mayOmitTargetWindows && selector is PlanSelector.Literal &&
        (selector.within != null || selector.bound?.within != null)

    internal fun withoutOcrTargets(shown: ScreenSnapshot = snapshot): RuntimeFrame {
        val removed = formatted.elements.filter { it.coordinate != null }
        val ocrTexts = formatted.readOnlyOcrTexts + removed.mapNotNull { it.ocrText }
        fun retains(block: String): Boolean = shown.id == snapshot.id && shown.text.startsWith(block) &&
            (shown.text.length == block.length || shown.text.getOrNull(block.length) == '\n')
        val publication = snapshot.ocrPublication?.takeIf { it.sameText(snapshot) }
        val readOnly = when {
            publication != null && retains(publication.readOnlyText) -> publication.readOnlyOcrTexts
            snapshot.ocrPublication == null && shown.id == snapshot.id && shown.text == snapshot.text ->
                formatted.readOnlyOcrTexts
            else -> emptyList()
        }
        val nativeBlock = if (snapshot.ocrPublication == null) snapshot.text else publication?.nativeText
        val nativeRead = formatted.nativeRead?.takeIf { !nativeBlock.isNullOrEmpty() && retains(nativeBlock) }
        if (removed.isEmpty() && readOnly == formatted.readOnlyOcrTexts && nativeRead === formatted.nativeRead)
            return copy(snapshot = shown)
        return copy(snapshot = shown,
            unpublishedOcrTexts = unpublishedOcrTexts + (ocrTexts.toSet() - readOnly.toSet()),
            formatted = FormattedScreen(shown.text,
                formatted.elements.filter { it.coordinate == null }, formatted.textNodes, formatted.poorTree,
                formatted.keys - removed.map { it.key }.toSet(), formatted.hidden, readOnly, nativeRead))
    }
}

sealed interface ConditionCheck {
    data object Met : ConditionCheck
    data object Pending : ConditionCheck
    data class Ambiguous(val candidates: List<PlanCandidate>) : ConditionCheck
}

enum class DispatchTargetAdmission { ALLOW, RECHECK, REFUSE }

data class DispatchTargetConfirmation(val reason: String, val packageName: String?, val sentence: String,
                                      val targetProjection: String)
data class DispatchTargetAuthorization(val target: io.github.ccch1mneyyy.dsh_app.phone.TargetInfo,
                                       val confirmation: DispatchTargetConfirmation?)

data class RuntimeWait(
    val remainingMs: () -> Long,
    val timeoutMs: Long? = null,
    val condition: ((RuntimeFrame) -> ConditionCheck)? = null,
    val onBeforeDispatch: ((RuntimeFrame?) -> Unit)? = null,
    val stopOnSensitive: Boolean = false,
    val onLocalAction: ((RuntimeFrame) -> Boolean)? = null,
    val fullResultScreen: Boolean = false,
    internal val allowPrivateTargets: Boolean = false,
    val onDispatchObservation: ((RuntimeFrame?) -> Unit)? = null,
    val localDismissAction: Boolean = false,
    val deadlineElapsedMs: Long? = null,
    internal val onExistingDispatchCapture: ((RuntimeFrame?) -> Unit)? = null,
    internal val nativeReference: io.github.ccch1mneyyy.dsh_app.phone.NativeReference? = null,
    internal val onNativeTargetMissing: (() -> Unit)? = null,
    internal val dispatchSelector: PlanSelector.Literal? = null,
    internal val onDispatchTarget: ((io.github.ccch1mneyyy.dsh_app.phone.TargetInfo) -> DispatchTargetAdmission)? = null,
    internal val dispatchTargetAuthorization: (() -> DispatchTargetAuthorization?)? = null,
    internal val onDispatchTargetObserved: ((io.github.ccch1mneyyy.dsh_app.phone.TargetInfo) -> Unit)? = null,
    internal val preparingInput: Boolean = false,
) {
    internal fun shouldStopForSensitive(hidden: Boolean): Boolean = stopOnSensitive && hidden
}

data class RuntimeProgress(val currentStep: Int, val screen: String?, val steps: List<PlanStepResult>)

data class RuntimeStop(val outcome: PlanOutcome, val message: String? = null)

data class RuntimeDispatch(
    val outcome: PlanOutcome = PlanOutcome.DONE,
    val frame: RuntimeFrame? = null,
    val message: String? = null,
    val waitMs: Long = 0,
    val waitedFor: WaitedFor = WaitedFor.NONE,
    val output: String? = null,
    val candidates: List<PlanCandidate> = emptyList(),
    val waitEventCount: Long? = null,
    val treeNodeVisits: Long? = null,
    val targetSensitive: Boolean? = null,
    val inputLabel: String? = null,
    val yieldedForLocalAction: Boolean = false,
    internal val localActions: List<LocalActionResult> = emptyList(),
    internal val repairRegionAtDispatch: PlanSelector.Literal? = null,
    internal val localDecision: String? = null,
    internal val targetRecordable: Boolean = true,
)

internal interface RuntimeHost {
    fun nowMs(): Long
    fun check(): RuntimeStop?
    fun observe(): RuntimeDispatch
    fun reference(screenId: String): RuntimeFrame?
    fun latestReference(screenId: String): RuntimeFrame? = reference(screenId)
    fun nativeReference(screenId: String): io.github.ccch1mneyyy.dsh_app.phone.NativeReference? = null
    fun dispatch(action: PlanAction, frame: RuntimeFrame?, target: ScreenElement?, wait: RuntimeWait): RuntimeDispatch
    fun await(frame: RuntimeFrame, wait: RuntimeWait): RuntimeDispatch
}
