package io.github.ccch1mneyyy.dsh_app.phone.a11y

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class OverlayPrefsTest {
    @Test fun defaultsKeepTheIslandAsLeftAndFadeTheBallTo70Percent() {
        val p = OverlayPrefs()
        assertEquals(0.7f, p.idleOpacity)
        assertFalse(p.autoFold)
        assertTrue(p.edgeGlow)
        assertTrue(p.systemIsland)
        assertEquals(
            mapOf("idleOpacity" to 0.7f.toDouble(), "autoCollapse" to false, "edgeGlow" to true, "systemIsland" to true),
            p.toMap(),
        )
        assertTrue(p.copy(autoFold = true).toMap()["autoCollapse"] as Boolean)
        assertFalse(p.copy(edgeGlow = false).toMap()["edgeGlow"] as Boolean)
        assertFalse(p.copy(systemIsland = false).toMap()["systemIsland"] as Boolean)
    }

    @Test fun opacityStaysWithin30And100Percent() {
        assertEquals(0.3f, OverlayPrefs.clampOpacity(0.05f))
        assertEquals(1f, OverlayPrefs.clampOpacity(1.4f))
        assertEquals(0.55f, OverlayPrefs.clampOpacity(0.55f))
        assertEquals(0.67f, OverlayPrefs.clampOpacity(0.6666f))
        assertEquals(OverlayPrefs.DEFAULT_OPACITY, OverlayPrefs.clampOpacity(Float.NaN))
    }
}
