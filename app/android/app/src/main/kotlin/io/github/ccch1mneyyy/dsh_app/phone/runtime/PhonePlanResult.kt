package io.github.ccch1mneyyy.dsh_app.phone.runtime

enum class PlanOutcome(val wire: String) {
    DONE("done"), EXPECT_FAILED("expect_failed"), NOT_FOUND("not_found"), AMBIGUOUS("ambiguous"),
    DENIED("denied"), SENSITIVE("sensitive"), STOPPED("stopped"), TIMEOUT("timeout"),
}

enum class WaitedFor(val wire: String) { EXPECT("expect"), STABLE("stable"), TIMEOUT("timeout"), NONE("none") }

data class PlanCandidate(val id: Int, val text: String, val role: String, val region: String? = null) {
    fun toJson(): Map<String, Any?> = linkedMapOf("id" to id, "text" to text, "role" to role, "region" to region)
}

data class LocalActionResult(
    val label: String,
    val outcome: PlanOutcome? = null,
    val closed: Boolean? = null,
    val resolved: PlanSelector.Literal? = null,
    val packageName: String? = null,
    val traceIndex: Int? = null,
)

data class PlanStepResult(
    val step: Int,
    val action: String,
    val resolved: PlanSelector.Literal? = null,
    val textParameter: String? = null,
    val resolveMs: Long = 0,
    val actMs: Long? = 0,
    val waitMs: Long? = 0,
    val waitedFor: WaitedFor = WaitedFor.NONE,
    val skipped: Boolean = false,
    val output: String? = null,
    val completed: Boolean = true,
    internal val waitEventCount: Long? = null,
    internal val treeNodeVisits: Long? = null,
    internal val packageAfter: String? = null,
    internal val verifiedRecoveryRows: Boolean = false,
    internal val satisfiedExpect: PlanCondition? = null,
    internal val targetSensitive: Boolean? = null,
    internal val inputLabel: String? = null,
    internal val satisfiedUntil: PlanCondition? = null,
    internal val expectMetAtDispatch: Boolean? = null,
    internal val repairRegionAtDispatch: PlanSelector.Literal? = null,
    internal val projectionConflicts: List<Int> = emptyList(),
    internal val clippedSources: List<io.github.ccch1mneyyy.dsh_app.phone.skills.PhoneSkillClippedSources.Fact> = emptyList(),
    internal val localActions: List<LocalActionResult> = emptyList(),
    internal val observedPostconditions: List<PlanCondition> = emptyList(),
    internal val postconditionClippedSources: List<io.github.ccch1mneyyy.dsh_app.phone.skills.PhoneSkillClippedSources.Source> = emptyList(),
    internal val repairRegionFacts: Set<Int> = emptySet(),
    internal val targetRecordable: Boolean = true,
    internal val inputLabelSources: List<io.github.ccch1mneyyy.dsh_app.phone.skills.PhoneSkillClippedSources.Fact> = emptyList(),
    internal val resolvedReadPackages: Set<String>? = null,
    internal val stoppedBeforeDispatch: Boolean = false,
    internal val pageCandidateOwners: List<Boolean>? = null,
    internal val witnessedPageLeaves: Int = 0,
) {
    fun toJson(): Map<String, Any?> = linkedMapOf(
        "step" to step, "do" to action, "resolved" to resolved?.toJson(),
        "resolve_ms" to resolveMs, "act_ms" to actMs, "wait_ms" to waitMs, "waited_for" to waitedFor.wire,
        "skipped" to skipped,
    ).apply {
        if (!completed) put("completed", false)
        if (textParameter != null) put("text_parameter", textParameter)
        if (output != null) put("output", output)
    }
}

data class PhonePlanResult(
    val outcome: PlanOutcome,
    val stoppedAt: Int? = null,
    val candidates: List<PlanCandidate> = emptyList(),
    val screen: String? = null,
    val steps: List<PlanStepResult> = emptyList(),
    val message: String? = null,
    internal val sourceReadDenied: Boolean = false,
    val warnings: List<String> = emptyList(),
    internal val recoveryExpectMetAtDispatch: Boolean? = null,
    internal val recoveryDispatchPackage: String? = null,
) {
    fun toJson(): Map<String, Any?> = linkedMapOf(
        "outcome" to outcome.wire, "stopped_at" to stoppedAt, "candidates" to candidates.map { it.toJson() },
        "screen" to screen, "steps" to steps.map { it.toJson() },
    ).apply {
        if (message != null) put("message", message)
        if (warnings.isNotEmpty()) put("warnings", warnings)
    }
}

// l10n:keep agent tool result
internal fun planWarningText(warnings: List<String>): String =
    if (warnings.isEmpty()) "" else "计划参数已调整：${warnings.joinToString("；")}"

fun PlanSelector.toJson(): Map<String, Any?> = when (this) {
    is PlanSelector.Id -> linkedMapOf("screen" to screen, "id" to id)
    is PlanSelector.Literal -> linkedMapOf<String, Any?>().also { json ->
        if (text != null) json["text"] = text
        if (desc != null) json["desc"] = desc
        if (viewId != null) json["view_id"] = viewId
        if (role != null) json["role"] = role
        if (within != null) json["in"] = within.toJson()
        if (index != null) json["index"] = index
    }
}
