package io.github.ccch1mneyyy.dsh_app.notify

import android.app.Notification
import io.github.ccch1mneyyy.dsh_app.pet.ResultSilence
import io.github.ccch1mneyyy.dsh_app.pet.Visibility
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class ChatNotifierPolicyTest {
    private val accent = 0xFF4D6BFE.toInt()

    @Test fun selectsDedicatedFailedChannelColorAndCategory() {
        val failed = computeAlertDelivery(
            kind = "failed",
            attention = false,
            reAlert = true,
            isReveal = false,
            processing = false,
            previousChannelId = null,
            accentColor = accent,
        )
        assertEquals(ChatNotifier.CHANNEL_FAILED, failed.channelId)
        assertEquals(ChatNotifier.FAILED_COLOR_ARGB, failed.colorArgb)
        assertEquals(Notification.CATEGORY_ERROR, failed.category)
        assertFalse(failed.onlyAlertOnce)
        assertFalse(failed.cancelExistingFirst)

        val done = computeAlertDelivery(
            kind = "done",
            attention = false,
            reAlert = true,
            isReveal = false,
            processing = false,
            previousChannelId = null,
            accentColor = accent,
        )
        assertEquals(ChatNotifier.CHANNEL_DONE, done.channelId)
        assertEquals(accent, done.colorArgb)
        assertNull(done.category)
        assertFalse(done.onlyAlertOnce)

        val attention = computeAlertDelivery(
            kind = "approval",
            attention = true,
            reAlert = true,
            isReveal = false,
            processing = false,
            previousChannelId = null,
            accentColor = accent,
        )
        assertEquals(ChatNotifier.CHANNEL_ATTENTION, attention.channelId)
        assertEquals(accent, attention.colorArgb)
        assertEquals(Notification.CATEGORY_REMINDER, attention.category)
        assertFalse(attention.onlyAlertOnce)

        val attentionWins = computeAlertDelivery(
            kind = "failed",
            attention = true,
            reAlert = true,
            isReveal = false,
            processing = false,
            previousChannelId = null,
            accentColor = accent,
        )
        assertEquals(ChatNotifier.CHANNEL_ATTENTION, attentionWins.channelId)
    }

    @Test fun reAlertControlsOnlyAlertOnceAndChannelSwitchCancel() {
        val turn2Done = computeAlertDelivery(
            kind = "done",
            attention = false,
            reAlert = true,
            isReveal = false,
            processing = false,
            previousChannelId = ChatNotifier.CHANNEL_DONE,
            accentColor = accent,
        )
        assertFalse(turn2Done.onlyAlertOnce)
        assertFalse(turn2Done.cancelExistingFirst)

        val doneToFailed = computeAlertDelivery(
            kind = "failed",
            attention = false,
            reAlert = true,
            isReveal = false,
            processing = false,
            previousChannelId = ChatNotifier.CHANNEL_DONE,
            accentColor = accent,
        )
        assertEquals(ChatNotifier.CHANNEL_FAILED, doneToFailed.channelId)
        assertFalse(doneToFailed.onlyAlertOnce)
        assertTrue(doneToFailed.cancelExistingFirst)

        val failedToDone = computeAlertDelivery(
            kind = "done",
            attention = false,
            reAlert = true,
            isReveal = false,
            processing = false,
            previousChannelId = ChatNotifier.CHANNEL_FAILED,
            accentColor = accent,
        )
        assertEquals(ChatNotifier.CHANNEL_DONE, failedToDone.channelId)
        assertFalse(failedToDone.onlyAlertOnce)
        assertTrue(failedToDone.cancelExistingFirst)

        val redelivery = computeAlertDelivery(
            kind = "approval",
            attention = true,
            reAlert = false,
            isReveal = false,
            processing = false,
            previousChannelId = ChatNotifier.CHANNEL_DONE,
            accentColor = accent,
        )
        assertTrue(redelivery.onlyAlertOnce)
        assertFalse(redelivery.cancelExistingFirst)

        val unlockReveal = computeAlertDelivery(
            kind = "failed",
            attention = false,
            reAlert = true,
            isReveal = true,
            processing = false,
            previousChannelId = ChatNotifier.CHANNEL_DONE,
            accentColor = accent,
        )
        assertTrue(unlockReveal.onlyAlertOnce)
        assertFalse(unlockReveal.cancelExistingFirst)

        val processing = computeAlertDelivery(
            kind = "approval",
            attention = true,
            reAlert = true,
            isReveal = false,
            processing = true,
            previousChannelId = ChatNotifier.CHANNEL_ATTENTION,
            accentColor = accent,
        )
        assertTrue(processing.onlyAlertOnce)
        assertFalse(processing.cancelExistingFirst)
    }

    @Test fun summaryInboxSelectsRecentActiveLinesUpToCap() {
        val lines = linkedMapOf(
            1 to "First",
            2 to "Second",
            3 to "Third",
            4 to "Fourth",
            5 to "Fifth",
            6 to "Sixth",
            7 to "Seventh",
        )
        assertEquals(
            listOf("Third", "Fourth", "Fifth", "Sixth", "Seventh"),
            selectSummaryInboxLines(lines, activeIds = setOf(1, 2, 3, 4, 5, 6), justPostedId = 7),
        )
        assertEquals(
            listOf("Second", "Fifth", "Seventh"),
            selectSummaryInboxLines(lines, activeIds = setOf(2, 5), justPostedId = 7),
        )
        assertEquals(
            listOf("Fifth", "Sixth", "Seventh"),
            selectSummaryInboxLines(lines, activeIds = emptySet(), maxLines = 3),
        )
    }

    @Test fun resultSilenceNeverSilencesFailedTestOrSilentPetFeedback() {
        val speaks = ResultSilence.petSpeaks(Visibility.SHOWN, attached = true, systemShown = true, quiet = false)
        assertTrue(speaks)

        assertFalse(ResultSilence.silenced(attention = false, petSpeaks = speaks, kind = "failed", petFeedbackEnabled = true))
        assertFalse(ResultSilence.silenced(attention = false, petSpeaks = speaks, kind = "test", petFeedbackEnabled = true))
        assertFalse(ResultSilence.silenced(attention = true, petSpeaks = speaks, kind = "approval", petFeedbackEnabled = true))

        assertTrue(ResultSilence.silenced(attention = false, petSpeaks = speaks, kind = "done", petFeedbackEnabled = true))
        assertFalse(ResultSilence.silenced(attention = false, petSpeaks = speaks, kind = "done", petFeedbackEnabled = false))

        assertTrue(ResultSilence.petWillGiveFeedback(feelSounds = true, feelHaptics = true, ringerNormal = true, channelHasSound = true))
        assertFalse(ResultSilence.petWillGiveFeedback(feelSounds = false, feelHaptics = true, ringerNormal = true, channelHasSound = true))
        assertFalse(ResultSilence.petWillGiveFeedback(feelSounds = false, feelHaptics = false, ringerNormal = false, channelHasSound = false))
        assertTrue(ResultSilence.petWillGiveFeedback(feelSounds = false, feelHaptics = true, ringerNormal = false, channelHasSound = true))
        assertTrue(ResultSilence.petWillGiveFeedback(feelSounds = false, feelHaptics = true, ringerNormal = true, channelHasSound = false))
    }

    @Test fun finishActionCancelsShadeWhenAnsweredFromAnotherSurface() {
        assertEquals(FinishActionMode.SHOW_RESULT, decideFinishAction(hasOwnDecision = true, result = "handled"))
        assertEquals(FinishActionMode.SHOW_RESULT, decideFinishAction(hasOwnDecision = true, result = "gone"))
        assertEquals(FinishActionMode.SHOW_RESULT, decideFinishAction(hasOwnDecision = true, result = "failed"))

        assertEquals(FinishActionMode.CANCEL_SHADE, decideFinishAction(hasOwnDecision = false, result = "handled"))
        assertEquals(FinishActionMode.CANCEL_SHADE, decideFinishAction(hasOwnDecision = false, result = "gone"))

        assertEquals(FinishActionMode.IGNORE, decideFinishAction(hasOwnDecision = false, result = "failed"))
    }
}
