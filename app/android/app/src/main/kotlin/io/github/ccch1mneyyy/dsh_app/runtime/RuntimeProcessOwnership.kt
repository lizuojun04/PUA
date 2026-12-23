package io.github.ccch1mneyyy.dsh_app.runtime

data class RuntimeProcessRecord(
    val pid: Int,
    val parent: Int,
    val started: String,
    val argv: List<String>,
    val marker: String?,
    val cwd: String?,
) {
    val proot: Boolean get() = argv.firstOrNull()?.substringAfterLast('/') in setOf("libproot.so", "proot")
}

interface RuntimeProcessReader {
    fun pids(): List<Int>
    fun uid(pid: Int): Int?
    fun stat(pid: Int): String
    fun command(pid: Int): String
    fun environment(pid: Int): String
    fun cwd(pid: Int): String
}

data class RuntimeProcessSnapshot(
    val records: List<RuntimeProcessRecord>,
    val uncertain: Set<Int>,
    val retired: Set<Int>,
    val enumerationFailed: Boolean,
) {
    val observed: Boolean get() = !enumerationFailed && uncertain.isEmpty()
}

internal class RuntimeCleanupState {
    val known = mutableMapOf<Int, String>()
}

object RuntimeProcessOwnership {
    private data class CleanupScope(val root: String, val uid: Int)
    private val cleanupStates = mutableMapOf<CleanupScope, RuntimeCleanupState>()

    @Synchronized internal fun cleanupState(canonicalRoot: String, uid: Int): RuntimeCleanupState =
        cleanupStates.getOrPut(CleanupScope(canonicalRoot, uid)) { RuntimeCleanupState() }

    fun within(path: String?, root: String): Boolean = path == root || path?.startsWith("$root/") == true

    fun scan(reader: RuntimeProcessReader, uid: Int, appPid: Int, known: Set<Int> = emptySet()): RuntimeProcessSnapshot {
        val enumeration = runCatching { reader.pids() }
        val records = mutableListOf<RuntimeProcessRecord>()
        val uncertain = mutableSetOf<Int>()
        val retired = mutableSetOf<Int>()
        for (pid in (enumeration.getOrDefault(emptyList()) + known).toSet()) {
            if (pid == appPid) continue
            val owner = runCatching { reader.uid(pid) }
            if (owner.isFailure) { uncertain += pid; continue }
            if (owner.getOrNull() != uid) { retired += pid; continue }
            val text = runCatching { reader.stat(pid) }
            if (text.isFailure) {
                val after = runCatching { reader.uid(pid) }
                if (after.isSuccess && after.getOrNull() != uid) retired += pid else uncertain += pid
                continue
            }
            val value = text.getOrThrow()
            if (value.substringAfterLast(") ", "").firstOrNull() in setOf('Z', 'X')) { retired += pid; continue }
            val identity = stat(value)
            if (identity == null) { uncertain += pid; continue }
            fun field(read: () -> String): String? = try { read() } catch (_: Exception) { uncertain += pid; null }
            val command = field { reader.command(pid) }?.split('\u0000')?.filter { it.isNotEmpty() }.orEmpty()
            val marker = field { reader.environment(pid) }?.split('\u0000')
                ?.firstOrNull { it.startsWith("DSH_GO_RUNTIME_ROOT=") }?.substringAfter('=')
            val cwd = field { reader.cwd(pid) }
            records += RuntimeProcessRecord(pid, identity.first, identity.second, command, marker, cwd)
        }
        return RuntimeProcessSnapshot(records, uncertain, retired, enumeration.isFailure)
    }

    fun owned(records: List<RuntimeProcessRecord>, roots: Set<String>, appPid: Int, known: Map<Int, String> = emptyMap()): List<RuntimeProcessRecord> {
        val owned = records.filter { record ->
            record.pid != appPid && (known[record.pid] == record.started || roots.any { root ->
                record.marker == root || within(record.cwd, root) || record.argv.any { arg ->
                    within(arg, root) || arg == "--rootfs=$root" || arg.startsWith("$root:") ||
                        arg.split(':').any { within(it, root) }
                }
            })
        }.mapTo(mutableSetOf()) { it.pid }
        var changed: Boolean
        do {
            changed = false
            for (record in records) if (record.pid != appPid && record.parent in owned && owned.add(record.pid)) changed = true
        } while (changed)
        return records.filter { it.pid in owned }
    }

    fun stat(text: String): Pair<Int, String>? {
        val tail = text.substringAfterLast(") ", "").trim().split(Regex(" +"))
        if (tail.size < 20) return null
        val parent = tail[1].toIntOrNull() ?: return null
        return parent to tail[19]
    }
}
