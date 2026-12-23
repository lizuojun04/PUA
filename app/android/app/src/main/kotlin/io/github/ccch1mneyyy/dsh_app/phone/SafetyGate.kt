package io.github.ccch1mneyyy.dsh_app.phone

data class PhonePolicies(
    val denyPackages: List<String> = SafetyRules.DEFAULT_DENY,
    val confirmEveryWritePackages: List<String> = SafetyRules.DEFAULT_CONFIRM_EVERY_WRITE,
    val confirmMode: ConfirmMode = ConfirmMode.ASK,
    val unlocks: PhoneUnlocks = PhoneUnlocks(),
    val alwaysAllowEnabled: Boolean = false,
    val alwaysAllowPackages: List<String> = emptyList(),
    val autoDismissEnabled: Boolean = true,
) {
    fun toMap(): Map<String, Any?> = linkedMapOf(
        "denyPackages" to denyPackages,
        "confirmEveryWritePackages" to confirmEveryWritePackages,
        "confirmMode" to confirmMode.wire,
        "unlocks" to unlocks.toMap(),
        "alwaysAllowEnabled" to alwaysAllowEnabled,
        "alwaysAllowPackages" to alwaysAllowPackages,
        "autoDismissEnabled" to autoDismissEnabled,
    )

    companion object {
        fun fromMap(map: Map<*, *>?, base: PhonePolicies = PhonePolicies()): PhonePolicies {
            fun list(key: String, keep: List<String>): List<String> {
                val raw = map?.get(key) as? List<*> ?: return keep
                return raw.mapNotNull { (it as? String)?.trim()?.takeIf { s -> PACKAGE.matches(s) } }.distinct()
            }
            return PhonePolicies(
                denyPackages = list("denyPackages", base.denyPackages),
                confirmEveryWritePackages = list("confirmEveryWritePackages", base.confirmEveryWritePackages),
                confirmMode = ConfirmMode.fromWire(map?.get("confirmMode") as? String) ?: base.confirmMode,
                unlocks = PhoneUnlocks.fromMap(map?.get("unlocks") as? Map<*, *>, base.unlocks),
                alwaysAllowEnabled = map?.get("alwaysAllowEnabled") as? Boolean ?: base.alwaysAllowEnabled,
                alwaysAllowPackages = list("alwaysAllowPackages", base.alwaysAllowPackages),
                autoDismissEnabled = map?.get("autoDismissEnabled") as? Boolean ?: base.autoDismissEnabled,
            )
        }

        fun update(map: Map<*, *>?, base: PhonePolicies, busy: () -> Boolean): PhonePolicies? =
            fromMap(map, base).takeUnless { it.unlocks.lifts(base.unlocks) && busy() }

        private val PACKAGE = Regex("[A-Za-z][A-Za-z0-9_]*(\\.[A-Za-z0-9_]+)+")
    }
}

data class PhoneUnlocks(
    val systemPages: Boolean = false,
    val secretFields: Boolean = false,
    val ownApp: Boolean = false,
) {
    val any: Boolean get() = systemPages || secretFields || ownApp

    fun lifts(before: PhoneUnlocks): Boolean =
        systemPages && !before.systemPages || secretFields && !before.secretFields || ownApp && !before.ownApp

    fun toMap(): Map<String, Any?> = linkedMapOf(
        "systemPages" to systemPages,
        "secretFields" to secretFields,
        "ownApp" to ownApp,
    )

    companion object {
        fun fromMap(map: Map<*, *>?, base: PhoneUnlocks = PhoneUnlocks()): PhoneUnlocks {
            fun flag(key: String, keep: Boolean) = map?.get(key) as? Boolean ?: keep
            return PhoneUnlocks(
                flag("systemPages", base.systemPages),
                flag("secretFields", base.secretFields),
                flag("ownApp", base.ownApp),
            )
        }
    }
}

enum class ConfirmMode(val wire: String) {
    ASK("ask"),

    TASK("task"),

    ALWAYS("always");

    companion object {
        fun fromWire(value: String?): ConfirmMode? = entries.firstOrNull { it.wire == value }
    }
}

object SafetyRules {
    const val OWN_PACKAGE = "io.github.ccch1mneyyy.dsh_app"
    internal const val OWN_APP_NO_PAGING = "这是 DSH 自己的界面，只读当前这一页，不翻页。" // l10n:keep agent result
    internal fun isOwnCollectPackage(pkg: String?, installedPackage: String): Boolean =
        pkg == OWN_PACKAGE || pkg == installedPackage

    fun sensitiveWord(label: String?, viewId: String? = null): String? = SensitiveWords.confirmHit(label, viewId)

    fun isSecret(label: String?, viewId: String? = null): Boolean = SensitiveWords.secretHit(label, null, viewId) != null

    fun isSecretTarget(t: TargetInfo?): Boolean =
        t != null && (t.isPassword || t.isSecretField || (t.isEditable && isSecret(t.label, t.viewId)))

    fun isSearchInput(className: String?, imeSearch: Boolean = false): Boolean = imeSearch || when (className) {
        "android.widget.SearchView", "android.widget.SearchView\$SearchAutoComplete",
        "androidx.appcompat.widget.SearchView", "androidx.appcompat.widget.SearchView\$SearchAutoComplete",
        "android.support.v7.widget.SearchView", "android.support.v7.widget.SearchView\$SearchAutoComplete" -> true
        else -> false
    }

    internal fun isSearchTarget(t: TargetInfo?): Boolean = t?.isEditable == true && t.isSearchField

    const val MASK = "••••"

    val SYSTEM_PACKAGES = setOf(
        "com.android.settings",
        "com.android.systemui",
        "com.android.permissioncontroller", "com.google.android.permissioncontroller",
        "com.android.packageinstaller", "com.google.android.packageinstaller", "com.miui.packageinstaller",
        "com.android.settings.intelligence",
        "com.miui.securitycenter", "com.miui.securityadd", "com.miui.securitycore",
        "com.coloros.safecenter", "com.oplus.safecenter", "com.coloros.securitypermission", "com.oplus.securitypermission",
        "com.vivo.permissionmanager", "com.iqoo.secure",
        "com.huawei.systemmanager", "com.hihonor.systemmanager", "com.huawei.security", "com.hihonor.security",
        "com.samsung.android.lool", "com.samsung.android.sm", "com.samsung.accessibility",
        "com.google.android.marvin.talkback",
        "com.android.keychain", "com.android.vpndialogs", "com.android.certinstaller",
    )

    fun isSystemPackage(pkg: String?): Boolean = pkg != null && pkg in SYSTEM_PACKAGES

    val DEFAULT_DENY = listOf(
        "com.eg.android.AlipayGphone", "com.unionpay", "com.chinatelecom.bestpayclient", "com.jd.jrapp",
        "cn.gov.pbc.dcep", "com.paypal.android.p2pmobile", "com.mybank.android.phone", "com.webank.wemoney",
        "com.icbc", "com.chinamworld.main", "com.android.bankabc", "com.chinamworld.bocmbci", "com.bankcomm.Bankcomm",
        "cmb.pb", "com.cmbchina.ccd.pluto.cmbActivity", "com.yitong.mbank.psbc", "cn.com.spdb.mobilebank.per",
        "cn.com.cmbc.newmbank", "com.ecitic.bank.mobile", "com.cebbank.mobile.cemb", "com.pingan.paces.ccms",
        "com.cgbchina.xpt", "com.bankofbeijing.mobilebanking",
        "com.hexin.plat.android", "com.eastmoney.android.berlin", "com.lphtsccft", "com.xueqiu.android",
        "cn.futu.trader", "com.tigerbrokers.stock",
    )

    val DEFAULT_CONFIRM_EVERY_WRITE = listOf("com.tencent.mm")

    fun quoteText(text: String, max: Int = 60): String {
        val t = text.replace('\n', ' ').trim()
        return if (t.length <= max) t else t.take(max) + "…"
    }
}

enum class WriteKind { TAP, LONG_TAP, TYPE, TAP_XY, SCROLL, KEY }

class SafetyGate(
    private val policies: () -> PhonePolicies,
    private val tasks: PhoneTasks,
    private val gate: () -> UserGate?,
    private val ownPackage: String = SafetyRules.OWN_PACKAGE,
    private val uiText: PhoneUiText = PhoneUiText.DEFAULT,
    private val installedPackage: String = ownPackage,
) {
    sealed interface Verdict {
        object Allow : Verdict
        class Refuse(val message: String, val rule: String) : Verdict
        class Confirm(
            val request: ConfirmRequest,
            val packageName: String?,
            val reason: String,
            internal val onlyOnce: Boolean = false,
            internal val grant: String? = null,
        ) : Verdict
    }

    sealed interface Result {
        class Go(val decision: String) : Result
        class No(val message: String, val decision: String) : Result
    }

    // l10n:keep agent safety result
    fun labelOf(pkg: String?, appLabel: String?) = appLabel ?: pkg ?: "当前应用"

    fun checkRead(pkg: String?, appLabel: String?): Verdict.Refuse? = checkRead(policies(), pkg, appLabel)

    internal fun checkReadSources(p: PhonePolicies, packages: Iterable<String?>): Verdict.Refuse? =
        packages.firstNotNullOfOrNull { checkRead(p, it, null) }

    private fun checkRead(p: PhonePolicies, pkg: String?, appLabel: String?): Verdict.Refuse? {
        if (isOwnPackage(pkg) && !p.unlocks.ownApp) return Verdict.Refuse(OWN_APP, "own-app")
        if (pkg != null && pkg in p.denyPackages) return Verdict.Refuse(denied(labelOf(pkg, appLabel)), "deny-list")
        return null
    }

    fun checkOpen(pkg: String, appLabel: String?): Verdict.Refuse? {
        val p = policies()
        // l10n:keep agent safety result
        if (isOwnPackage(pkg) && !p.unlocks.ownApp) return Verdict.Refuse("DSH 自己不需要用 open 打开。", "own-app")
        if (pkg in p.denyPackages) return Verdict.Refuse(denied(labelOf(pkg, appLabel)), "deny-list")
        return null
    }

    private fun isOwnPackage(pkg: String?): Boolean = pkg == ownPackage || pkg == installedPackage

    internal fun checkPlanApps(apps: Map<String, String?>): Verdict {
        val p = policies()
        if (waived(p)) return Verdict.Allow
        val pending = apps.filterKeys { pkg ->
            !tasks.isApproved(pkg) && !roundGranted(p, pkg, "first-in-app") &&
                pkg !in p.confirmEveryWritePackages && pkg !in p.denyPackages &&
                !isOwnPackage(pkg) &&
                (!SafetyRules.isSystemPackage(pkg) || p.unlocks.systemPages)
        }
        if (pending.isEmpty()) return Verdict.Allow
        val shown = pending.entries.joinToString("\n") { (pkg, label) ->
            if (label.isNullOrBlank() || label == pkg) pkg else "${SafetyRules.quoteText(label)} · $pkg"
        }
        val sentence = uiText.get("phone_confirm_plan_apps", "允许 DSH 在本任务中操作以下应用？\n%1\$s", shown) // l10n:keep test default
        return Verdict.Confirm(ConfirmRequest(sentence, null, null, firstInApp = false,
            appPackages = pending.keys.toSet()), null, "first-in-app")
    }

    fun checkWrite(
        kind: WriteKind,
        target: TargetInfo?,
        pkg: String?,
        appLabel: String?,
        typed: String? = null,
        submit: Boolean = false,
        point: Pair<Int, Int>? = null,
        coordinate: PhoneAction.TapXY? = null,
        screen: PhoneScreen = PhoneScreen.MAIN,
        visual: VisualTarget? = null,
        inputApplied: Boolean = false,
        retryConsent: ((String?, String?) -> Boolean)? = null,
    ): Verdict {
        val app = labelOf(pkg, appLabel)
        if (kind == WriteKind.KEY) return Verdict.Allow
        val p = policies()
        val lifted = p.unlocks
        if (isOwnPackage(pkg) || isOwnPackage(target?.packageName))
            return Verdict.Refuse(OWN_WRITE, "own-app")
        if (pkg != null && pkg in p.denyPackages) return Verdict.Refuse(denied(app), "deny-list")
        val window = visual?.scope
        if (kind == WriteKind.TAP_XY && window is VisualScope.Background) {
            if (isOwnPackage(window.packageName)) return Verdict.Refuse(OWN_WRITE, "own-app")
            checkRead(p, window.packageName, null)?.let { return it }
        }
        if (kind == WriteKind.SCROLL) return Verdict.Allow
        if (SafetyRules.isSystemPackage(pkg) && !lifted.systemPages) {
            // l10n:keep agent safety result
            return Verdict.Refuse("「$app」限制此操作。可继续读屏，列表可尝试 scroll。需点击或输入时用 handoff 交给用户。", "system-page")
        }
        val secret = SafetyRules.isSecretTarget(target)
        if (secret && !lifted.secretFields) {
            // l10n:keep agent safety result
            return Verdict.Refuse("密码 / 验证码 / 支付框不代填也不代点。请 handoff 让用户输入。", "secret-field")
        }
        val unreadableCoordinate = kind == WriteKind.TAP_XY && visual?.unreadable == true
        val eligibleVisual = kind == WriteKind.TAP_XY && !unreadableCoordinate && coordinate != null && eligibleCoordinate(coordinate, visual, p)
        val forceOnce = kind == WriteKind.TAP_XY && !eligibleVisual
        val everyWrite = pkg != null && pkg in p.confirmEveryWritePackages
        val firstInApp = !forceOnce && !everyWrite && (pkg == null || !tasks.isApproved(pkg))
        val word = when {
            eligibleVisual && visual?.target === target -> null
            kind == WriteKind.TAP || kind == WriteKind.LONG_TAP || kind == WriteKind.TAP_XY ->
                SafetyRules.sensitiveWord(target?.label, target?.viewId)
            else -> null
        }
        val retryKey = word ?: "submit".takeIf { kind == WriteKind.TYPE && submit && !SafetyRules.isSearchTarget(target) }
        val retryOnce = retryConsent?.invoke(pkg, retryKey) == true
        val reason = when {
            forceOnce -> "tap_xy"
            kind == WriteKind.TYPE && submit && !SafetyRules.isSearchTarget(target) -> "submit"
            word != null -> "sensitive:$word"
            everyWrite -> "every-write"
            firstInApp -> "first-in-app"
            else -> return Verdict.Allow
        }
        val approvedCoordinate = kind == WriteKind.TAP_XY &&
            (coordinate?.gesture ?: PhoneAction.CoordinateGesture.TAP) == PhoneAction.CoordinateGesture.TAP &&
            !everyWrite && word == null && pkg != null && tasks.isApproved(pkg)
        if (!retryOnce && !unreadableCoordinate && (waived(p) || approvedCoordinate || (!forceOnce && roundGranted(p, pkg, reason)))) return Verdict.Allow
        val actionApp = appLabel ?: pkg ?: uiText.get("phone_current_app", "当前应用") // l10n:keep test default
        val action = describe(kind, target, actionApp, if (secret) SafetyRules.MASK else typed, submit, point, coordinate, inputApplied) +
            if (kind == WriteKind.TAP_XY && screen == PhoneScreen.BACKGROUND)
                uiText.get("phone_confirm_background_coordinate", "。这是最近后台截图的位置，请核对目标。此确认卡不含原截图。") else "" // l10n:keep test default
        if (retryOnce) return confirmationOnce(action, pkg, appLabel, reason)
        if (unreadableCoordinate) return confirmationOnce(
            uiText.get("phone_confirm_unreadable_coordinate", "这是读不到内容的页面上的坐标手势。%1\$s", action), // l10n:keep test default
            pkg, appLabel, "tap_xy")
        val sentence = if (reason == "first-in-app") uiText.get("phone_confirm_first_app", "允许 DSH 在本任务中操作「%1\$s」？第一步：%2\$s", actionApp, action) else action // l10n:keep test default
        return Verdict.Confirm(
            ConfirmRequest(sentence = sentence, appLabel = appLabel ?: pkg, packageName = pkg, firstInApp = firstInApp),
            pkg,
            reason,
            grant = PhoneTasks.grantKey(pkg, reason),
        )
    }

    private fun roundGranted(p: PhonePolicies, pkg: String?, reason: String): Boolean =
        tasks.hasGrant(pkg, reason) || (p.alwaysAllowEnabled && pkg != null && pkg in p.alwaysAllowPackages)

    internal fun requiresSearchSubmit(target: TargetInfo?, pkg: String?): Boolean {
        val p = policies()
        return SafetyRules.isSearchTarget(target) && !waived(p) && !roundGranted(p, pkg, "submit")
    }

    private fun eligibleCoordinate(action: PhoneAction.TapXY, visual: VisualTarget?, policy: PhonePolicies): Boolean {
        val scope = visual?.scope ?: return false
        if (action.gesture != PhoneAction.CoordinateGesture.TAP) return false
        val target = visual.target
        return target.screenId == action.screenId && target.packageName == scope.packageName &&
            !SafetyRules.isSecretTarget(target) && SafetyRules.sensitiveWord(target.label, target.viewId) == null &&
            scope.packageName !in policy.confirmEveryWritePackages
    }

    fun checkVisual(action: PhoneAction.TapXY, visual: VisualTarget, owner: PhoneTasks.Owner): Verdict {
        val t = visual.target
        val ordinary = checkWrite(WriteKind.TAP_XY, t, t.packageName, t.appLabel,
            coordinate = action, point = action.x to action.y, screen = visual.scope?.screen ?: PhoneScreen.MAIN, visual = visual)
        if (ordinary is Verdict.Refuse) return ordinary
        if (ordinary is Verdict.Confirm && ordinary.reason == "tap_xy") return ordinary
        val visualScope = visual.scope ?: return Verdict.Allow
        if (waived() || tasks.isApproved(visualScope.packageName) || tasks.hasVisualGrant(owner, visualScope)) return Verdict.Allow
        val app = labelOf(visualScope.packageName, t.appLabel)
        val sentence = if (visualScope.screen == PhoneScreen.MAIN)
            uiText.get("phone_confirm_visual_main", "允许本任务在「%1\$s」当前窗口内，对明确识别的普通目标使用截图点击？未知或敏感目标仍逐次确认。", app) // l10n:keep test default
        else uiText.get("phone_confirm_visual_background", "允许本任务在「%1\$s」当前后台任务范围内，对明确识别的普通目标使用截图点击？未知或敏感目标仍逐次确认；本卡不含原截图。", app) // l10n:keep test default
        return Verdict.Confirm(ConfirmRequest(sentence, t.appLabel ?: t.packageName, t.packageName,
            firstInApp = false, allowRound = false, visualScope = visualScope), t.packageName, "first-visual")
    }

    fun waived(p: PhonePolicies = policies()): Boolean =
        p.confirmMode == ConfirmMode.ALWAYS || (p.confirmMode == ConfirmMode.TASK && tasks.isWaived)

    fun confirmation(sentence: String, pkg: String?, appLabel: String?, reason: String,
                     acceptAppGrant: Boolean = false): Verdict {
        val p = policies()
        if (waived(p)) return Verdict.Allow
        if (acceptAppGrant && pkg in p.confirmEveryWritePackages)
            return confirmationOnce(sentence, pkg, appLabel, reason)
        if (roundGranted(p, pkg, reason) || acceptAppGrant && pkg != null && tasks.isApproved(pkg)) return Verdict.Allow
        val request = ConfirmRequest(sentence = sentence, appLabel = appLabel ?: pkg, packageName = pkg, firstInApp = false)
        return Verdict.Confirm(request, pkg, reason, grant = PhoneTasks.grantKey(pkg, reason))
    }

    internal fun confirmationOnce(sentence: String, pkg: String?, appLabel: String?, reason: String): Verdict =
        Verdict.Confirm(ConfirmRequest(sentence = sentence, appLabel = appLabel ?: pkg,
            packageName = pkg, firstInApp = false, allowRound = false), pkg, reason, onlyOnce = true)

    fun resolve(verdict: Verdict, scope: SerialWorker.Scope, owner: PhoneTasks.Owner? = null): Result = when (verdict) {
        Verdict.Allow -> Result.Go("allowed")
        is Verdict.Refuse -> Result.No(verdict.message, "refused:${verdict.rule}")
        is Verdict.Confirm -> ask(verdict, scope, owner)
    }

    private fun ask(v: Verdict.Confirm, scope: SerialWorker.Scope, admittedOwner: PhoneTasks.Owner?): Result {
        val g = gate() ?: return Result.No(PhoneTasks.NO_CONFIRM_MESSAGE + "。", "refused:no-gate")
        val owner = admittedOwner ?: tasks.activeOwner() ?: return stopped()
        val decision = scope.userWait { g.confirm(v.request.copy(owner = owner)) }
        if (!tasks.isCurrent(owner)) return stopped()
        if (v.onlyOnce && decision != Decision.ALLOW_ONCE && decision != Decision.DENY && decision != Decision.TIMEOUT &&
            decision != Decision.STOP && decision != Decision.UNAVAILABLE)
            return Result.No("确认返回了本请求不提供的权限，未继续操作；不要自动重试。", "denied") // l10n:keep
        if (v.request.visualScope != null && decision == Decision.ALLOW_APP_FOR_TASK)
            return Result.No("确认返回了本请求不提供的权限，未继续操作；不要自动重试。", "denied") // l10n:keep
        if (v.request.appPackages.isNotEmpty() && decision in setOf(Decision.ALLOW_ONCE, Decision.ALLOW_VISUAL_FOR_TASK))
            return Result.No("确认返回了本请求不提供的权限，未继续操作；不要自动重试。", "denied") // l10n:keep
        return when (decision) {
            Decision.ALLOW_VISUAL_FOR_TASK -> {
                val visual = v.request.visualScope
                if (visual != null && tasks.confirmVisualIfCurrent(owner, visual)) Result.Go("confirmed-visual") else stopped()
            }
            Decision.ALLOW_ONCE -> if (tasks.confirmIfCurrent(owner)) Result.Go("confirmed") else stopped()
            Decision.ALLOW_APP_FOR_TASK -> {
                val policy = policies()
                val approved = (v.request.appPackages + listOfNotNull(v.packageName))
                    .filterNot { it in policy.confirmEveryWritePackages }.toSet()
                val waive = v.request.appPackages.isEmpty() && policy.confirmMode == ConfirmMode.TASK
                if (tasks.confirmIfCurrent(owner, packages = approved, waiveTask = waive, grant = v.grant))
                    Result.Go("confirmed-app") else stopped()
            }
            Decision.DENY -> Result.No(PhoneTasks.CANCELLED_MESSAGE + "。", "denied")
            Decision.TIMEOUT -> Result.No("确认等待已超时，用户尚未回应；这条手机动作没有执行。请先告知用户，等待其回应后再继续。", "denied") // l10n:keep agent confirmation result
            Decision.STOP -> {
                tasks.stopIfCurrent(owner, "用户在确认时选择了停止")
                Result.No(PhoneTasks.STOPPED_MESSAGE + "。", "stopped")
            }
            Decision.UNAVAILABLE -> Result.No(PhoneTasks.NO_CONFIRM_MESSAGE + "。", "refused:no-gate")
        }
    }

    private fun stopped() = Result.No(PhoneTasks.STOPPED_MESSAGE + "。", "stopped")

    fun filterScreen(s: ScreenSnapshot): ScreenSnapshot = filterScreen(s, policies())

    internal fun filterScreen(s: ScreenSnapshot, p: PhonePolicies): ScreenSnapshot {
        val sourceRefusal = s.readPackages.firstNotNullOfOrNull { checkRead(p, it, null) }
        val imageText = s.ocrPublication?.takeIf { it.imageRedacted(s) }?.nativeText ?: s.text
        val refusal = when {
            isOwnPackage(s.packageName) && !p.unlocks.ownApp -> OWN_APP
            s.packageName != null && s.packageName in p.denyPackages -> denied(labelOf(s.packageName, s.appLabel))
            sourceRefusal != null -> sourceRefusal.message
            // l10n:keep agent safety result
            s.hidden -> "当前应用隐藏了无障碍内容，无法读取或操作。请 handoff。"
            s.ocrPublication != null && !s.ocrPublication.matches(s) ->
                // l10n:keep agent safety result
                return withoutVisual(s, "本机识别的屏幕、文字或图片来源已变化，未保留视觉操作；请重新观察。")
            s.secure -> return withoutVisual(s, SCREENSHOT_BLOCKED)
            s.image != null && s.imageReadPackages.any { checkRead(p, it, null) != null } ->
                // l10n:keep agent safety result
                return withoutVisual(s, "提示：截图范围包含当前不允许读取的应用，这次没有附截图。")
            s.image != null && s.ocrPublication?.let { it.requiresImageMask && !it.imageRedacted(s) } == true ->
                // l10n:keep agent safety result
                return withoutVisual(s, "本机识别涉及敏感文字，但未确认同帧遮罩，已省略截图和视觉操作。")
            // l10n:keep agent safety result
            s.image != null && ("«银行卡" in imageText || "«身份证" in imageText) ->
                // l10n:keep agent safety result
                return withoutVisual(s, "提示：本屏有银行卡号或身份证号，这次没有附截图。")
            else -> return s
        }
        val app = s.appLabel?.let { " · $it" } ?: ""
        // l10n:keep agent safety result
        return s.copy(text = "屏幕 ${s.id}$app\n$refusal", image = null, imageMime = null, focus = null, ocrPublication = null)
    }

    private fun withoutVisual(s: ScreenSnapshot, note: String): ScreenSnapshot {
        val text = when {
            s.ocrPublication == null -> s.text
            s.ocrPublication.sameText(s) -> s.ocrPublication.readOnlyText
            else -> "屏幕 ${s.id}" // l10n:keep agent screen header
        }
        return s.copy(text = if (text.endsWith(note)) text else text + "\n" + note,
            image = null, imageMime = null, ocrPublication = null,
            focus = s.focus.takeIf { s.ocrPublication?.sameText(s) != false })
    }

    private fun describe(kind: WriteKind, t: TargetInfo?, app: String, typed: String?, submit: Boolean, point: Pair<Int, Int>?, coordinate: PhoneAction.TapXY?, inputApplied: Boolean = false): String {
        val label = t?.label?.takeIf { it.isNotBlank() }?.let { SafetyRules.quoteText(it, 30) } ?: t?.role?.let(uiText::role) ?: uiText.get("phone_confirm_element", "元素") // l10n:keep test default
        if (kind == WriteKind.TYPE && submit && inputApplied) {
            val input = t?.inputLabel?.takeIf { it.isNotBlank() }?.let { SafetyRules.quoteText(it, 30) } ?: label
            return uiText.get("phone_confirm_existing_submit", "文字已输入到「%1\$s」的「%2\$s」：\"%3\$s\"。仅发送 / 提交这些现有文字。", // l10n:keep test default
                app, input, if (typed == SafetyRules.MASK) typed else SafetyRules.quoteText(typed ?: ""))
        }
        return when (kind) {
            WriteKind.TAP -> uiText.get("phone_confirm_tap", "在「%1\$s」点「%2\$s」", app, label) // l10n:keep test default
            WriteKind.LONG_TAP -> uiText.get("phone_confirm_long_tap", "在「%1\$s」长按「%2\$s」", app, label) // l10n:keep test default
            WriteKind.TYPE -> uiText.get("phone_confirm_type", "在「%1\$s」的「%2\$s」输入：\"%3\$s\"", app, label, if (typed == SafetyRules.MASK) typed else SafetyRules.quoteText(typed ?: "")) + if (submit) uiText.get("phone_confirm_submit", "，然后发送 / 提交") else "" // l10n:keep test default
            WriteKind.TAP_XY -> when (coordinate?.gesture) {
                PhoneAction.CoordinateGesture.LONG -> uiText.get("phone_confirm_coordinate_long", "在「%1\$s」长按截图位置 (%2\$s, %3\$s)", app, point?.first.toString(), point?.second.toString())
                PhoneAction.CoordinateGesture.SWIPE -> uiText.get("phone_confirm_coordinate_swipe", "在「%1\$s」从 (%2\$d,%3\$d) 滑动到 (%4\$d,%5\$d)，%6\$d 毫秒", app, coordinate.x, coordinate.y, coordinate.x2 ?: -1, coordinate.y2 ?: -1, coordinate.durationMs)
                else -> uiText.get("phone_confirm_tap_xy", "在「%1\$s」点截图上的位置 (%2\$s, %3\$s)", app, point?.first.toString(), point?.second.toString())
            } // l10n:keep test defaults
            WriteKind.SCROLL -> uiText.get("phone_confirm_scroll", "在「%1\$s」滚动", app) // l10n:keep test default
            WriteKind.KEY -> uiText.get("phone_confirm_key", "按系统键") // l10n:keep test default
        }
    }

    companion object {
        // l10n:keep agent screenshot result
        private const val SCREENSHOT_BLOCKED = "提示：这个窗口禁止截屏，只有文字，没有截图；不能使用 tap_xy 或 OCR。"
        // l10n:keep agent safety result
        private const val OWN_WRITE = "这是 DSH 自己的界面，不操作。" // l10n:keep agent safety result
        const val OWN_APP = "这是 DSH 自己的界面，不读取也不操作。"
        fun denied(app: String) =
            // l10n:keep agent safety result
            "「$app」默认不碰（银行、券商、支付类）。要用就 handoff 给用户，或让用户在 设置 → 手机操控 → 应用名单 里解除。"
    }
}
