package io.github.ccch1mneyyy.dsh_app.launch

import io.github.ccch1mneyyy.dsh_app.icons.LauncherIcons
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.w3c.dom.Element
import java.io.File
import javax.xml.parsers.DocumentBuilderFactory

class LaunchThemesTest {
    private val main = File("src/main")
    private val ns = "io.github.ccch1mneyyy.dsh_app"

    private fun xml(file: File): Element = DocumentBuilderFactory.newInstance().newDocumentBuilder().parse(file).documentElement

    private fun Element.children(tag: String): List<Element> {
        val nodes = getElementsByTagName(tag)
        return (0 until nodes.length).map { nodes.item(it) as Element }
    }

    private fun styles(): Map<String, Map<String, String>> =
        xml(File(main, "res/values-v31/styles.xml")).children("style").associate { style ->
            style.getAttribute("name") to style.children("item").associate { it.getAttribute("name") to it.textContent.trim() }
        }

    private fun aliasIcons(): Map<String, String> =
        xml(File(main, "AndroidManifest.xml")).children("activity-alias").associate {
            val name = it.getAttribute("android:name")
            (if (name.startsWith(".")) ns + name else name) to it.getAttribute("android:icon")
        }

    @Test fun eachIconsSplashThemeShowsTheIconItsLauncherEntryShows() {
        val styles = styles()
        val icons = aliasIcons()
        for (alias in LauncherIcons.aliases) {
            val theme = styles[LaunchThemes.forIcon(alias.variant)] ?: error("no theme for ${alias.variant}")
            val entryIcon = icons.getValue(alias.className)
            assertEquals(alias.toString(), entryIcon, theme["android:windowSplashScreenAnimatedIcon"])
            assertEquals(alias.toString(), "@mipmap/" + LauncherIcons.mipmapOf(alias.variant), entryIcon)
        }
    }

    @Test fun eachIconsSplashKeepsTheIconInThe160dpSquare() {
        fun colours(dir: String) = xml(File(main, "res/$dir/colors.xml")).children("color")
            .associate { it.getAttribute("name") to it.textContent.trim().uppercase() }
        for ((styleDir, colourDir) in listOf("values-v31" to "values", "values-night-v31" to "values-night")) {
            val colour = colours(colourDir)
            fun resolve(ref: String?) = colour[ref!!.removePrefix("@color/")] ?: error("$colourDir: no colour $ref")
            val launch = xml(File(main, "res/$styleDir/styles.xml")).children("style")
                .single { it.getAttribute("name") == LaunchThemes.BLANK }
                .children("item").associate { it.getAttribute("name") to it.textContent.trim() }
            val ground = resolve(launch["android:windowSplashScreenIconBackgroundColor"])
            val page = resolve(launch["android:windowSplashScreenBackground"])
            assertTrue(styleDir, ground != page)
            assertFalse(styleDir, ground.startsWith("#00"))
        }
        val styles = styles()
        for (variant in LauncherIcons.variants) {
            val theme = styles.getValue(LaunchThemes.forIcon(variant))
            assertEquals(variant, setOf("android:windowSplashScreenAnimatedIcon"), theme.keys)
        }
    }

    @Test fun everyThemeTheSyncCanApplyExists() {
        val styles = styles()
        for (name in LaunchThemes.all) assertTrue(name, name in styles)
        for ((name, colour) in listOf(LaunchThemes.WHITE to "@android:color/white", LaunchThemes.BLACK to "@android:color/black")) {
            val theme = styles.getValue(name)
            assertFalse(name, "android:windowSplashScreenAnimatedIcon" in theme)
            assertEquals(name, colour, theme["android:windowSplashScreenBackground"])
            assertEquals(name, colour, theme["android:windowBackground"])
        }
    }

    @Test fun theNextLaunchesShowTheChosenIcon() {
        for (variant in LauncherIcons.variants) {
            assertEquals(LaunchThemes.forIcon(variant), LaunchThemes.next(custom = null, dark = false) { variant })
        }
        assertEquals("LaunchTheme.Night", LaunchThemes.forIcon(LauncherIcons.NIGHT))
    }

    @Test fun aCustomLaunchScreenGetsAPlainSplashOnTheNearestColour() {
        fun next(backdrop: String, edge: Int? = null, dark: Boolean = false) =
            LaunchThemes.next(LaunchThemes.Custom(backdrop, edge), dark) { LauncherIcons.NIGHT }
        assertEquals(LaunchThemes.BLANK, next("auto"))
        assertEquals(LaunchThemes.WHITE, next("white"))
        assertEquals(LaunchThemes.BLACK, next("black"))
        assertEquals(LaunchThemes.BLACK, next("edge", 0xFF050608.toInt()))
        assertEquals(LaunchThemes.WHITE, next("edge", 0xFFFCFCFC.toInt()))
        assertEquals(LaunchThemes.BLANK, next("edge", 0xFFE8EEFB.toInt()))
        assertEquals(LaunchThemes.BLANK, next("edge", 0xFF1E232D.toInt(), dark = true))
        assertEquals(LaunchThemes.BLANK, next("edge", 0xFF8DB3E2.toInt()))
        assertEquals(LaunchThemes.BLANK, next("edge", null))
    }

    @Test fun onlyAnIconSplashReadsTheLauncherIcon() {
        var reads = 0
        val icon = { reads++; LauncherIcons.NIGHT }
        assertEquals(LaunchThemes.BLACK, LaunchThemes.next(LaunchThemes.Custom("black", null), false, icon))
        assertEquals(0, reads)
        assertEquals(LaunchThemes.forIcon(LauncherIcons.NIGHT), LaunchThemes.next(null, false, icon))
        assertEquals(1, reads)
    }

    @Test fun onlyTheChosenIconsOwnThemeShowsIt() {
        assertTrue(LaunchThemes.showsIcon("LaunchTheme.Night", LauncherIcons.NIGHT))
        assertFalse(LaunchThemes.showsIcon("LaunchTheme.Mist", LauncherIcons.NIGHT))
        assertFalse(LaunchThemes.showsIcon(LaunchThemes.BLANK, LauncherIcons.NIGHT))
        assertFalse(LaunchThemes.showsIcon(LaunchThemes.WHITE, LauncherIcons.MIST))
        assertFalse(LaunchThemes.showsIcon(null, LauncherIcons.MIST))
    }

    @Test fun thePlainThemesBackground() {
        assertEquals(0xFFFFFFFF.toInt(), LaunchThemes.background(LaunchThemes.WHITE, dark = true))
        assertEquals(0xFF000000.toInt(), LaunchThemes.background(LaunchThemes.BLACK, dark = false))
        assertEquals(LaunchThemes.PAGE_DARK, LaunchThemes.background(LaunchThemes.BLANK, dark = true))
        assertEquals(LaunchThemes.PAGE_LIGHT, LaunchThemes.background("LaunchTheme.Night", dark = false))
    }

    @Test fun pageColoursMatchColorsXml() {
        fun colour(dir: String) = xml(File(main, "res/$dir/colors.xml")).children("color")
            .single { it.getAttribute("name") == "launch_background_top" }.textContent.trim()
        assertEquals("#%08X".format(LaunchThemes.PAGE_LIGHT), colour("values").uppercase())
        assertEquals("#%08X".format(LaunchThemes.PAGE_DARK), colour("values-night").uppercase())
    }
}
