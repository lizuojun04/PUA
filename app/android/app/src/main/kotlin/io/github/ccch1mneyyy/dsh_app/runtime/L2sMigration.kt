package io.github.ccch1mneyyy.dsh_app.runtime

import java.io.File
import java.io.IOException
import java.nio.file.FileVisitResult
import java.nio.file.Files
import java.nio.file.LinkOption
import java.nio.file.NoSuchFileException
import java.nio.file.Path
import java.nio.file.Paths
import java.nio.file.SimpleFileVisitor
import java.nio.file.StandardCopyOption
import java.nio.file.attribute.BasicFileAttributes
import java.security.SecureRandom

class L2sMigration(
    rootfs: File,
    private val flush: () -> Unit,
    private val freeBytes: () -> Long = { rootfs.usableSpace },
    guestBinds: Collection<String> = emptyList(),
    private val within: File? = null,
    relocatedStore: File? = null,
) {
    sealed class Result {
        data class Done(val links: Int, val removed: Int) : Result()
        data class NotEnoughSpace(val need: Long, val free: Long) : Result()
    }

    private class Group(val stored: Path, val names: MutableList<Path> = ArrayList(), val chain: MutableSet<Path> = HashSet())

    private val root = rootfs.canonicalFile.toPath()
    private val rootPath = root.toString()
    private val originalStore = root.resolve("root/.l2s")
    private val store = relocatedStore?.toPath()?.toAbsolutePath()?.normalize() ?: originalStore
    private val random = SecureRandom()
    private val binds: Set<Path> = guestBinds.filter { it.startsWith("/") }
        .map { root.resolve(it.trimStart('/')).normalize() }
        .filter { it.startsWith(root) && it != root }
        .toSet()

    fun run(onSlow: () -> Unit = {}, beforeRename: () -> Unit = {}): Result {
        val hasStore = Files.isDirectory(store, LinkOption.NOFOLLOW_LINKS)
        if (!hasStore && within == null) return Result.Done(0, 0)
        val started = System.nanoTime()
        var slow = false
        fun tick() {
            if (!slow && System.nanoTime() - started > SLOW_NANOS) { slow = true; onSlow() }
        }

        val groups = LinkedHashMap<Path, Group>()
        var keepOrphans = false
        val danglingNames = HashMap<String, MutableList<Path>>()
        var incompleteScan = false
        val start = within?.toPath()?.toAbsolutePath()?.normalize() ?: root
        Files.walkFileTree(start, object : SimpleFileVisitor<Path>() {
            override fun preVisitDirectory(dir: Path, attrs: BasicFileAttributes) =
                if (dir == store || dir in binds) FileVisitResult.SKIP_SUBTREE else FileVisitResult.CONTINUE

            override fun visitFileFailed(file: Path, exc: IOException): FileVisitResult {
                if (file in binds) return FileVisitResult.CONTINUE
                if (binds.any { it.startsWith(file) }) {
                    if (within != null) return FileVisitResult.CONTINUE
                    incompleteScan = true
                    return FileVisitResult.TERMINATE
                }
                throw exc
            }

            override fun visitFile(file: Path, attrs: BasicFileAttributes): FileVisitResult {
                tick()
                if (attrs.isSymbolicLink) {
                    val destination = target(file)
                    val through = if (hasStore) chain(destination) else null
                    if (through != null) groups.getOrPut(through.last()) { Group(through.last()) }.apply {
                        names.add(file)
                        chain += through.dropLast(1)
                    } else if (destination.parent == store) {
                        if (within != null && !Files.notExists(destination, LinkOption.NOFOLLOW_LINKS)) {
                            throw IOException("could not resolve PRoot link: $file")
                        }
                        val backing = plainBacking(destination)
                        if (backing != null && Files.notExists(backing, LinkOption.NOFOLLOW_LINKS)) {
                            danglingNames.getOrPut(destination.fileName.toString()) { ArrayList() }.add(file)
                        } else {
                            keepOrphans = true
                        }
                    }
                } else if (attrs.isRegularFile && TEMP.matches(file.fileName.toString())) {
                    Files.delete(file)
                }
                return FileVisitResult.CONTINUE
            }
        })

        if (within == null && danglingNames.isNotEmpty()) {
            Files.newDirectoryStream(store).use { entries ->
                for (entry in entries) {
                    val stem = backingStem(entry)
                    val symlink = Files.isSymbolicLink(entry)
                    val mayRecover = when {
                        stem != null && stem in danglingNames -> true
                        symlink -> plainBacking(entry) == null
                        else -> stem == null || !Files.isRegularFile(entry, LinkOption.NOFOLLOW_LINKS)
                    }
                    if (!mayRecover) continue
                    keepOrphans = true
                    val stored = if (symlink) chain(entry)?.last() ?: return Result.Done(0, 0) else entry
                    groups.remove(stored)
                }
            }
        }

        if (within == null) {
            if (incompleteScan) return Result.Done(0, 0)
            val need = groups.values.sumOf { blocks(Files.size(it.stored)) * (it.names.size - 1) }
            if (need > 0) {
                val free = freeBytes()
                if (free < need + MARGIN) return Result.NotEnoughSpace(need, free)
            }
        }

        var links = 0
        val batch = ArrayList<Group>()
        var files = 0
        var bytes = 0L
        fun copyNames(group: Group) = if (within == null) group.names.dropLast(1) else group.names
        fun commit() {
            val copies = ArrayList<Pair<Path, Path>>()
            var renamed = 0
            try {
                for (group in batch) for (name in copyNames(group)) {
                    tick()
                    val temp = name.resolveSibling(TEMP_PREFIX + "%016x".format(random.nextLong()) + ".tmp")
                    Files.copy(group.stored, temp, StandardCopyOption.COPY_ATTRIBUTES)
                    copies += temp to name
                }
                if (copies.isNotEmpty()) flush()
                for (group in batch) {
                    repeat(copyNames(group).size) {
                        val (temp, name) = copies[renamed]
                        beforeRename()
                        Files.move(temp, name, StandardCopyOption.ATOMIC_MOVE)
                        renamed++
                        links++
                    }
                    if (within == null) {
                        beforeRename()
                        Files.move(group.stored, group.names.last(), StandardCopyOption.ATOMIC_MOVE)
                        links++
                        for (entry in group.chain) Files.deleteIfExists(entry)
                    }
                }
            } finally {
                for (at in renamed until copies.size) runCatching { Files.deleteIfExists(copies[at].first) }
            }
            batch.clear()
            files = 0
            bytes = 0L
        }
        for (group in groups.values.sortedBy { it.stored }) {
            group.names.sort()
            batch += group
            files += copyNames(group).size
            bytes += blocks(Files.size(group.stored)) * copyNames(group).size
            if (files >= BATCH_FILES || bytes >= BATCH_BYTES) commit()
        }
        commit()
        if (within != null) return Result.Done(links, 0)

        if (keepOrphans) return Result.Done(links, 0)
        val entries = Files.newDirectoryStream(store).use { it.toList() }
        val left = entries.filterNot { Files.isDirectory(it, LinkOption.NOFOLLOW_LINKS) }
            .sortedByDescending { Files.isSymbolicLink(it) }
        for (names in danglingNames.values) for (name in names) Files.delete(name)
        if (left.any { Files.isSymbolicLink(it) }) flush()
        for (entry in left) Files.deleteIfExists(entry)
        return Result.Done(links, left.size)
    }

    private fun plainBacking(intermediate: Path): Path? {
        if (!Files.isSymbolicLink(intermediate)) return null
        val backing = target(intermediate)
        return backing.takeIf { it.parent == store && backingStem(it) == intermediate.fileName.toString() }
    }

    private fun backingStem(entry: Path): String? =
        PLAIN_BACKING.matchEntire(entry.fileName.toString())?.groupValues?.get(1)

    private fun chain(first: Path): List<Path>? {
        val chain = ArrayList<Path>()
        var entry = first
        while (entry.parent == store && chain.size < MAX_HOPS) {
            chain.add(entry)
            val attrs = try {
                Files.readAttributes(entry, BasicFileAttributes::class.java, LinkOption.NOFOLLOW_LINKS)
            } catch (_: NoSuchFileException) { return null }
            if (attrs.isRegularFile) return chain
            if (!attrs.isSymbolicLink) return null
            entry = target(entry)
        }
        return null
    }

    private fun target(link: Path): Path {
        val value = Files.readSymbolicLink(link).toString()
        val destination = when {
            !value.startsWith("/") -> link.resolveSibling(value)
            value == rootPath || value.startsWith("$rootPath/") -> Paths.get(value)
            else -> Paths.get(rootPath + value)
        }.normalize()
        return if (destination.parent == originalStore) store.resolve(destination.fileName) else destination
    }

    companion object {
        const val TEMP_PREFIX = ".pua-l2s-"
        val TEMP = Regex("""\.pua-l2s-[0-9a-f]{16}\.tmp""")
        private val PLAIN_BACKING = Regex("""(\.l2s\.(?!\.l2s\.).+[0-9]{4})\.[0-9]{4}""")
        const val MARGIN = 128L shl 20
        private const val SLOW_NANOS = 500_000_000L
        private const val MAX_HOPS = 40
        private const val BATCH_FILES = 2000
        private const val BATCH_BYTES = 256L shl 20

        private fun blocks(size: Long) = 4096 + (size + 4095) / 4096 * 4096

        fun bindTargets(prootArgv: List<String>, extra: List<String>): List<String> {
            val end = prootArgv.indexOf("/usr/bin/env").let { if (it < 0) prootArgv.size else it }
            val specs = (1 until end).filter { prootArgv[it - 1] == "-b" || prootArgv[it - 1] == "--bind" }.map { prootArgv[it] }
            return (specs + extra).map { it.substringAfter(':') }
        }
    }
}
