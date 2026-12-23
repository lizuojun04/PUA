package io.github.ccch1mneyyy.dsh_app.nativemedia

import io.github.ccch1mneyyy.dsh_app.nativemedia.SpeechGate.Edge
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class SpeechGateTest {
    private var now = 0L

    private fun SpeechGate.feed(db: Double, frames: Int): List<Edge> =
        (0 until frames).map { consume(db, now).also { now += SpeechGate.FRAME_MS } }.filter { it != Edge.NONE }

    @Test fun quietRoomThenSpeechStartsAndEnds() {
        val g = SpeechGate()
        assertEquals(emptyList<Edge>(), g.feed(-62.0, 100))
        assertEquals(emptyList<Edge>(), g.feed(-30.0, 5))
        assertEquals(emptyList<Edge>(), g.feed(-62.0, 10))
        assertEquals(listOf(Edge.START), g.feed(-30.0, 40))
        assertTrue(g.isSpeaking)
        assertEquals(emptyList<Edge>(), g.feed(-62.0, 20))
        assertEquals(emptyList<Edge>(), g.feed(-30.0, 10))
        assertEquals(emptyList<Edge>(), g.feed(-62.0, 49))
        assertEquals(listOf(Edge.END), g.feed(-62.0, 1))
    }

    @Test fun quickAndPatientEndSoonerAndLater() {
        for ((pause, frames) in listOf(TurnPause.QUICK to 35, TurnPause.PATIENT to 80)) {
            val g = SpeechGate(pause = pause)
            g.feed(-62.0, 100)
            g.feed(-30.0, 10)
            assertEquals(emptyList<Edge>(), g.feed(-62.0, frames - 1))
            assertEquals(listOf(Edge.END), g.feed(-62.0, 1))
        }
    }

    @Test fun theClipsEchoIsHeldToAHigherBar() {
        val g = SpeechGate(echoCancelled = true)
        g.feed(-62.0, 100)
        g.setPlaying(true, now)
        assertEquals(emptyList<Edge>(), g.feed(-42.0, 200))
        assertEquals(listOf(Edge.START), g.feed(-25.0, 20))
    }

    @Test fun theEchoDoesNotLiftTheFloor() {
        val g = SpeechGate()
        g.feed(-62.0, 100)
        g.setPlaying(true, now)
        g.feed(-42.0, 500)
        g.setPlaying(false, now)
        assertEquals(listOf(Edge.START), g.feed(-44.0, 10))
    }

    @Test fun theFirstMomentsOfAClipAreIgnored() {
        val g = SpeechGate()
        g.feed(-62.0, 100)
        g.setPlaying(true, now)
        assertEquals(emptyList<Edge>(), g.feed(-20.0, (SpeechGate.SETTLE_MS / SpeechGate.FRAME_MS).toInt()))
        assertEquals(listOf(Edge.START), g.feed(-20.0, SpeechGate.PLAY_START_FRAMES))
    }

    @Test fun withoutEchoCancellationTheBarIsHigherStill() {
        val g = SpeechGate(echoCancelled = false)
        g.feed(-62.0, 100)
        g.setPlaying(true, now)
        g.feed(-62.0, 30)
        assertEquals(emptyList<Edge>(), g.feed(-35.0, 100))
        assertEquals(listOf(Edge.START), g.feed(-28.0, 20))
    }

    @Test fun levels() {
        assertEquals(-100.0, SpeechGate.levelOf(ShortArray(320), 320), 0.0)
        val full = ShortArray(320) { if (it % 2 == 0) Short.MAX_VALUE else Short.MIN_VALUE }
        assertEquals(0.0, SpeechGate.levelOf(full, 320), 0.01)
        assertEquals(-100.0, SpeechGate.levelOf(full, 0), 0.0)
    }
}
