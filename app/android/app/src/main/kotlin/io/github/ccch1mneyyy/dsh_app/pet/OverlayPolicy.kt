package io.github.ccch1mneyyy.dsh_app.pet

import kotlin.math.hypot

data class PetBubble(
    val id: String,
    val kind: String,
    val text: String,
    val title: String?,
    val sessionId: String?,
    val host: String?,
    val untilMs: Long,
    val detail: String? = null,
    val ask: PetAsk? = null,
) {
    val line: String get() = text
}

data class PetAsk(
    val eventId: String,
    val token: Long? = null,
    val kind: String,
    val text: String,
    val approvable: Boolean,
    val choices: List<String>,
) {
    companion object {
        const val APPROVAL = "approval"
        const val QUESTION = "question"
        const val MAX_TEXT = 300
        const val MAX_CHOICE = 24
        const val MAX_CHOICES = 3

        fun fromMap(m: Map<*, *>?): PetAsk? {
            m ?: return null
            val kind = (m["kind"] as? String)?.takeIf { it == APPROVAL || it == QUESTION } ?: return null
            val raw = (m["choices"] as? List<*>).orEmpty()
            val choices = raw.filterIsInstance<String>().filter {
                it.isNotBlank() && it == it.trim() && '\n' !in it && it.codePointCount(0, it.length) <= MAX_CHOICE
            }
            val said = m["text"] as? String
            val text = PetPush.clean(said, MAX_TEXT) ?: return null
            return PetAsk(
                token = (m["token"] as? Number)?.toLong(),
                eventId = (m["eventId"] as? String)?.takeIf { it.isNotEmpty() && it.length <= 300 } ?: return null,
                kind = kind,
                text = text,
                approvable = kind == APPROVAL && m["approvable"] == true && text == said,
                choices = if (kind == QUESTION && text == said && choices.size == raw.size && raw.size <= MAX_CHOICES) choices else emptyList(),
            )
        }
    }
}

data class BubbleAction(val kind: Kind, val choice: String? = null) {
    enum class Kind { REJECT, ALLOW, CHOOSE, OPEN }

    companion object {
        fun of(ask: PetAsk?, shownWhole: Boolean): List<BubbleAction> = when {
            ask == null -> emptyList()
            !shownWhole || ask.token == null -> listOf(BubbleAction(Kind.OPEN))
            ask.kind == PetAsk.APPROVAL && ask.approvable -> listOf(BubbleAction(Kind.REJECT), BubbleAction(Kind.ALLOW))
            ask.kind == PetAsk.QUESTION && ask.choices.isNotEmpty() -> ask.choices.map { BubbleAction(Kind.CHOOSE, it) }
            else -> listOf(BubbleAction(Kind.OPEN))
        }
    }
}

data class PetHost(val ref: String, val label: String, val current: Boolean)

enum class PetMenuItem {
    ASK, NEW_CHAT, SCREENSHOT, STOP, SWITCH_HOST, SNOOZE, SETTINGS;

    companion object {
        fun of(push: PetPush?, screenshots: Boolean): List<PetMenuItem> = buildList {
            add(ASK)
            add(NEW_CHAT)
            if (screenshots) add(SCREENSHOT)
            if (push?.canStop == true) add(STOP)
            if ((push?.hosts?.size ?: 0) > 1) add(SWITCH_HOST)
            add(SNOOZE)
            add(SETTINGS)
        }
    }
}

internal class PetCaptureState {
    class Request internal constructor() { internal var valid = true }
    private var pending: Request? = null
    val inFlight: Boolean get() = pending != null
    fun begin(): Request? {
        if (inFlight) return null
        return Request().also { pending = it }
    }
    fun invalidate() { pending?.valid = false }
    fun finish(request: Request): Boolean {
        if (pending !== request) return false
        pending = null
        return request.valid
    }
}

data class PetPush(
    val packId: String?,
    val state: String,
    val tier: Int,
    val bubble: PetBubble?,
    val sessionId: String?,
    val host: String?,
    val active: Boolean,
    val size: String,
    val quiet: Boolean = false,
    val reduceMotion: Boolean = false,
    val canStop: Boolean = false,
    val hosts: List<PetHost> = emptyList(),
    val fade: Boolean = true,
    val alertSound: Boolean = true,
    val alertHaptics: Boolean = true,
) {
    val calm: Boolean get() = state == PetPack.IDLE || state == SLEEPING || state == ROAM

    val calling: Boolean get() = state in CALLING

    companion object {
        const val SLEEPING = "sleeping"
        const val ROAM = "roam"
        val CALLING = setOf("attention", "error", "notification")
        private const val MAX_TEXT = 48
        private const val MAX_TITLE = 40
        private const val MAX_DETAIL = 120
        private const val MAX_HOSTS = 8
        private const val MAX_ID = 300
        private val ID = Regex("[a-z0-9][a-z0-9._-]*")

        fun fromMap(m: Map<*, *>, now: Long): PetPush {
            val state = (m["state"] as? String)?.takeIf { it in PetPack.STATES } ?: PetPack.IDLE
            val bubble = (m["bubble"] as? Map<*, *>)?.let { raw ->
                val text = clean(raw["text"] as? String, MAX_TEXT) ?: return@let null
                val session = clean(raw["sessionId"] as? String, MAX_ID)
                PetBubble(
                    id = clean(raw["id"] as? String, MAX_ID) ?: "${raw["kind"]}|$session|$text",
                    kind = (raw["kind"] as? String) ?: "done",
                    text = text,
                    title = clean(raw["title"] as? String, MAX_TITLE),
                    sessionId = session,
                    host = (raw["host"] as? String)?.takeIf { it.length <= 2_000 },
                    untilMs = (raw["untilMs"] as? Number)?.toLong()?.coerceIn(now, now + MAX_BUBBLE_MS) ?: (now + DEFAULT_BUBBLE_MS),
                    detail = clean(raw["detail"] as? String, MAX_DETAIL),
                    ask = PetAsk.fromMap(raw["ask"] as? Map<*, *>),
                )
            }
            val target = m["target"] as? Map<*, *>
            val pack = (m["packId"] as? String)?.takeIf { it != "none" && it.length <= 64 && ID.matches(it) }
            val activeRaw = m["active"] as? Boolean
            return PetPush(
                packId = pack,
                state = state,
                tier = ((m["tier"] as? Number)?.toInt() ?: 0).coerceIn(0, 9),
                bubble = bubble,
                sessionId = clean((target?.get("sessionId") ?: m["sessionId"]) as? String, MAX_ID),
                host = ((target?.get("host") ?: m["host"]) as? String)?.takeIf { it.length <= 2_000 },
                active = activeRaw ?: (state in BUSY || bubble != null),
                size = when (val name = m["size"] as? String) {
                    "small", "medium", "large" -> name
                    "custom" -> (m["bodyHeight"] as? Number)?.toFloat()?.takeIf { it.isFinite() }
                        ?.let { "custom:${Math.round(it.coerceIn(PetSize.CUSTOM_MIN, PetSize.CUSTOM_MAX) * 10) / 10f}" } ?: "medium"
                    else -> "medium"
                },
                quiet = m["quiet"] == true,
                reduceMotion = m["reduceMotion"] == true,
                canStop = m["canStop"] == true,
                hosts = (m["hosts"] as? List<*>).orEmpty().take(MAX_HOSTS).mapNotNull { raw ->
                    val h = raw as? Map<*, *> ?: return@mapNotNull null
                    val ref = (h["ref"] as? String)?.takeIf { it.length <= 2_000 } ?: return@mapNotNull null
                    PetHost(ref, clean(h["label"] as? String, MAX_TITLE) ?: return@mapNotNull null, h["current"] == true)
                },
                fade = m["fade"] != false,
                alertSound = m["alertSound"] != false,
                alertHaptics = m["alertHaptics"] != false,
            )
        }

        private val BUSY = setOf("thinking", "working", "juggling", "sweeping", "notification", "carrying")
        const val DEFAULT_BUBBLE_MS = 6_000L
        private const val MAX_BUBBLE_MS = 60_000L

        fun clean(s: String?, max: Int): String? = cut(s?.trim()?.replace(Regex("\\s+"), " "), max)

        fun cleanLines(s: String?, max: Int): String? = cut(
            s?.replace(Regex("\\r\\n?"), "\n")?.replace(Regex("[ \\t\\x0B\\f]*\\n[ \\t\\x0B\\f]*"), "\n")
                ?.replace(Regex("\\n{3,}"), "\n\n")?.replace(Regex("[ \\t\\x0B\\f]+"), " ")?.trim(),
            max,
        )

        private fun cut(t: String?, max: Int): String? {
            if (t.isNullOrEmpty()) return null
            if (t.codePointCount(0, t.length) <= max) return t
            return t.substring(0, t.offsetByCodePoints(0, max - 1)) + "…"
        }
    }
}

class BubbleSlot {
    private val done = object : LinkedHashMap<String, Unit>() {
        override fun removeEldestEntry(eldest: MutableMap.MutableEntry<String, Unit>?) = size > 64
    }
    private var current: PetBubble? = null

    fun set(b: PetBubble?, inApp: Boolean, now: Long): Boolean {
        val held = current?.takeIf { !inApp && it.kind in RESULTS && now < it.untilMs }
        if (b == null || done.containsKey(b.id)) {
            current = held
            return false
        }
        if (inApp) {
            done[b.id] = Unit
            current = null
            return false
        }
        val fresh = current?.id != b.id
        current = when {
            b.kind in RESULTS && fresh -> b.copy(untilMs = maxOf(b.untilMs, now + RESULT_HOLD_MS))
            b.kind in RESULTS && held != null -> b.copy(untilMs = maxOf(b.untilMs, held.untilMs))
            else -> b
        }
        return fresh
    }

    fun current(now: Long): PetBubble? {
        if (current != null && now >= current!!.untilMs) current = null
        return current
    }

    fun dismiss() {
        current?.let { done[it.id] = Unit }
        current = null
    }

    companion object {
        val RESULTS = setOf("done", "failed")
        const val RESULT_HOLD_MS = 15_000L
    }
}

enum class Visibility { HIDDEN, SHOWN, PAUSED }

data class Decision(
    val visibility: Visibility,
    val dimmed: Boolean,
    val ownService: Boolean,
    val bubble: PetBubble?,
    val wakeAt: Long?,
    val why: String,
)

internal class PetTaps(private val timeoutMs: Long, private val slop: Float) {
    private var waiting = false
    private var at = 0L
    private var x = 0f
    private var y = 0f

    fun second(downMs: Long, upMs: Long, tapX: Float, tapY: Float): Boolean {
        val paired = waiting && downMs - at in 0..timeoutMs && hypot(tapX - x, tapY - y) <= slop
        waiting = !paired
        at = upMs; x = tapX; y = tapY
        return paired
    }

    fun clear() { waiting = false }
}

class OverlayMachine {
    var enabled = false
    var alwaysShow = false
    var snoozedUntil = 0L

    var canHost = false

    var hasPet = false
    var interactive = true
    var phoneTask = false
    var dshService = false

    var holding = false

    var appForeground = true
        private set
    var last: PetPush? = null
        private set

    var lastActiveAt = 0L
        private set

    var lastCallAt = 0L
        private set

    val bubbles = BubbleSlot()
    private var wasShown = false

    private var alertDue: PetBubble? = null

    private val rung = object : LinkedHashMap<String, Unit>() {
        override fun removeEldestEntry(eldest: MutableMap.MutableEntry<String, Unit>?) = size > 64
    }

    fun onPush(p: PetPush, now: Long) {
        val prev = last
        last = p
        if (prev?.active == true && !p.active) lastCallAt = now
        if (p.quiet) bubbles.dismiss()
        if (bubbles.set(p.bubble, inApp = appForeground, now = now)) {
            lastCallAt = now
            lastActiveAt = now
            alertDue = p.bubble?.takeIf { it.kind in BubbleSlot.RESULTS && rung.put(it.id, Unit) == null }
        }
        if (p.calling && prev?.state != p.state) lastCallAt = now
        if (!appForeground && p.active) lastActiveAt = now
    }

    fun resetProducer() {
        last = null
        lastActiveAt = 0L
        lastCallAt = 0L
        wasShown = false
        alertDue = null
        bubbles.dismiss()
    }

    fun onForeground(foreground: Boolean, now: Long) {
        if (foreground == appForeground) return
        appForeground = foreground
        if (foreground) {
            lastActiveAt = 0L
            alertDue = null
            bubbles.dismiss()
        } else if (last?.active == true) {
            lastActiveAt = now
        }
    }

    fun onTouch(now: Long) {
        lastCallAt = now
        if (!appForeground) lastActiveAt = now
    }

    fun lineEnded(now: Long) { lastCallAt = now }

    fun snoozed(now: Long) = now < snoozedUntil

    fun takeAlert(now: Long): String? {
        val due = alertDue ?: return null
        alertDue = null
        return due.kind.takeIf { bubbles.current(now)?.id == due.id }
    }

    fun decide(now: Long): Decision {
        val d = rule(now)
        val shown = d.visibility != Visibility.HIDDEN
        if (shown && !wasShown) lastCallAt = now
        wasShown = shown
        return if (shown && d.visibility == Visibility.SHOWN) withDim(d, now) else d
    }

    private fun withDim(d: Decision, now: Long): Decision {
        if (last?.active == true || last?.fade == false || d.bubble != null || holding) return d
        val dimAt = lastCallAt + DIM_AFTER_MS
        if (now >= dimAt) return d.copy(dimmed = true)
        return d.copy(wakeAt = listOfNotNull(d.wakeAt, dimAt).minOrNull())
    }

    private fun rule(now: Long): Decision {
        val push = last
        fun hidden(why: String, keepAlive: Boolean = false, wakeAt: Long? = null) =
            Decision(Visibility.HIDDEN, false, keepAlive && !dshService, null, wakeAt, why)

        if (!enabled) return hidden("off")
        if (push == null || push.packId == null) return hidden("no pet")
        if (!hasPet) return hidden("pack not loaded")
        if (!canHost) return hidden("no window permission")
        if (appForeground) return hidden("app on screen")
        if (snoozed(now)) return hidden("snoozed", wakeAt = snoozedUntil)

        val bubble = bubbles.current(now)
        val recent = lastActiveAt > 0 && now - lastActiveAt < IDLE_COLLAPSE_MS
        if (!(alwaysShow || push.active || bubble != null || recent || holding)) return hidden("nothing going on")

        val wakeAt = listOfNotNull(
            bubble?.untilMs,
            if (!alwaysShow && !push.active && recent) lastActiveAt + IDLE_COLLAPSE_MS else null,
        ).minOrNull()
        if (phoneTask) return hidden("phone task", keepAlive = true, wakeAt = wakeAt)
        if (!interactive) return Decision(Visibility.PAUSED, false, !dshService, bubble, wakeAt, "screen off")
        return Decision(Visibility.SHOWN, false, !dshService, bubble, wakeAt, if (push.active) "active" else "recent")
    }

    companion object {
        const val IDLE_COLLAPSE_MS = 5 * 60_000L
        const val DIM_AFTER_MS = 10_000L

        const val DIM_ALPHA = 0.6f
    }
}
