package io.github.ccch1mneyyy.dsh_app.notify

import android.app.KeyguardManager
import android.app.Notification
import android.content.Context
import android.graphics.drawable.Icon
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.SystemClock
import android.provider.Settings
import io.github.ccch1mneyyy.dsh_app.i18n.AppStrings
import io.github.ccch1mneyyy.dsh_app.phone.Json
import io.github.ccch1mneyyy.dsh_app.runtime.VendorSettings
import java.util.Locale

object XiaomiFocus {
    const val EXTRA_PARAM = "miui.focus.param"
    const val EXTRA_PICS = "miui.focus.pics"
    const val EXTRA_ACTIONS = "miui.focus.actions"
    const val PIC_ICON = "miui.focus.pic_icon"
    const val ACTION_PREFIX = "miui.focus.action_"

    const val BUSINESS_ID = "dsh_live"

    private const val PROTOCOL_SETTING = "notification_focus_protocol"
    private const val PROVIDER = "content://miui.statusbar.notification.public"
    private const val CHECK_TTL_MS = 60_000L

    const val PARAM_MAX_BYTES = 3072

    const val ISLAND_CHARS = 6
    private const val MAX_ACTIONS = 2

    data class ActionRef(val key: String, val title: String)

    @Volatile private var checked: Pair<Long, Boolean>? = null

    private val shortEnglish = mapOf(
        "working" to "Work",
        "thinking" to "Think",
        "approve" to "Wait",
        "approval" to "Wait",
        "waiting" to "Wait",
        "confirm" to "Wait",
        "question" to "Ask",
        "reply" to "Ask",
        "answer" to "Ask",
        "helpers" to "Help",
        "juggling" to "Help",
        "subagents" to "Help",
        "tidying" to "Tidy",
        "sweeping" to "Tidy",
        "compacting" to "Tidy",
        "failed" to "Fail",
        "error" to "Fail",
        "acting" to "Run",
        "running" to "Run",
        "phone" to "Phone",
        "paused" to "Pause",
        "done" to "Done",
        "finished" to "Done",
        "completed" to "Done",
    )

    private fun kindFallback(kind: LiveContent.Kind): String = when (kind) {
        LiveContent.Kind.PHONE -> "Phone"
        LiveContent.Kind.WAITING -> "Wait"
        LiveContent.Kind.RUNNING -> "Run"
        LiveContent.Kind.DONE -> "Done"
        LiveContent.Kind.FAILED -> "Fail"
    }

    fun shortWord(c: LiveContent, locked: Boolean = false): String {
        val candidate = c.focusChip?.trim()?.takeIf { it.isNotEmpty() }
            ?: c.chip?.trim()?.takeIf { it.isNotEmpty() }
            ?: if (locked) return kindFallback(c.kind) else c.title.trim().takeIf { it.isNotEmpty() }
            ?: return kindFallback(c.kind)
        return fitIslandWord(candidate, c.kind)
    }

    internal fun fitIslandWord(raw: String, kind: LiveContent.Kind): String {
        val trimmed = raw.trim()
        if (trimmed.isEmpty()) return kindFallback(kind)
        if (trimmed.length <= ISLAND_CHARS) return trimmed
        shortEnglish[trimmed.lowercase(Locale.ROOT)]?.let { return it }
        val hasAsciiWord = trimmed.any { it in 'A'..'Z' || it in 'a'..'z' }
        if (hasAsciiWord) {
            val firstWord = trimmed.split(Regex("[\\s·,.:/\\-]+")).firstOrNull { it.isNotEmpty() }
            if (firstWord != null) {
                shortEnglish[firstWord.lowercase(Locale.ROOT)]?.let { return it }
                if (firstWord.length <= ISLAND_CHARS) return firstWord
            }
            return kindFallback(kind)
        }
        return trimmed.take(ISLAND_CHARS)
    }

    fun param(
        c: LiveContent,
        locked: Boolean = false,
        protocolVersion: Int = 1,
        actions: List<ActionRef> = emptyList(),
    ): String {
        val word = shortWord(c, locked = locked)
        val proto = protocolVersion.coerceIn(1, 3)
        val visibleActions = if (locked) emptyList() else actions.take(MAX_ACTIONS)
        var title = if (locked) AppStrings.APP_NAME else c.title
        var text = if (locked) c.publicText else c.text
        while (true) {
            val json = Json.write(template(c, word, title, text, proto, visibleActions, locked))
            if (json.toByteArray(Charsets.UTF_8).size <= PARAM_MAX_BYTES || (title.length <= 8 && text.isEmpty())) return json
            if (text.isNotEmpty()) text = text.take(text.length / 2) else title = title.take(title.length / 2)
        }
    }

    private fun template(
        c: LiveContent,
        word: String,
        title: String,
        text: String,
        protocolVersion: Int,
        actions: List<ActionRef>,
        locked: Boolean,
    ): Map<String, Any?> {
        val pic = mapOf("type" to 1, "pic" to PIC_ICON)
        val bigIsland = LinkedHashMap<String, Any?>().apply {
            put(
                "imageTextInfoLeft",
                mapOf(
                    "type" to 1,
                    "picInfo" to pic,
                    "textInfo" to mapOf("title" to word),
                ),
            )
            if (c.badgeCount > 0) {
                put("textInfo", mapOf("title" to "+${c.badgeCount}"))
            }
        }
        val ticker = if (locked) {
            text.ifEmpty { word }
        } else {
            "$word · $title"
        }
        val v2 = LinkedHashMap<String, Any?>().apply {
            put("protocol", protocolVersion)
            put("business", BUSINESS_ID)
            put("updatable", true)
            put("enableFloat", false)
            put("ticker", ticker)
            put("aodTitle", word)
            put(
                "param_island",
                mapOf(
                    "islandProperty" to 1,
                    "bigIslandArea" to bigIsland,
                    "smallIslandArea" to mapOf("picInfo" to pic),
                ),
            )
            put("baseInfo", mapOf("type" to 2, "title" to title, "content" to text))
            if (actions.isNotEmpty()) {
                put(
                    "actions",
                    actions.map { ref ->
                        mapOf(
                            "type" to 0,
                            "action" to ref.key,
                            "actionTitle" to ref.title,
                        )
                    },
                )
            }
        }
        return mapOf("param_v2" to v2)
    }

    fun invalidate() {
        checked = null
    }

    fun apply(
        context: Context,
        builder: Notification.Builder,
        c: LiveContent,
        picture: Icon,
        locked: Boolean = isKeyguardLocked(context),
        actions: List<Pair<ActionRef, Notification.Action>> = emptyList(),
    ) {
        if (!allowed(context)) return
        val visibleActions = if (locked) emptyList() else actions.take(MAX_ACTIONS)
        val proto = protocol(context).coerceAtLeast(1)
        val json = param(c, locked = locked, protocolVersion = proto, actions = visibleActions.map { it.first })
        builder.addExtras(
            Bundle().apply {
                putString(EXTRA_PARAM, json)
                putBundle(EXTRA_PICS, Bundle().apply { putParcelable(PIC_ICON, picture) })
                if (visibleActions.isNotEmpty()) {
                    putBundle(
                        EXTRA_ACTIONS,
                        Bundle().apply {
                            for ((ref, action) in visibleActions) putParcelable(ref.key, action)
                        },
                    )
                }
            },
        )
    }

    fun allowed(context: Context, fresh: Boolean = false): Boolean {
        val now = SystemClock.elapsedRealtime()
        if (!fresh) {
            checked?.let { (at, ok) -> if (now - at < CHECK_TTL_MS) return ok }
        }
        val ok = protocol(context) >= 1 && canShowFocus(context)
        checked = now to ok
        return ok
    }

    fun protocol(context: Context): Int {
        if (VendorSettings.vendorOf(Build.MANUFACTURER, Build.BRAND) != VendorSettings.XIAOMI) return 0
        return runCatching { Settings.System.getInt(context.contentResolver, PROTOCOL_SETTING, 0) }.getOrDefault(0)
    }

    private fun isKeyguardLocked(context: Context): Boolean = runCatching {
        (context.getSystemService(Context.KEYGUARD_SERVICE) as? KeyguardManager)?.isKeyguardLocked == true
    }.getOrDefault(false)

    private fun canShowFocus(context: Context): Boolean = runCatching {
        val extras = Bundle().apply { putString("package", context.packageName) }
        context.contentResolver.call(Uri.parse(PROVIDER), "canShowFocus", null, extras)?.getBoolean("canShowFocus", false) == true
    }.getOrDefault(false)
}
