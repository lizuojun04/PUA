package io.github.ccch1mneyyy.dsh_app.pet

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class ResultSilenceTest {
    @Test fun resultsGoQuietOnlyWhileThePetSpeaks() {
        val speaks = ResultSilence.petSpeaks(Visibility.SHOWN, attached = true, systemShown = true, quiet = false)
        assertTrue(speaks)
        assertTrue(ResultSilence.silenced(attention = false, petSpeaks = speaks))
        assertFalse(ResultSilence.silenced(attention = true, petSpeaks = speaks))
    }

    @Test fun anythingElseAlertsAsUsual() {
        for ((v, attached, shown, quiet) in listOf(
            Quad(Visibility.SHOWN, true, true, true),
            Quad(Visibility.PAUSED, true, true, false),
            Quad(Visibility.HIDDEN, false, true, false),
            Quad(Visibility.SHOWN, false, true, false),
            Quad(Visibility.SHOWN, true, false, false),
        )) {
            val speaks = ResultSilence.petSpeaks(v, attached, shown, quiet)
            assertFalse("$v $attached $shown $quiet", speaks)
            assertFalse(ResultSilence.silenced(attention = false, petSpeaks = speaks))
        }
    }

    private data class Quad(val v: Visibility, val attached: Boolean, val shown: Boolean, val quiet: Boolean)
}
