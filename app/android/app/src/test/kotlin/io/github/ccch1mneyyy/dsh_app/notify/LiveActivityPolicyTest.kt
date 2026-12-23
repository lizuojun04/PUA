package io.github.ccch1mneyyy.dsh_app.notify

import io.github.ccch1mneyyy.dsh_app.runtime.VendorSettings
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class LiveActivityPolicyTest {
    private fun content(kind: LiveContent.Kind) = LiveContent(
        kind = kind,
        title = "Chat",
        text = "Working",
        chip = "Work",
        publicText = "DSH is working",
    )

    @Test fun nullTransitionHoldsOnlyForActiveRunningAndCancelsOtherwise() {
        val running = content(LiveContent.Kind.RUNNING)
        assertEquals(
            LiveNullAction.HOLD,
            decideNullTransition(permitted = true, explicitClear = false, currentShown = running, holdExpired = false),
        )
        assertEquals(
            LiveNullAction.CANCEL_NOW,
            decideNullTransition(permitted = true, explicitClear = false, currentShown = running, holdExpired = true),
        )
        assertEquals(
            LiveNullAction.CANCEL_NOW,
            decideNullTransition(permitted = false, explicitClear = false, currentShown = running, holdExpired = false),
        )
        assertEquals(
            LiveNullAction.CANCEL_NOW,
            decideNullTransition(permitted = true, explicitClear = true, currentShown = running, holdExpired = false),
        )
        for (kind in listOf(LiveContent.Kind.DONE, LiveContent.Kind.FAILED, LiveContent.Kind.WAITING, LiveContent.Kind.PHONE)) {
            assertEquals(
                LiveNullAction.CANCEL_NOW,
                decideNullTransition(permitted = true, explicitClear = false, currentShown = content(kind), holdExpired = false),
            )
        }
        assertEquals(
            LiveNullAction.CANCEL_NOW,
            decideNullTransition(permitted = true, explicitClear = false, currentShown = null, holdExpired = false),
        )
    }

    @Test fun throttleDelayRespectsMinGapAndImmediateBypass() {
        assertEquals(400L, throttleDelayMs(lastPostedAtMs = 1_000L, nowMs = 1_200L, minGapMs = 600L))
        assertEquals(0L, throttleDelayMs(lastPostedAtMs = 1_000L, nowMs = 1_600L, minGapMs = 600L))
        assertEquals(0L, throttleDelayMs(lastPostedAtMs = 1_000L, nowMs = 2_000L, minGapMs = 600L))
        assertEquals(0L, throttleDelayMs(lastPostedAtMs = 1_000L, nowMs = 1_100L, minGapMs = 600L, immediate = true))
    }

    @Test fun liveStatusExposesFocusNeedsEnableChannelBlockedAndBackend() {
        val hyperOsOff = computeLiveStatus(
            canPromote = false,
            promotionPageAvailable = false,
            focusProtocol = 2,
            focusAllowed = false,
            channelBlocked = false,
            promotable = null,
            sdk = 35,
            vendor = VendorSettings.XIAOMI,
        )
        assertTrue(hyperOsOff.supported)
        assertFalse(hyperOsOff.allowed)
        assertTrue(hyperOsOff.focusNeedsEnable)
        assertTrue(hyperOsOff.settings)
        assertEquals("none", hyperOsOff.backend)

        val channelMuted = computeLiveStatus(
            canPromote = true,
            promotionPageAvailable = true,
            focusProtocol = 0,
            focusAllowed = false,
            channelBlocked = true,
            promotable = false,
            sdk = 36,
            vendor = VendorSettings.OPPO,
        )
        assertTrue(channelMuted.supported)
        assertFalse(channelMuted.allowed)
        assertTrue(channelMuted.channelBlocked)
        assertTrue(channelMuted.canPromote)
        assertFalse(channelMuted.focusNeedsEnable)
        assertEquals("android16", channelMuted.backend)
        assertEquals(false, channelMuted.toMap()["promotable"])

        val dual = computeLiveStatus(
            canPromote = true,
            promotionPageAvailable = true,
            focusProtocol = 3,
            focusAllowed = true,
            channelBlocked = false,
            promotable = true,
            sdk = 36,
            vendor = VendorSettings.XIAOMI,
        )
        assertTrue(dual.supported)
        assertTrue(dual.allowed)
        assertFalse(dual.focusNeedsEnable)
        assertEquals("android16+xiaomi_focus", dual.backend)
        assertEquals(true, dual.toMap()["xiaomiFocus"])
        assertEquals(true, dual.toMap()["focusAllowed"])
        assertEquals(true, dual.toMap()["promotable"])

        val focusOnly = computeLiveStatus(
            canPromote = false,
            promotionPageAvailable = false,
            focusProtocol = 2,
            focusAllowed = true,
            channelBlocked = false,
            promotable = null,
            sdk = 35,
            vendor = VendorSettings.XIAOMI,
        )
        assertTrue(focusOnly.supported)
        assertTrue(focusOnly.allowed)
        assertEquals("xiaomi_focus", focusOnly.backend)
        assertNull(focusOnly.toMap()["promotable"])

        val old = computeLiveStatus(
            canPromote = false,
            promotionPageAvailable = false,
            focusProtocol = 0,
            focusAllowed = false,
            channelBlocked = false,
            promotable = null,
            sdk = 34,
            vendor = VendorSettings.VIVO,
        )
        assertFalse(old.supported)
        assertFalse(old.allowed)
        assertFalse(old.settings)
        assertFalse(old.focusNeedsEnable)
        assertEquals("none", old.backend)
    }

    @Test fun islandSupportAllowsPixelSamsungAndGlobalVivoWhenPromotable() {
        assertEquals(true to true, computeIslandSupport(null, canPromote = true, focusAllowed = false, enabled = true, posts = true))
        assertEquals(true to true, computeIslandSupport(VendorSettings.SAMSUNG, canPromote = true, focusAllowed = false, enabled = true, posts = true))
        assertEquals(true to true, computeIslandSupport(VendorSettings.VIVO, canPromote = true, focusAllowed = false, enabled = true, posts = true))
        assertEquals(false to false, computeIslandSupport(VendorSettings.VIVO, canPromote = false, focusAllowed = false, enabled = true, posts = true))
        assertEquals(true to false, computeIslandSupport(VendorSettings.OPPO, canPromote = false, focusAllowed = false, enabled = true, posts = true))
        assertEquals(true to false, computeIslandSupport(VendorSettings.HONOR, canPromote = false, focusAllowed = false, enabled = true, posts = true))
        assertEquals(true to false, computeIslandSupport(null, canPromote = true, focusAllowed = false, enabled = true, posts = false))
    }

    @Test fun approvalActionPayloadMatchesWireContractAndLegacyKeys() {
        val payload = buildApprovalActionPayload(
            host = "{\"kind\":\"ssh\",\"id\":\"lab\"}",
            group = "ssh:lab|s9",
            sessionId = "s9",
            requestId = "evt-7",
            decision = "allowed-once",
        )
        assertEquals("approval", payload["kind"])
        assertEquals("{\"kind\":\"ssh\",\"id\":\"lab\"}", payload["host"])
        assertEquals("ssh:lab|s9", payload["group"])
        assertEquals("evt-7", payload["key"])
        assertEquals("s9", payload["sessionId"])
        assertEquals("evt-7", payload["eventId"])
        assertEquals("evt-7", payload["requestId"])
        assertEquals("allowed-once", payload["decision"])
        assertFalse(payload.containsKey("actionId"))
        assertFalse(payload.containsKey("requestToken"))

        val distinctKey = buildApprovalActionPayload(
            host = "{\"kind\":\"local\",\"id\":\"local\"}",
            group = "local:local|s1",
            sessionId = "s1",
            requestId = "evt-9",
            decision = "rejected",
            key = "custom-key",
        )
        assertEquals("custom-key", distinctKey["key"])
        assertEquals("evt-9", distinctKey["eventId"])
        assertEquals("evt-9", distinctKey["requestId"])
    }

    @Test fun android16PromotionConstantsRemainStringLiterals() {
        assertEquals("android.requestPromotedOngoing", LiveActivity.EXTRA_REQUEST_PROMOTED_ONGOING)
        assertEquals("android.settings.APP_NOTIFICATION_PROMOTION_SETTINGS", LiveActivity.ACTION_APP_NOTIFICATION_PROMOTION_SETTINGS)
    }

    @Test fun badgeSubTextAndExpandedBodySurfaceConcurrentCountSafely() {
        assertEquals("+2", liveBadgeSubText(badgeCount = 2, locked = false))
        assertEquals(
            "Run: git push · +2",
            formatLiveExpandedBody("Run: git push", badgeCount = 2, locked = false, processingApproval = false),
        )
        assertEquals(
            "+3",
            formatLiveExpandedBody("", badgeCount = 3, locked = false, processingApproval = false),
        )
        assertEquals(
            "Pending · +2",
            formatLiveExpandedBody("Pending · +2", badgeCount = 2, locked = false, processingApproval = false),
        )

        assertNull(liveBadgeSubText(badgeCount = 0, locked = false))
        assertNull(liveBadgeSubText(badgeCount = 2, locked = true))
        assertEquals(
            "Run: git push",
            formatLiveExpandedBody("Run: git push", badgeCount = 2, locked = true, processingApproval = false),
        )
        assertEquals(
            "Processing",
            formatLiveExpandedBody("Processing", badgeCount = 2, locked = false, processingApproval = true),
        )
    }
}
