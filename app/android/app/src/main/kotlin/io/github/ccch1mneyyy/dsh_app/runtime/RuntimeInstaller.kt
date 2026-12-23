package io.github.ccch1mneyyy.dsh_app.runtime

import io.github.ccch1mneyyy.dsh_app.i18n.AppStrings
import io.github.ccch1mneyyy.dsh_app.R
import android.content.Context
import android.content.res.AssetManager
import java.io.File
import java.nio.channels.FileChannel
import java.nio.file.Files
import java.nio.file.StandardOpenOption
import java.security.DigestInputStream
import java.security.MessageDigest
import org.json.JSONObject

class RuntimeInstaller(
    private val context: Context,
    private val manifest: RuntimeManifest,
    private val onLog: (String) -> Unit,
    private val sync: () -> Unit = ::syncFilesystems,
) {
    val baseDir = File(context.filesDir, "runtime")
    val rootfs = File(baseDir, "rootfs")
    private val versionFile = File(baseDir, "rootfs.version")
    private val staging = File(baseDir, "staging")
    private val retiredDir = File(context.filesDir, "runtime.reset")
    private val keepDir = File(context.filesDir, "runtime-keep")

    private val engineUpgrade = EngineUpgrade(baseDir, sync)

    fun installedVersion(): String? =
        if (!engineUpgrade.isPending() && rootfs.isDirectory && versionFile.isFile) versionFile.readText().trim().ifEmpty { null } else null

    fun isCurrent(): Boolean = installedVersion() == manifest.runtimeVersion

    fun cleanupCommittedUpgrade() = engineUpgrade.cleanupCommitted()

    fun install(dropKept: Boolean = false, onProgress: (Long, Long) -> Unit) {
        settleReset(baseDir, retiredDir, keepDir, dropKept, sync)
        baseDir.mkdirs()
        val recoveredVersion = engineUpgrade.recover()
        staging.deleteRecursivelySafely()
        if (recoveredVersion == manifest.runtimeVersion) return
        if (resumeRootfsInstall(baseDir, manifest.runtimeVersion, manifest.abi, manifest.raw,
                keepDir, dropKept, sync)) return
        val archives = manifest.archivesForInstall(Files.exists(rootfs.toPath(), java.nio.file.LinkOption.NOFOLLOW_LINKS))
        checkFreeSpace(archives)
        staging.mkdirs()

        val assetLengths = archives.map { assetLength("${RuntimeManifest.ASSET_DIR}/${it.asset}") }
        val totals = archives.mapIndexed { i, archive -> assetLengths[i].takeIf { it > 0 } ?: archive.bytes }
        val total = totals.sum()
        onLog("[dsh-app] install assets: ${archives.joinToString { it.asset }} ($total compressed bytes)")
        var completed = 0L
        var lastReported = 0L
        for ((index, archive) in archives.withIndex()) {
            val assetPath = "${RuntimeManifest.ASSET_DIR}/${archive.asset}"
            val progress: (Long) -> Unit = { read ->
                val aggregate = completed + read
                if (aggregate - lastReported >= 512 * 1024 || aggregate == total) {
                    lastReported = aggregate
                    onProgress(aggregate, total)
                }
            }
            val expected = archive.sha256
            if (expected != null) {
                timed("verify") {
                    val digest = MessageDigest.getInstance("SHA-256")
                    DigestInputStream(context.assets.open(assetPath, AssetManager.ACCESS_STREAMING), digest).use { input ->
                        val buffer = ByteArray(1 shl 16)
                        while (input.read(buffer) >= 0) {}
                    }
                    val actual = digest.digest().joinToString("") { "%02x".format(it) }
                    if (!expected.equals(actual, ignoreCase = true)) {
                        staging.deleteRecursivelySafely()
                        throw IllegalStateException(AppStrings.get(context, R.string.service_package_checksum_failed))
                    }
                }
            }
            timed("extract") {
                val extractor = TarExtractor(staging, cleanTarget = index == 0, onProgress = progress)
                if (archive.asset.endsWith(".xz") && assetLengths[index] > 0) {
                    val decoded = ParallelXZInputStream.open(
                        { AssetSeekableInputStream(context.assets.openFd(assetPath)) }, progress,
                    )
                    extractor.extractDecoded(decoded)
                } else {
                    context.assets.open(assetPath, AssetManager.ACCESS_STREAMING).use { raw ->
                        extractor.extract(raw, archive.asset)
                    }
                }
            }
            completed += totals[index]
        }
        onProgress(total, total)

        val groupNames = appendAndroidGroupNames(staging,
            runCatching { File("/proc/self/task/${android.os.Process.myTid()}/status").readText() }.getOrNull())
        onLog("[dsh-app] install group names: " +
            (groupNames.skipped?.let { "skipped ($it)" } ?: "added ${groupNames.added}"))

        timed("activate") {
            activateRuntimeUpdate(baseDir, manifest.runtimeVersion, manifest.abi, manifest.raw,
                keepDir, dropKept, sync = { timed("sync") { sync() } }, onLog = onLog)
        }
    }

    private inline fun <T> timed(phase: String, block: () -> T): T {
        val started = System.nanoTime()
        try {
            return block()
        } finally {
            onLog("[dsh-app] install $phase: ${(System.nanoTime() - started) / 1_000_000} ms")
        }
    }

    private fun checkFreeSpace(archives: List<RuntimeArchive>) {
        val need = requiredRuntimeInstallSpace(archives)
        val free = context.filesDir.usableSpace
        if (free < need) {
            val mb = { b: Long -> b / (1024 * 1024) }
            throw IllegalStateException(AppStrings.get(context, R.string.service_storage_insufficient, mb(need), mb(free)))
        }
    }

    fun reset(keep: List<String>) {
        if (keep.isNotEmpty() && TawcrootLinks.pending(rootfs)) {
            val result = TawcrootLinks(rootfs, ::syncFilesystems, within = keep).run()
            if (result is TawcrootLinks.Result.NotEnoughSpace) {
                throw IllegalStateException("keep: needs ${result.need shr 20} MB free to keep files from the tawcroot launch, ${result.free shr 20} MB free")
            }
            val done = result as TawcrootLinks.Result.Done
            check(!done.unseen) {
                "keep: some files from the tawcroot launch could not be read (${done.unreadableDirs} unreadable, ${done.missingObjects} missing object(s)); nothing was reset"
            }
        }
        retireRuntime(baseDir, retiredDir, keepDir, keep, sync)
    }

    private fun assetLength(path: String): Long = try {
        context.assets.openFd(path).use { it.length }
    } catch (_: Exception) {
        -1L
    }
}

internal fun requiredRuntimeInstallSpace(archives: List<RuntimeArchive>): Long {
    val bytes = archives.sumOf { it.uncompressedBytes }
    return (bytes.takeIf { it > 0 } ?: 600L * 1024 * 1024) * 115 / 100
}

internal fun resumeRootfsInstall(
    base: File, version: String, abi: String, raw: JSONObject,
    keep: File? = null, dropKept: Boolean = false, sync: () -> Unit,
): Boolean {
    val rootfs = File(base, "rootfs")
    if (File(base, "rootfs.version").present() || !rootfs.isDirectory) return false
    try {
        checkEngineCompatibility(base, raw, version, abi, payloadTree = rootfs)
    } catch (_: RuntimeUpgradeBlocked) {
        return false
    }
    finishRootfsInstall(base, version, keep, dropKept, sync)
    return true
}

internal fun activateRuntimeUpdate(
    base: File,
    version: String,
    abi: String,
    raw: JSONObject,
    keep: File? = null,
    dropKept: Boolean = false,
    sync: () -> Unit,
    onLog: (String) -> Unit = {},
) {
    val rootfs = File(base, "rootfs")
    if (Files.exists(rootfs.toPath(), java.nio.file.LinkOption.NOFOLLOW_LINKS)) {
        val spec = checkEngineCompatibility(base, raw, version, abi)
        if (keep != null && !File(base, "rootfs.version").present()) restoreKept(keep, rootfs, dropKept)
        onLog("[dsh-app] upgrading engine; preserving installed Linux system and user tools")
        EngineUpgrade(base, sync).activate(version, spec)
        File(base, "staging").deleteRecursivelySafely()
    } else {
        if (File(base, "home.carry").exists() || File(base, "rootfs.old").exists()) {
            throw RuntimeUpgradeBlocked("legacy_interrupted")
        }
        if (raw.optInt("schema", 1) == 2) {
            checkLayeredFirstInstall(File(base, "staging"), raw, version, abi)
        }
        activateRootfs(base, version, keep, dropKept, sync = sync)
    }
}

internal fun File.deleteRecursivelySafely() {
    if (isSymlink()) {
        delete()
        return
    }
    if (isDirectory) {
        if (!canWrite()) runCatching { android.system.Os.chmod(path, 0x1C0) }
        if (!canWrite()) setWritable(true)
        listFiles()?.forEach { it.deleteRecursivelySafely() }
    }
    delete()
}

private fun File.isSymlink(): Boolean = try {
    android.system.OsConstants.S_ISLNK(android.system.Os.lstat(path).st_mode)
} catch (_: Exception) {
    runCatching { Files.isSymbolicLink(toPath()) }.getOrDefault(false)
}

private fun File.present(): Boolean = exists() || isSymlink()

internal fun activateRootfs(
    base: File,
    version: String,
    keep: File? = null,
    dropKept: Boolean = false,
    sync: () -> Unit,
    syncDirectory: (File) -> Unit = ::syncDirectory,
) {
    val rootfs = File(base, "rootfs")
    val staging = File(base, "staging")
    val retired = File(base, "rootfs.old")
    val carry = File(base, "home.carry")
    val home = File(rootfs, "root")
    val versionFile = File(base, "rootfs.version")
    if (Files.deleteIfExists(versionFile.toPath())) syncDirectory(base)
    DirectLaunch.preservePhysicalAlias(rootfs, if (carry.exists()) carry else home, retired)
    if (!carry.exists() && home.isDirectory && !home.renameTo(carry)) {
        throw IllegalStateException("could not keep the user's home")
    }
    retired.deleteRecursivelySafely()
    if (rootfs.exists() && !rootfs.renameTo(retired)) rootfs.deleteRecursivelySafely()
    if (!staging.renameTo(rootfs)) throw IllegalStateException("could not activate rootfs")
    if (carry.exists()) {
        home.deleteRecursivelySafely()
        if (!carry.renameTo(home)) throw IllegalStateException("could not restore the user's home")
    }
    finishRootfsInstall(base, version, keep, dropKept, sync, syncDirectory)
    retired.deleteRecursivelySafely()
}

private fun finishRootfsInstall(
    base: File, version: String, keep: File?, dropKept: Boolean, sync: () -> Unit,
    syncDirectory: (File) -> Unit = ::syncDirectory,
) {
    val rootfs = File(base, "rootfs")
    listOf("root", "root/workspace", "tmp", "dev", "proc", "sys").forEach { File(rootfs, it).mkdirs() }
    File(rootfs, "tmp").setWritable(true, false)
    if (keep != null) restoreKept(keep, rootfs, dropKept)
    sync()
    publishRuntimeVersion(base, version, syncDirectory)
}

internal fun syncDirectory(directory: File) {
    FileChannel.open(directory.toPath(), StandardOpenOption.READ).use { it.force(true) }
}

enum class ResetKeep(val wire: String, val paths: List<String>) {
    UI_AND_SKILLS("uiAndSkills", listOf("root/.dsh/pua", "root/.dsh/skills", "root/.agents/skills")),

    PLUGINS_AND_SETTINGS("pluginsAndSettings", listOf("root/.dsh/profiles", "root/.dsh/cordis.patch.yml", "root/.dsh/.env"));

    companion object {
        val ALL: List<String> = entries.flatMap { it.paths }

        fun fromWire(names: Collection<String>): Set<ResetKeep> = entries.filterTo(LinkedHashSet()) { it.wire in names }
    }
}

internal fun phoneSkillRoot(base: File, sync: () -> Unit = ::syncFilesystems): File {
    val keep = File(base.parentFile, "runtime-keep")
    settleReset(base, File(base.parentFile, "runtime.reset"), keep, sync = sync)
    val rootfs = File(base, "rootfs")
    if (File(base, "rootfs.version").present() || File(base, "engine.upgrade").present() ||
        File(base, "home.carry").present() || File(base, "rootfs.old").present() || rootfs.isSymlink()) return rootfs
    return if (File(keep, "root/.dsh/skills").present()) keep else rootfs
}

private const val KEEP_LIST = "reset.keep"

class KeepFailed(rel: String) : IllegalStateException("keep: could not move $rel")

internal fun retireRuntime(base: File, retired: File, keep: File, paths: List<String>, sync: () -> Unit = ::syncFilesystems) {
    settleReset(base, retired, keep, sync = sync)
    if (!base.exists()) check(base.mkdirs()) { "could not prepare the runtime reset" }
    val list = File(base, KEEP_LIST)
    list.writeText(paths.joinToString("\n"))
    if (!base.renameTo(retired)) {
        list.delete()
        throw IllegalStateException("could not retire the runtime")
    }
    settleReset(base, retired, keep, sync = sync)
}

internal fun settleReset(base: File, retired: File, keep: File, dropFailed: Boolean = false, sync: () -> Unit = ::syncFilesystems) {
    if (!retired.present()) return
    val list = File(retired, KEEP_LIST)
    val listed = readKeepList(list)
    val carry = File(retired, "home.carry")
    val home = if (carry.exists()) carry else File(retired, "rootfs/root")
    for (rel in listed.orEmpty()) {
        val from = File(home, rel.removePrefix("root/"))
        val to = File(keep, rel)
        if (!from.present() || to.present()) continue
        try {
            L2sMigration(File(base, "rootfs"), sync, within = from, relocatedStore = File(home, ".l2s")).run()
        } catch (_: Exception) {
            if (!dropFailed) throw KeepFailed(rel)
        }
        to.parentFile?.mkdirs()
        if (!from.renameTo(to) && !dropFailed) throw KeepFailed(rel)
    }
    if (listed != null) {
        pruneKept(keep, listed)
        prunePhoneSkills(base, listed)
    }
    list.delete()
    retired.deleteRecursivelySafely()
}

private fun prunePhoneSkills(base: File, paths: List<String>) {
    if (ResetKeep.UI_AND_SKILLS.paths.all { it in paths }) return
    val records = File(base.parentFile, "phone-skills")
    records.deleteRecursivelySafely()
    check(!records.present()) { "Could not remove private phone skills." }
}

private fun readKeepList(file: File): List<String>? {
    if (!file.isFile) return null
    return file.readLines().map { it.trim() }.filter { it in ResetKeep.ALL }
}

private fun pruneKept(keep: File, paths: List<String>) {
    if (!keep.present()) return
    for (rel in ResetKeep.ALL) if (rel !in paths) File(keep, rel).deleteRecursivelySafely()
    keep.deleteEmptyDirs()
}

internal fun restoreKept(keep: File, rootfs: File, dropFailed: Boolean = false) {
    val dropped = File(keep.parentFile, "${keep.name}.dropped")
    dropped.deleteRecursivelySafely()
    if (!keep.present()) return
    val trash = File(rootfs.parentFile, "keep.trash")
    trash.deleteRecursivelySafely()
    for (rel in ResetKeep.ALL) {
        val kept = File(keep, rel)
        if (!kept.present()) continue
        val target = File(rootfs, rel)
        val aside = File(trash, rel)
        if (target.present()) {
            aside.parentFile?.mkdirs()
            if (!target.renameTo(aside)) {
                if (dropFailed) continue
                throw KeepFailed(rel)
            }
        }
        target.parentFile?.mkdirs()
        if (!kept.renameTo(target)) {
            if (aside.present()) aside.renameTo(target)
            if (dropFailed) continue
            throw KeepFailed(rel)
        }
    }
    trash.deleteRecursivelySafely()
    if (!dropFailed) {
        keep.deleteEmptyDirs()
        return
    }
    if (keep.renameTo(dropped)) dropped.deleteRecursivelySafely() else keep.deleteRecursivelySafely()
}

private fun File.deleteEmptyDirs() {
    if (isSymlink() || !isDirectory) return
    listFiles()?.forEach { it.deleteEmptyDirs() }
    if (list()?.isEmpty() == true) delete()
}
