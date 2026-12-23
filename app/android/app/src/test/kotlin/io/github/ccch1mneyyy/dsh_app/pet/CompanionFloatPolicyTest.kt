package io.github.ccch1mneyyy.dsh_app.pet

import org.junit.Assert.*
import org.junit.Test

class CompanionFloatPolicyTest {
    @Test fun sheTucksWhenIdleSinceHerLastBubbleAndOnlyWhileNothingGoesOn() {
        val tuck = CompanionTuck(30_000)
        fun at(now: Long, bubble: Boolean = false, held: Boolean = bubble, blocked: Boolean = false,
            calm: Boolean = true) = tuck.wanted(bubble, held, blocked, calm, lastCallAt = 0, now = now)
        assertTrue(at(30_000))
        assertFalse(at(30_000, calm = false))
        assertFalse(at(40_000, bubble = true))
        assertFalse(at(60_000))
        assertTrue(at(70_000))
        assertFalse(at(70_000, blocked = true))
    }

    @Test fun putAwayByHandTakesHerReplyAlongButNotTheNextOne() {
        val tuck = CompanionTuck(30_000)
        fun want(bubble: Boolean = false) = tuck.wanted(bubble, held = false, blocked = false,
            calm = false, lastCallAt = 0, now = 1_000)
        tuck.putAway("companion:r1")
        assertTrue(want())
        tuck.tucked = true
        assertTrue(tuck.keeps("companion:r1"))
        assertFalse(tuck.keeps("companion:r2"))
        assertFalse(want(bubble = true))
        tuck.tucked = false
        assertFalse(tuck.keeps("companion:r1"))
        assertFalse(want())
        tuck.putAway(null)
        tuck.letGo()
        assertFalse(want())
    }
}
