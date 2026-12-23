package io.github.ccch1mneyyy.dsh_app.pet

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.ByteArrayOutputStream
import java.io.File
import java.util.zip.Inflater
import kotlin.math.abs
import kotlin.math.ceil
import kotlin.math.floor

private class PaletteAlpha(val width: Int, val height: Int, private val alpha: ByteArray) {
    fun alpha(x: Int, y: Int): Int = alpha[y * width + x].toInt() and 0xff

    companion object {
        fun read(file: File): PaletteAlpha {
            val d = file.readBytes()
            fun int(at: Int) = ((d[at].toInt() and 0xff) shl 24) or ((d[at + 1].toInt() and 0xff) shl 16) or
                ((d[at + 2].toInt() and 0xff) shl 8) or (d[at + 3].toInt() and 0xff)
            var w = 0
            var h = 0
            var depth = 0
            var trns = ByteArray(0)
            val idat = ByteArrayOutputStream()
            var i = 8
            while (i < d.size) {
                val n = int(i)
                when (String(d, i + 4, 4, Charsets.US_ASCII)) {
                    "IHDR" -> {
                        w = int(i + 8)
                        h = int(i + 12)
                        depth = d[i + 16].toInt()
                        check(d[i + 17].toInt() == 3 && d[i + 20].toInt() == 0) { "${file.name}: not a plain palette PNG" }
                    }
                    "tRNS" -> trns = d.copyOfRange(i + 8, i + 8 + n)
                    "IDAT" -> idat.write(d, i + 8, n)
                }
                i += 12 + n
            }
            val stride = (w * depth + 7) / 8
            val raw = ByteArray(h * (stride + 1))
            Inflater().run {
                setInput(idat.toByteArray())
                var got = 0
                while (got < raw.size && !finished()) got += inflate(raw, got, raw.size - got)
                end()
            }
            val out = ByteArray(w * h)
            var prev = ByteArray(stride)
            for (y in 0 until h) {
                val row = raw.copyOfRange(y * (stride + 1) + 1, (y + 1) * (stride + 1))
                val filter = raw[y * (stride + 1)].toInt()
                for (x in 0 until stride) {
                    val a = if (x > 0) row[x - 1].toInt() and 0xff else 0
                    val b = prev[x].toInt() and 0xff
                    val c = if (x > 0) prev[x - 1].toInt() and 0xff else 0
                    val add = when (filter) {
                        1 -> a
                        2 -> b
                        3 -> (a + b) / 2
                        4 -> {
                            val p = a + b - c
                            val pa = abs(p - a)
                            val pb = abs(p - b)
                            val pc = abs(p - c)
                            if (pa <= pb && pa <= pc) a else if (pb <= pc) b else c
                        }
                        else -> 0
                    }
                    row[x] = ((row[x].toInt() and 0xff) + add).toByte()
                }
                for (x in 0 until w) {
                    val index = if (depth == 8) {
                        row[x].toInt() and 0xff
                    } else {
                        val perByte = 8 / depth
                        val shift = 8 - depth * (x % perByte + 1)
                        ((row[x / perByte].toInt() and 0xff) shr shift) and ((1 shl depth) - 1)
                    }
                    out[y * w + x] = if (index < trns.size) trns[index] else 0xff.toByte()
                }
                prev = row
            }
            return PaletteAlpha(w, h, out)
        }
    }
}


class PetFramesTest {
    private fun packDir(id: String): File? =
        generateSequence(File("").absoluteFile) { it.parentFile }
            .flatMap { sequenceOf(File(it, "app/assets/pets/$id"), File(it, "assets/pets/$id")) }
            .firstOrNull { File(it, "pack.json").isFile }

    private fun shipped(id: String): PetPack {
        val dir = packDir(id)
        assertNotNull("bundled pack $id", dir)
        return PetPack.parse(File(dir, "pack.json").readText())
    }

    private val packs: List<String> by lazy {
        val root = packDir("deepy-whale")?.parentFile
        assertNotNull("bundled packs", root)
        root!!.listFiles().orEmpty().filter { File(it, "pack.json").isFile }.map { it.name }.sorted().also {
            assertTrue("both bundled pets at least: $it", it.containsAll(listOf("deepy-whale", "whale-girl")))
        }
    }

    private fun frames(p: PetPack, size: String = "medium", density: Float = 2.75f) =
        PetFrames.of(p, p.windowBox(), p.screenScale(PetSize.fromName(size), density))

    private fun shownAnims(p: PetPack) =
        p.usedAnimations(skipStates = setOf("roam")).map { p.animations.getValue(it) }.filter { it.name != p.reaction("drag")?.name }

    private val opaqueCache = HashMap<String, IntArray>()

    private fun opaque(id: String, a: PetAnimation): IntArray = opaqueCache.getOrPut("$id/${a.name}") {
        val sheet = PaletteAlpha.read(File(packDir(id), a.sheet))
        val b = intArrayOf(Int.MAX_VALUE, Int.MAX_VALUE, Int.MIN_VALUE, Int.MIN_VALUE)
        for (cell in a.frames.map { it.cell }.toSet()) {
            val ox = (cell % a.cols) * a.frameW
            val oy = (cell / a.cols) * a.frameH
            assertTrue("$id ${a.name} cell $cell inside ${a.sheet}", ox + a.frameW <= sheet.width && oy + a.frameH <= sheet.height)
            for (y in 0 until a.frameH) for (x in 0 until a.frameW) {
                if (sheet.alpha(ox + x, oy + y) == 0) continue
                b[0] = minOf(b[0], x)
                b[1] = minOf(b[1], y)
                b[2] = maxOf(b[2], x + 1)
                b[3] = maxOf(b[3], y + 1)
            }
        }
        assertTrue("$id ${a.name} draws something", b[2] > b[0])
        b
    }

    private fun drawn(id: String, a: PetAnimation, f: PetFrames): FramePx {
        val dst = f.cell(a)
        val o = opaque(id, a)
        val sx = dst.width.toDouble() / a.frameW
        val sy = dst.height.toDouble() / a.frameH
        fun out(v: Double, up: Boolean) = (if (up) ceil(v - 1e-6) else floor(v + 1e-6)).toInt()
        return FramePx(
            out(dst.left + o[0] * sx, false), out(dst.top + o[1] * sy, false),
            out(dst.left + o[2] * sx, true), out(dst.top + o[3] * sy, true),
        )
    }

    private val portrait = SafeArea(1080, 2400, left = 0, top = 96, right = 0, bottom = 63)

    @Test fun deepyHeldGrowsUpwardsAroundTheLiftedPose() {
        val p = shipped("deepy-whale")
        val drag = p.reaction("drag")!!
        assertEquals("react-drag", drag.name)
        assertEquals(PetBox(8f, 18f, 44f, 32f), p.windowBox())
        val f = frames(p)
        assertEquals(FramePx(0, 0, 176, 128), f.rest)
        assertEquals(FramePx(8, -56, 172, 128), f.cell(drag))
        assertFalse(f.rest.contains(f.cell(drag)))
        assertEquals(FramePx(0, -56, 176, 128), f.held)
        assertTrue(f.held.contains(f.rest))
        assertTrue(f.held.contains(f.cell(drag)))
    }

    @Test fun girlHeldGrowsLeftAndUp() {
        val p = shipped("whale-girl")
        val drag = p.reaction("drag")!!
        assertEquals(PetBox(10f, 12f, 54f, 49f), p.windowBox())
        val f = frames(p)
        assertEquals(FramePx(0, 0, 108, 98), f.rest)
        assertEquals(FramePx(-10, -4, 108, 98), f.cell(drag))
        assertEquals(FramePx(-10, -4, 108, 98), f.held)
    }

    @Test fun thinkingAndJugglingWereCutAtRest() {
        val deepy = shipped("deepy-whale")
        val d = frames(deepy)
        assertEquals(FramePx(0, 0, 176, 128), d.rest)
        assertEquals(FramePx(-31, -45, 155, 128), drawn("deepy-whale", deepy.primary("thinking", 0), d))
        assertEquals(FramePx(-24, -32, 168, 128), drawn("deepy-whale", deepy.primary("juggling", 1), d))
        assertEquals(FramePx(-28, -72, 176, 128), drawn("deepy-whale", deepy.primary("juggling", 2), d))
        val girl = shipped("whale-girl")
        val g = frames(girl)
        assertEquals(FramePx(0, 0, 108, 98), g.rest)
        assertEquals(FramePx(4, -22, 114, 98), drawn("whale-girl", girl.primary("thinking", 0), g))
        assertEquals(FramePx(-20, -22, 116, 98), drawn("whale-girl", girl.primary("juggling", 2), g))
        assertEquals(FramePx(-4, -2, 106, 98), drawn("whale-girl", girl.primary("juggling", 1), g))
        for ((id, p, f) in listOf(Triple("deepy-whale", deepy, d), Triple("whale-girl", girl, g))) {
            for (a in listOf(p.primary("thinking", 0), p.primary("juggling", 1), p.primary("juggling", 2))) {
                val art = drawn(id, a, f)
                assertFalse("$id ${a.name} cut at rest", f.rest.contains(art))
                assertTrue("$id ${a.name} whole", f.frameFor(a, holding = false).contains(art))
            }
        }
    }

    @Test fun deepyGrowsOnlyWhereEachAnimationNeedsIt() {
        val p = shipped("deepy-whale")
        val f = frames(p)
        assertEquals(FramePx(-32, -4, 176, 128), f.grown["typing"])
        assertEquals(FramePx(-32, -52, 176, 128), f.grown["happy"])
        assertEquals(FramePx(0, -56, 176, 128), f.grown["waking"])
        assertEquals(FramePx(-32, -48, 176, 128), f.grown["thinking"])
        assertEquals(FramePx(-24, -32, 176, 128), f.grown["music"])
        assertEquals(FramePx(-28, -72, 176, 128), f.grown["conducting"])
        assertEquals(FramePx(-24, -72, 176, 128), f.grown["building"])
        assertEquals(FramePx(-24, -64, 176, 128), f.grown["sleeping"])
        assertNull(f.grown["carrying"])
        assertNull(f.grown["idle"])
        assertNull(f.grown["react-drag"])
        assertEquals(FramePx(-32, -72, 176, 128), f.reach)
        assertEquals(f.grown["music"], f.frameFor(p.primary("working", 2), holding = false))
    }

    @Test fun girlGrowsOnlyWhereEachAnimationNeedsIt() {
        val p = shipped("whale-girl")
        val f = frames(p)
        assertEquals(FramePx(0, -16, 108, 98), f.grown["typing"])
        assertEquals(FramePx(-10, -12, 108, 98), f.grown["happy"])
        assertEquals(FramePx(-2, -2, 108, 98), f.grown["waking"])
        assertEquals(FramePx(0, -22, 114, 98), f.grown["thinking"])
        assertEquals(FramePx(-20, -22, 116, 98), f.grown["conducting"])
        assertEquals(FramePx(-20, 0, 108, 98), f.grown["carrying"])
        assertEquals(FramePx(-6, -2, 108, 98), f.grown["smile-hearts"])
        assertEquals(FramePx(-20, -22, 116, 98), f.reach)
    }

    @Test fun everyFrameHoldsItsCell() {
        for (id in packs) {
            val p = shipped(id)
            for (size in listOf("small", "medium", "large")) {
                for (density in listOf(1.5f, 2f, 2.625f, 2.75f, 3f, 3.5f)) {
                    val f = frames(p, size, density)
                    val where = "$id $size @$density"
                    assertTrue("$where idle", f.rest.contains(f.cell(p.primary(PetPack.IDLE, 0))))
                    assertTrue("$where drag", f.held.contains(f.cell(p.reaction("drag")!!)))
                    assertTrue("$where rest ⊂ held", f.held.contains(f.rest))
                    for (a in shownAnims(p)) {
                        val g = f.frameFor(a, holding = false)
                        assertEquals("$where ${a.name}", f.rest.union(f.cell(a)), g)
                        assertTrue("$where ${a.name} ⊂ reach", f.reach.contains(g))
                    }
                    assertEquals(where, 0, f.rest.left)
                    assertEquals(where, 0, f.rest.top)
                }
            }
        }
    }

    @Test fun everyDragPixelIsInsideTheHeldFrame() {
        for (id in packs) {
            val p = shipped(id)
            val f = frames(p)
            val d = drawn(id, p.reaction("drag")!!, f)
            assertTrue("$id: $d in ${f.held}", f.held.contains(d))
            assertFalse("$id: $d would be cut at rest ${f.rest}", f.rest.contains(d))
            if (id == "deepy-whale") assertTrue("Deepy's lifted head: $d", d.top <= -50)
        }
    }

    @Test fun everyAnimationIsWholeAndGrowsOnlyWhereNeeded() {
        for (id in packs) {
            val p = shipped(id)
            for (size in listOf("small", "medium", "large")) for (density in listOf(2f, 2.75f, 3.5f)) {
                val f = frames(p, size, density)
                val k = ceil(f.k.toDouble()).toInt()
                for (a in shownAnims(p) + p.reaction("drag")!!) {
                    val held = a.name == p.reaction("drag")?.name
                    val g = f.frameFor(a, holding = false)
                    val d = drawn(id, a, f)
                    val where = "$id $size @$density ${a.name}: drawn $d, frame $g, rest ${f.rest}"
                    assertTrue("$where (cell)", f.cell(a).contains(d))
                    assertTrue("$where (window)", g.contains(d))
                    assertTrue("$where (bubble's picture)", f.art(a).contains(d))
                    if (held) {
                        assertEquals(where, f.held, g)
                        continue
                    }
                    assertTrue("$where (reach)", f.reach.contains(g))
                    assertEquals("$where (grown iff cut)", !f.rest.contains(d), a.name in f.grown)
                    if (g.left < 0) assertTrue("$where left", d.left < 0 && d.left - g.left <= k) else assertEquals(where, 0, g.left)
                    if (g.top < 0) assertTrue("$where top", d.top < 0 && d.top - g.top <= k) else assertEquals(where, 0, g.top)
                    if (g.right > f.rest.right) assertTrue("$where right", d.right > f.rest.right && g.right - d.right <= k) else assertEquals(where, f.rest.right, g.right)
                    if (g.bottom > f.rest.bottom) assertTrue("$where bottom", d.bottom > f.rest.bottom && g.bottom - d.bottom <= k) else assertEquals(where, f.rest.bottom, g.bottom)
                }
            }
        }
    }

    @Test fun touchesCountOnTheBodyOnly() {
        for (id in packs) {
            val p = shipped(id)
            for (size in listOf("small", "medium", "large")) {
                val f = frames(p, size)
                for (a in shownAnims(p) + p.reaction("drag")!!) {
                    val hit = f.hit(a)
                    val where = "$id $size ${a.name}: hit $hit"
                    assertTrue("$where ⊇ rest", hit.contains(f.rest))
                    assertTrue("$where ⊂ window", f.frameFor(a, holding = false).contains(hit))
                    assertEquals(where, f.rest.union(f.place(p.hitBoxFor(a))), hit)
                }
                assertEquals(f.rest, f.hit(null))
            }
        }
        val p = shipped("deepy-whale")
        val f = frames(p)
        val thinking = p.primary("thinking", 0)
        assertEquals(f.rest, f.hit(thinking))
        val cloud = drawn("deepy-whale", thinking, f)
        assertTrue(f.frameFor(thinking, holding = false).contains(cloud.left + 1f, cloud.top + 1f))
        assertFalse(f.hit(thinking).contains(cloud.left + 1f, cloud.top + 1f))
        assertEquals(f.rest, f.hit(p.primary("attention", 0)))
        val typing = p.primary("working", 1)
        assertEquals(FramePx(-32, 0, 176, 128), f.hit(typing))
        assertTrue(f.hit(typing).contains(-16f, 60f))
        assertEquals(FramePx(0, -48, 176, 128), f.hit(p.reaction("drag")))
    }

    @Test fun tappingTheSleepingFishKeepsItsOutgoingPixelsUntilTheBlendEnds() {
        val p = shipped("pink-fish")
        val f = frames(p, density = 3f)
        val sleep = p.primary("sleeping", 0)
        val poke = p.reaction("tapLeft")!!
        val player = PetPlayer()
        player.setState(sleep, listOf(PetIdleItem(sleep, sleep.totalMs, 1)), null, 0L)
        val outgoing = player.frame(0L)!!.anim
        player.react(poke, loop = false, now = 1L)
        val shown = player.frame(1L)!!.anim
        assertEquals(sleep, outgoing)
        assertEquals(poke, shown)
        assertFalse(p.pixelArt)

        val asleep = drawn("pink-fish", outgoing, f)
        assertFalse(f.frameFor(shown, holding = false).contains(asleep))
        val during = f.frameFor(shown, holding = false, fadingFrom = outgoing)
        assertTrue(during.contains(asleep))
        assertTrue(during.contains(f.cell(shown)))
        assertEquals(f.rest, f.frameFor(shown, holding = false, fadingFrom = null))
    }

    @Test fun eachFrameLastsWhileItsPictureIsUp() {
        val p = shipped("deepy-whale")
        val f = frames(p)
        val idle = p.primary(PetPack.IDLE, 0)
        val drag = p.reaction("drag")!!
        val typing = p.animations.getValue("typing")
        assertEquals(f.held, f.frameFor(idle, holding = true))
        assertEquals(f.held, f.frameFor(typing, holding = true))
        assertEquals(f.held, f.frameFor(null, holding = true))
        assertEquals(f.held, f.frameFor(drag, holding = false))
        assertEquals(f.grown["typing"], f.frameFor(typing, holding = false))
        assertEquals(f.grown["happy"], f.frameFor(p.primary("attention", 0), holding = false))
        assertEquals(f.rest, f.frameFor(idle, holding = false))
        assertEquals(f.rest, f.frameFor(null, holding = false))
        assertEquals(f.grown.getValue("react-left"), f.frameFor(p.reaction("tapLeft"), holding = false))
        assertEquals(f.grown.getValue("thinking"), f.frameFor(p.primary("thinking", 0), holding = false))
        assertEquals(f.grown.getValue("idle-look"), f.frameFor(p.animations.getValue("idle-look"), holding = false))
    }

    @Test fun aPackWithoutADragReactionOrGrownStatesNeverGrows() {
        val p = shipped("deepy-whale")
        val f = PetFrames(p.windowBox(), 3.75f, heldAnim = null)
        assertEquals(f.rest, f.held)
        assertEquals(f.rest, f.reach)
        assertEquals(f.rest, f.frameFor(p.reaction("drag"), holding = true))
        assertEquals(f.rest, f.frameFor(p.animations.getValue("typing"), holding = false))
    }

    @Test fun theAnchorStaysPutAcrossFrames() {
        val p = shipped("deepy-whale")
        val f = frames(p)
        val rest = WindowPos(907, 1405)
        val all = listOf(f.rest, f.held) + f.grown.values
        for (anim in listOf(p.primary(PetPack.IDLE, 0), p.reaction("drag")!!) + shownAnims(p)) {
            val cell = f.cell(anim)
            val screens = all.map { frame ->
                val window = PetFrames.windowAt(rest, frame)
                WindowPos(window.x + cell.left - frame.left, window.y + cell.top - frame.top)
            }.toSet()
            assertEquals(anim.name, setOf(WindowPos(rest.x + cell.left, rest.y + cell.top)), screens)
        }
        for (frame in all) assertEquals(rest, PetFrames.restOf(PetFrames.windowAt(rest, frame), frame))
        assertEquals(WindowPos(907, 1405 - 56), PetFrames.windowAt(rest, f.held))
        assertEquals(WindowPos(907 - 32, 1405 - 4), PetFrames.windowAt(rest, f.grown.getValue("typing")))
    }

    @Test fun theDockLeavesRoomForEveryGrownFrame() {
        val landscape = SafeArea(2400, 1080, left = 96, top = 0, right = 0, bottom = 63)
        for (id in packs) {
            val p = shipped(id)
            for (size in listOf("small", "medium", "large")) {
                val f = frames(p, size, 2.75f)
                for (area in listOf(portrait, landscape)) {
                    val m = 22
                    for (side in Side.values()) for (y in listOf(0f, 0.37f, 1f)) {
                        val dock = Dock(side, y)
                        val rest = EdgeSnap.position(dock, f.reach, area, m)
                        for (frame in listOf(f.rest) + f.grown.values) {
                            val w = PetFrames.windowAt(rest, frame)
                            val where = "$id $size $dock $area: $frame at $w"
                            assertTrue(where, w.x >= area.left + m && w.x + frame.width <= area.screenW - area.right - m)
                            assertTrue(where, w.y >= area.top + m && w.y + frame.height <= area.screenH - area.bottom - m)
                        }
                        val again = EdgeSnap.dockFor(rest, f.rest.width, f.reach, area, m)
                        assertEquals(dock.side, again.side)
                        assertEquals(y, again.yFraction, 0.01f)
                    }
                }
            }
        }
    }

    @Test fun aRestOnlyReachDocksAsBefore() {
        val w = 165
        val h = 120
        val reach = FramePx(0, 0, w, h)
        for (side in Side.values()) for (y in listOf(0f, 0.5f, 1f)) {
            val dock = Dock(side, y)
            assertEquals(EdgeSnap.position(dock, w, h, portrait, 22), EdgeSnap.position(dock, reach, portrait, 22))
        }
        for ((x, y) in listOf(10 to 300, 900 to 1200, 500 to 5000)) {
            assertEquals(EdgeSnap.dockFor(x, y, w, h, portrait, 22, 300f), EdgeSnap.dockFor(WindowPos(x, y), w, reach, portrait, 22, 300f))
        }
    }

    @Test fun heldFollowsTheFingerAndReleasesWhereTheRestFrameIs() {
        val f = frames(shipped("deepy-whale"))
        val start = WindowPos(400, 1200)
        val window = EdgeSnap.carry(start, -120, 300, f.held, portrait)
        assertEquals(WindowPos(400 - 120, 1200 + 300 - 56), window)
        val rest = PetFrames.restOf(window, f.held)
        assertEquals(WindowPos(280, 1500), rest)
        val old = EdgeSnap.clampDrag(start.x - 120, start.y + 300, f.rest.width, f.rest.height, portrait)
        assertEquals(old, rest)
    }

    @Test fun heldStaysWholeOnScreenAtTheEdges() {
        val f = frames(shipped("deepy-whale"))
        val m = 22
        val top = EdgeSnap.position(Dock(Side.RIGHT, 0f), f.reach, portrait, m)
        for ((dx, dy) in listOf(0 to 0, 0 to -3000, 3000 to 0, -3000 to 0, 0 to 3000, -3000 to -3000, 3000 to 3000)) {
            val w = EdgeSnap.carry(top, dx, dy, f.held, portrait)
            val where = "($dx, $dy) → $w"
            assertTrue(where, w.x >= 0 && w.x + f.held.width <= portrait.screenW)
            assertTrue(where, w.y >= portrait.top && w.y + f.held.height <= portrait.screenH - portrait.bottom)
        }
        val pinned = EdgeSnap.carry(top, 0, -3000, f.held, portrait)
        assertEquals(portrait.top, pinned.y)
        assertEquals(portrait.top + 56, PetFrames.restOf(pinned, f.held).y)
        val drop = EdgeSnap.clampDrag(top.x, top.y - 3000, f.rest.width, f.rest.height, portrait)
        val dock = EdgeSnap.dockFor(drop, f.rest.width, f.reach, portrait, m)
        assertEquals(Side.RIGHT, dock.side)
        assertEquals(0f, dock.yFraction)
    }

    @Test fun girlHeldAtTheLeftEdgeKeepsItsSwingingSide() {
        val f = frames(shipped("whale-girl"))
        val w = EdgeSnap.carry(WindowPos(300, 1000), -3000, 0, f.held, portrait)
        assertEquals(0, w.x)
        assertEquals(10, PetFrames.restOf(w, f.held).x)
    }
}
