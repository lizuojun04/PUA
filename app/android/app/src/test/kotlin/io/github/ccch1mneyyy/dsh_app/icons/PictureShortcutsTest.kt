package io.github.ccch1mneyyy.dsh_app.icons

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class PictureShortcutsTest {
    @Test fun anEmptyNameIsTheApps() {
        assertEquals("PUA", PictureShortcuts.label(null))
        assertEquals("PUA", PictureShortcuts.label("   "))
    }

    @Test fun namesAreOneLineAndCutByCharacter() {
        assertEquals("我的 助手", PictureShortcuts.label("  我的\n 助手 "))
        val long = "鲸".repeat(30)
        assertEquals("鲸".repeat(24), PictureShortcuts.label(long))
        val emoji = "🐋".repeat(30)
        assertEquals("🐋".repeat(24), PictureShortcuts.label(emoji))
    }

    @Test fun eachPictureIsItsOwnShortcut() {
        assertNotEquals(PictureShortcuts.id(1), PictureShortcuts.id(2))
        assertTrue(PictureShortcuts.id(5).startsWith(PictureShortcuts.PREFIX))
        assertTrue(!PictureShortcuts.id(5).startsWith("chat:"))
    }
}
