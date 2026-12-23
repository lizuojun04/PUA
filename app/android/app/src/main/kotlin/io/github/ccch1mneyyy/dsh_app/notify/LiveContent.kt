package io.github.ccch1mneyyy.dsh_app.notify

import io.github.ccch1mneyyy.dsh_app.i18n.AppStrings
import io.github.ccch1mneyyy.dsh_app.phone.Json

data class LiveContent(
    val kind: Kind,
    val title: String,
    val text: String,
    val chip: String?,
    val publicText: String,
    val sinceMs: Long? = null,
    val packId: String? = null,
    val mood: String = "idle",
    val sessionId: String? = null,
    val host: String? = null,
    val eventId: String? = null,
    val phoneTaskId: Long? = null,
    val phonePaused: Boolean = false,
    val iconApp: String? = null,
    val focusChip: String? = null,
    val requestId: String? = null,
    val approveLabel: String? = null,
    val declineLabel: String? = null,
    val hasActiveRuns: Boolean = (kind == Kind.PHONE || kind == Kind.RUNNING),
    val accentArgb: Int? = null,
    val badgeCount: Int = 0,
    val locale: String? = null,
    val stopAllowed: Boolean = true,
) {
    enum class Kind(val wire: String) {
        PHONE("phone"),
        WAITING("waiting"),
        RUNNING("running"),
        DONE("done"),
        FAILED("failed");

        companion object {
            fun parse(wire: Any?): Kind? = values().firstOrNull { it.wire == wire }
        }
    }

    val busy: Boolean get() = kind == Kind.PHONE || kind == Kind.RUNNING

    val ending: Boolean get() = kind == Kind.DONE || kind == Kind.FAILED

    val chipWords: String? get() = if (kind == Kind.RUNNING && sinceMs != null) null else chip

    val canStop: Boolean
        get() = kind == Kind.RUNNING &&
            stopAllowed &&
            !host.isNullOrBlank() &&
            !sessionId.isNullOrBlank()

    val canApprove: Boolean
        get() = kind == Kind.WAITING &&
            !requestId.isNullOrEmpty() &&
            !host.isNullOrEmpty() &&
            !sessionId.isNullOrEmpty()

    fun notifyGroup(): String? {
        val sid = sessionId?.takeIf { it.isNotEmpty() } ?: return null
        val h = host?.takeIf { it.isNotEmpty() } ?: return "live|$sid"
        return groupFor(h, sid)
    }

    companion object {
        fun fromMap(m: Map<*, *>?, extras: Map<*, *>? = null): LiveContent? {
            m ?: return null
            val kind = Kind.parse(m["kind"])?.takeIf { it != Kind.PHONE } ?: return null
            val title = (m["title"] as? String)?.takeIf { it.isNotBlank() } ?: return null
            fun raw(key: String): Any? = m[key] ?: extras?.get(key)
            fun str(key: String, max: Int) = (raw(key) as? String)?.takeIf { it.isNotEmpty() }?.take(max)
            fun trimmed(key: String, max: Int) = (raw(key) as? String)?.trim()?.takeIf { it.isNotEmpty() }?.take(max)
            return LiveContent(
                kind = kind,
                title = title.take(TITLE_MAX),
                text = str("text", TEXT_MAX).orEmpty(),
                chip = str("chip", CHIP_MAX),
                publicText = str("publicText", TEXT_MAX) ?: title.take(TITLE_MAX),
                sinceMs = (raw("sinceMs") as? Number)?.toLong()?.takeIf { it > 0 },
                packId = str("packId", 64)?.takeIf { it != "none" },
                mood = str("mood", 32) ?: "idle",
                sessionId = str("sessionId", 200),
                host = str("host", 400),
                eventId = str("eventId", 200),
                focusChip = trimmed("focusChip", FOCUS_CHIP_MAX),
                requestId = if (kind == Kind.WAITING) trimmed("requestId", 200) else null,
                approveLabel = trimmed("approveLabel", ACTION_LABEL_MAX),
                declineLabel = trimmed("declineLabel", ACTION_LABEL_MAX),
                hasActiveRuns = (raw("hasActiveRuns") as? Boolean) ?: (kind == Kind.RUNNING),
                accentArgb = (raw("accentArgb") as? Number)?.toInt(),
                badgeCount = (raw("badgeCount") as? Number)?.toInt()?.coerceAtLeast(0) ?: 0,
                locale = AppStrings.supportedLanguage(trimmed("locale", 16)),
                stopAllowed = (raw("canStop") as? Boolean) ?: true,
            )
        }

        fun pick(phone: LiveContent?, agent: LiveContent?): LiveContent? = phone ?: agent

        fun groupFor(hostEncoded: String, sessionId: String): String {
            val parsed = runCatching { Json.parse(hostEncoded) as? Map<*, *> }.getOrNull()
            val kind = (parsed?.get("kind") as? String)?.takeIf { it.isNotEmpty() }
            val id = (parsed?.get("id") as? String)?.takeIf { it.isNotEmpty() }
            return if (kind != null && id != null) "$kind:$id|$sessionId" else "live|$sessionId"
        }

        const val TITLE_MAX = 80
        const val TEXT_MAX = 160
        const val CHIP_MAX = 12
        const val FOCUS_CHIP_MAX = 12
        const val ACTION_LABEL_MAX = 32
    }
}
