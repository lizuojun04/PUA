package io.github.ccch1mneyyy.dsh_app.pet

import android.app.Notification
import android.app.NotificationManager
import android.content.Context
import android.media.AudioManager
import android.os.SystemClock
import java.util.concurrent.ConcurrentHashMap

object ResultSilence {
    private const val FLUTTER_PREFS = "FlutterSharedPreferences"
    private const val KEY_FEEL_SOUNDS = "flutter.feel.sounds"
    private const val KEY_FEEL_HAPTICS = "flutter.feel.haptics"
    private const val KIND_FAILED = "failed"
    private const val KIND_TEST = "test"

    fun petSpeaks(visibility: Visibility, attached: Boolean, systemShown: Boolean, quiet: Boolean): Boolean =
        visibility == Visibility.SHOWN && attached && systemShown && !quiet

    fun petWillGiveFeedback(
        feelSounds: Boolean,
        feelHaptics: Boolean,
        ringerNormal: Boolean = true,
        channelHasSound: Boolean = true,
    ): Boolean {
        if (!feelSounds && !feelHaptics) return false
        if (ringerNormal && channelHasSound && !feelSounds) return false
        return true
    }

    fun silenced(
        attention: Boolean,
        petSpeaks: Boolean,
        kind: String = "",
        petFeedbackEnabled: Boolean = true,
    ): Boolean {
        if (attention) return false
        if (kind == KIND_FAILED || kind == KIND_TEST) return false
        return petSpeaks && petFeedbackEnabled
    }

    private val audible = ConcurrentHashMap<String, Long>()

    fun rangFor(sessionId: String?, now: Long, withinMs: Long): Boolean =
        sessionId != null && audible[sessionId]?.let { now - it < withinMs } == true

    fun apply(
        builder: Notification.Builder,
        group: String,
        attention: Boolean,
        sessionId: String,
        kind: String = "",
        context: Context? = null,
        channelId: String? = null,
    ) {
        val feedbackEnabled = if (context != null) readPetFeedbackEnabled(context, channelId) else true
        if (!silenced(attention, PetOverlay.speaksForResults, kind = kind, petFeedbackEnabled = feedbackEnabled)) {
            if (!attention) {
                val now = SystemClock.uptimeMillis()
                audible.entries.removeIf { now - it.value > 60_000 }
                audible[sessionId] = now
            }
            return
        }
        builder.setGroup(group).setGroupAlertBehavior(Notification.GROUP_ALERT_SUMMARY)
    }

    private fun readPetFeedbackEnabled(context: Context, channelId: String?): Boolean = runCatching {
        val app = context.applicationContext ?: context
        val prefs = app.getSharedPreferences(FLUTTER_PREFS, Context.MODE_PRIVATE)
        val feelSounds = prefs.getBoolean(KEY_FEEL_SOUNDS, true)
        val feelHaptics = prefs.getBoolean(KEY_FEEL_HAPTICS, true)
        val ringer = app.getSystemService(AudioManager::class.java)?.ringerMode ?: AudioManager.RINGER_MODE_NORMAL
        val nm = app.getSystemService(NotificationManager::class.java)
        val channelHasSound = channelId?.let { nm?.getNotificationChannel(it)?.sound != null } ?: true
        petWillGiveFeedback(
            feelSounds = feelSounds,
            feelHaptics = feelHaptics,
            ringerNormal = ringer == AudioManager.RINGER_MODE_NORMAL,
            channelHasSound = channelHasSound,
        )
    }.getOrDefault(true)
}
