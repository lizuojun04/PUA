package io.github.ccch1mneyyy.dsh_app.phone

import io.github.ccch1mneyyy.dsh_app.phone.runtime.RuntimeDispatch
import io.github.ccch1mneyyy.dsh_app.phone.runtime.RuntimeDriverResult
import io.github.ccch1mneyyy.dsh_app.phone.runtime.RuntimeFrame
import io.github.ccch1mneyyy.dsh_app.phone.runtime.RuntimeWait


enum class PhoneScreen(val prefix: Char) {
    MAIN('s'),

    BACKGROUND('b');

    companion object {
        fun ofScreenId(id: String): PhoneScreen? = entries.firstOrNull { id.length > 1 && id[0] == it.prefix }
    }
}

data class ScreenSnapshot(
    val id: String,
    val text: String,
    val appLabel: String?,
    val packageName: String?,
    val secure: Boolean = false,
    val poorTree: Boolean = false,
    val image: ByteArray? = null,
    val imageMime: String? = null,
    internal val readPackages: Set<String> = emptySet(),
    internal val focus: FocusObservation? = null,
    internal val imageReadPackages: Set<String> = emptySet(),
    val hidden: Boolean = false,
    internal val ocrPublication: OcrScreenPublication? = null,
)

class OcrScreenPublication internal constructor(
    private val screenId: String,
    private val renderedText: String,
    private val publishedImage: ByteArray?,
    internal val nativeText: String,
    internal val readOnlyText: String,
    internal val readOnlyOcrTexts: List<String>,
    internal val requiresImageMask: Boolean,
    private val redactedImage: ByteArray?,
) {
    internal fun sameText(screen: ScreenSnapshot): Boolean =
        screen.id == screenId && screen.text == renderedText

    internal fun matches(screen: ScreenSnapshot): Boolean = sameText(screen) && publishedImage === screen.image

    internal fun imageRedacted(screen: ScreenSnapshot): Boolean =
        matches(screen) && redactedImage != null && redactedImage === screen.image
}

data class TargetInfo(
    val screenId: String,
    val elementId: Int,
    val role: String,
    val label: String,
    val packageName: String?,
    val appLabel: String?,
    val isPassword: Boolean,
    val isSecretField: Boolean,
    val isEditable: Boolean,
    val viewId: String? = null,
    val inputLabel: String? = null,
    internal val coordinate: Pair<Int, Int>? = null,
    val isSearchField: Boolean = false,
    internal val selectorRecordable: Boolean? = null,
    internal val selectorResolved: io.github.ccch1mneyyy.dsh_app.phone.runtime.PlanSelector.Literal? = null,
    internal val selectorResolvedRecordable: Boolean? = null,
    internal val selectorReadPackages: Set<String> = emptySet(),
)

sealed interface PhoneAction {
    val screenId: String

    data class Tap(override val screenId: String, val elementId: Int, val long: Boolean = false) : PhoneAction

    data class Type(
        override val screenId: String,
        val elementId: Int,
        val text: String,
        val submit: Boolean = false,
        internal val requiresSearchSubmit: (() -> Boolean)? = null,
        internal val requiresPreparedFocus: Boolean = false,
    ) : PhoneAction

    data class Scroll(override val screenId: String, val elementId: Int?, val direction: Direction) : PhoneAction

    data class Key(override val screenId: String, val key: GlobalKey) : PhoneAction

    data class TapXY(override val screenId: String, val x: Int, val y: Int,
        val gesture: CoordinateGesture = CoordinateGesture.TAP,
        val x2: Int? = null, val y2: Int? = null, val durationMs: Long = 400,
        internal val originalMainScope: VisualScope.Main? = null) : PhoneAction

    enum class CoordinateGesture { TAP, LONG, SWIPE }

    enum class Direction { UP, DOWN, LEFT, RIGHT }

    enum class GlobalKey { BACK, HOME, RECENTS, NOTIFICATIONS }
}

data class ActionResult(
    val ok: Boolean,
    val message: String,
    val screen: ScreenSnapshot? = null,
    val staleSnapshot: Boolean = false,
    val backgroundOpenConfirmed: Boolean = false,
    internal val navigationWitness: io.github.ccch1mneyyy.dsh_app.phone.skills.PhoneSkillNavigationWitness? = null,
    internal val screenChanged: Boolean? = null,
    internal val deadlineReached: Boolean = false,
    internal val pendingSearchSubmit: PendingSearchSubmit? = null,
    internal val targetMatchRefused: Boolean = false,
    internal val targetMatchCandidates: List<io.github.ccch1mneyyy.dsh_app.phone.runtime.PlanCandidate> = emptyList(),
    internal val targetMatchAmbiguous: Boolean = false,
) {
    internal var stoppedBeforeWrite: Boolean = false
        private set

    internal fun beforeWrite(ifNoEarlierInput: Boolean = true) = apply { stoppedBeforeWrite = ifNoEarlierInput }
}

interface PendingSearchSubmit : AutoCloseable {
    val target: TargetInfo
    val inputApplied: Boolean
    fun perform(allowed: () -> Boolean): ActionResult
    override fun close()
}

enum class CollectRejection { UNAVAILABLE, INVALID_TARGET, READ_REFUSED, TARGET_NOT_FOUND, TARGET_AMBIGUOUS }

data class CollectResult(
    val items: List<String>,
    val pages: Int,
    val stopReason: String,
    val screen: ScreenSnapshot?,
    internal val readPackages: Set<String> = emptySet(),
    internal val rejection: CollectRejection? = null,
    internal val deadlineReached: Boolean = false,
)

data class Availability(val ok: Boolean, val reason: String? = null, val userReason: String? = null)

interface NativeReference {
    val screenId: String
}

interface PhoneDriver {
    val screen: PhoneScreen

    fun availability(): Availability

    fun observe(detail: Boolean, image: Boolean): ScreenSnapshot

    fun runtimeFrame(screenId: String): RuntimeFrame? = null

    fun nativeReference(screenId: String, allowed: () -> Boolean): NativeReference? = null

    fun commitReturnedObservation(screenId: String): Boolean = true

    fun returnedObservationContext(screenId: String): Any? = null

    fun replaceObservationContext(screenId: String, previousContext: Any): Boolean = false

    fun forgetObservations() {}

    fun runtimeBaseline(): RuntimeFrame? = null

    fun <T> withRuntimeWait(wait: RuntimeWait, block: () -> T): RuntimeDriverResult<T> = RuntimeDriverResult(block())

    fun awaitRuntime(wait: RuntimeWait): RuntimeDispatch? = null

    fun observe(detail: Boolean, image: Boolean, automaticImage: Boolean): ScreenSnapshot = observe(detail, image)

    fun acceptVisualObservation(screenId: String) {}

    fun rejectVisualObservation(screenId: String) {}

    fun collect(screenId: String, listElementId: Int, maxPages: Int, until: String?): CollectResult

    fun collect(screenId: String, listElementId: Int, maxPages: Int, until: String?, allowed: () -> Boolean): CollectResult =
        if (allowed()) collect(screenId, listElementId, maxPages, until)
        else CollectResult(emptyList(), 0, PhoneTasks.STOPPED_MESSAGE, null)

    fun collect(screenId: String, listElementId: Int, maxPages: Int, until: String?,
                allowed: () -> Boolean, canRead: (String?) -> Boolean): CollectResult =
        collect(screenId, listElementId, maxPages, until, allowed)

    fun collect(screenId: String, listElementId: Int, maxPages: Int, until: String?,
                allowed: () -> Boolean, canRead: (String?) -> Boolean,
                scrollSourcesAllowed: (Set<String>) -> Boolean): CollectResult =
        collect(screenId, listElementId, maxPages, until, allowed, canRead)

    fun target(screenId: String, elementId: Int): TargetInfo?

    fun resolveTarget(screenId: String, elementId: Int): Either<ActionResult, TargetInfo> =
        target(screenId, elementId)?.let { Either.Right(it) }
            ?: Either.Left(ActionResult(false, "", staleSnapshot = true))

    fun resolveTarget(screenId: String, elementId: Int, direction: PhoneAction.Direction): Either<ActionResult, TargetInfo> =
        resolveTarget(screenId, elementId)

    fun prepareFocusInput(screenId: String): Either<String, FocusInput> =
        Either.Left("当前屏幕不能核实原焦点输入连接；请 handoff，不要改用全文替换或重复输入。") // l10n:keep agent focus result
    fun prepareSkillReplayStep(step: SkillReplayStep): Either<String, SkillReplayPlan> =
        Either.Left("当前屏幕不支持已核手机路线，未执行。") // l10n:keep agent replay result

    fun visualScope(screenId: String): VisualScope? = null

    fun coordinateTarget(action: PhoneAction.TapXY): VisualTarget? = null

    fun perform(action: PhoneAction): ActionResult

    fun perform(action: PhoneAction, allowed: () -> Boolean): ActionResult =
        if (allowed()) perform(action) else ActionResult(false, PhoneTasks.STOPPED_MESSAGE)

    fun perform(action: PhoneAction, allowed: () -> Boolean,
                coordinateAdmission: ((() -> Boolean) -> Boolean)?): ActionResult = perform(action, allowed)

    fun perform(action: PhoneAction, allowed: () -> Boolean,
                coordinateAdmission: ((() -> Boolean) -> Boolean)?,
                actionSourcesAllowed: (Set<String>) -> Boolean): ActionResult =
        perform(action, allowed, coordinateAdmission)

    fun open(target: PhoneAppIdentity): ActionResult

    fun open(target: PhoneAppIdentity, allowed: () -> Boolean): ActionResult =
        if (allowed()) open(target) else ActionResult(false, PhoneTasks.STOPPED_MESSAGE)

    fun foregroundPackage(): String?
}

data class ConfirmRequest(
    val sentence: String,
    val appLabel: String?,
    val packageName: String?,
    val firstInApp: Boolean,
    val timeoutMs: Long = 120_000,
    val allowRound: Boolean = true,
    val owner: PhoneTasks.Owner? = null,
    val visualScope: VisualScope? = null,
    val appPackages: Set<String> = emptySet(),
)

enum class Decision { ALLOW_ONCE, ALLOW_APP_FOR_TASK, ALLOW_VISUAL_FOR_TASK, DENY, STOP, UNAVAILABLE, TIMEOUT }

enum class HandoffResult { CONTINUE, STOP, TIMEOUT, UNAVAILABLE, DISMISSED }

enum class HandoffCause(val rule: String) {
    SECRET("secret-field"),

    SYSTEM("system-page"),

    DENY_LIST("deny-list");

    companion object {
        fun ofDecision(decision: String?): HandoffCause? {
            if (decision == null || !decision.startsWith("refused:")) return null
            val rule = decision.removePrefix("refused:")
            return entries.firstOrNull { it.rule == rule }
        }
    }
}

class HandoffTakeover internal constructor(internal val owner: PhoneTasks.Owner)

interface UserGate {
    fun confirm(request: ConfirmRequest): Decision

    fun handoff(reason: String, timeoutMs: Long): HandoffResult

    fun handoff(reason: String, timeoutMs: Long, cause: HandoffCause?): HandoffResult = handoff(reason, timeoutMs)

    fun handoff(reason: String, timeoutMs: Long, cause: HandoffCause?, owner: PhoneTasks.Owner): HandoffResult =
        handoff(reason, timeoutMs, cause)

    fun handoff(reason: String, timeoutMs: Long, cause: HandoffCause?, owner: PhoneTasks.Owner, takeover: HandoffTakeover?): HandoffResult =
        handoff(reason, timeoutMs, cause, owner)

    fun status(text: String?)

    fun status(text: String?, ifCurrent: (() -> Unit) -> Boolean) {
        if (ifCurrent {}) status(text)
    }
    fun clearStatus(ifCurrent: (() -> Unit) -> Unit) = ifCurrent { status(null) }

    fun close(ifCurrent: (() -> Unit) -> Unit = { it() }) = ifCurrent { status(null) }
}

interface TaskControls {
    val taskId: Long
    val lifecycle: Long

    fun isCurrentDisplay(): Boolean = false

    fun isPaused(): Boolean

    fun setPaused(paused: Boolean): Boolean

    fun stop(reason: String): Boolean

    fun interject(text: String): Boolean
}

interface ControlListener {
    fun shownControls(): TaskControls? = null

    fun onStopAllRequested(reason: String, source: PhoneTasks.StopSource = PhoneTasks.StopSource.ENVIRONMENT) {}

    fun onAccessibilityChanged(connected: Boolean) {}
}

object PhoneRegistry {
    @Volatile var mainDriver: PhoneDriver? = null

    @Volatile var overlayGate: UserGate? = null
    @Volatile var notificationGate: UserGate? = null

    @Volatile var promptGate: UserGate? = null

    @Volatile var controlListener: ControlListener? = null

    @Volatile var unlocks: () -> PhoneUnlocks = { PhoneUnlocks() }

    fun gate(): UserGate? = overlayGate ?: notificationGate
}

fun interface PhoneUiText {
    fun resolve(key: String, args: List<Any>): String?

    fun get(key: String, fallback: String, vararg args: Any): String =
        resolve(key, args.toList()) ?: String.format(java.util.Locale.ROOT, fallback, *args)

    fun role(value: String): String = when (value) {
        "按钮" -> get("phone_role_button", value) // l10n:keep model role key
        "输入框" -> get("phone_role_input", value) // l10n:keep model role key
        "列表" -> get("phone_role_list", value) // l10n:keep model role key
        "开关" -> get("phone_role_switch", value) // l10n:keep model role key
        "勾选框" -> get("phone_role_checkbox", value) // l10n:keep model role key
        "单选" -> get("phone_role_radio", value) // l10n:keep model role key
        "滑块" -> get("phone_role_slider", value) // l10n:keep model role key
        "下拉框" -> get("phone_role_dropdown", value) // l10n:keep model role key
        "链接" -> get("phone_role_link", value) // l10n:keep model role key
        "标签" -> get("phone_role_tab", value) // l10n:keep model role key
        "图片" -> get("phone_role_image", value) // l10n:keep model role key
        "文本" -> get("phone_role_text", value) // l10n:keep model role key
        else -> value
    }

    companion object {
        val DEFAULT = PhoneUiText { _, _ -> null }
    }
}
