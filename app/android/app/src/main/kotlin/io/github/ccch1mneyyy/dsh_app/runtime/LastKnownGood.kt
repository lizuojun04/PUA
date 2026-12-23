package io.github.ccch1mneyyy.dsh_app.runtime

import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.nio.file.FileAlreadyExistsException
import java.nio.file.Files

data class ProfileSnapshot(
    val bundles: List<String>,
    val deps: Set<String>,
    val versions: Map<String, String>,
    val patch: String?,
)

data class LkgPlan(
    val target: List<String>,
    val disable: List<String>,
    val enable: List<String>,
    val changed: List<String>,
    val patchChanged: Boolean,
    val bundlesChanged: Boolean,
) {
    val isEmpty: Boolean get() = !bundlesChanged && !patchChanged

    fun toMap(): Map<String, Any?> = mapOf(
        "disable" to disable,
        "enable" to enable,
        "changed" to changed,
        "patchChanged" to patchChanged,
        "empty" to isEmpty,
    )

    companion object {
        fun of(lkg: ProfileSnapshot, current: ProfileSnapshot): LkgPlan {
            fun sameVersion(name: String): Boolean {
                val then = lkg.versions[name]
                val now = current.versions[name]
                return then == null || now == null || then == now
            }
            val target = lkg.bundles.filter { name ->
                when {
                    name !in lkg.deps -> true
                    name !in current.deps -> false
                    else -> sameVersion(name)
                }
            }.distinct()
            return LkgPlan(
                target = target,
                disable = current.bundles.filter { it !in target }.distinct(),
                enable = target.filter { it !in current.bundles },
                changed = lkg.bundles.filter { it in lkg.deps && it in current.deps && it in current.bundles && !sameVersion(it) }.distinct(),
                patchChanged = !samePatch(lkg.patch, current.patch),
                bundlesChanged = target != current.bundles,
            )
        }

        fun samePatch(a: String?, b: String?): Boolean {
            val trivialA = a == null || SafeMode.isTrivialPatch(a)
            val trivialB = b == null || SafeMode.isTrivialPatch(b)
            if (trivialA && trivialB) return true
            return a?.trimEnd() == b?.trimEnd()
        }
    }
}

object LastKnownGood {
    class Record(val at: Long, val snapshot: ProfileSnapshot)

    fun webDir(rootfs: File): File = File(rootfs, "root/.dsh/profiles/web")

    fun read(rootfs: File): ProfileSnapshot? {
        val dir = webDir(rootfs)
        val pkg = profileSource(rootfs, "package.json") ?: return null
        return parse(JSONObject(pkg.readText()), dir, rootfs)
    }

    private fun profileSource(rootfs: File, name: String): File? =
        File(webDir(rootfs), name).takeIf { it.isFile }
            ?: io.github.ccch1mneyyy.dsh_app.files.GuestFiles.resolve(rootfs, "/root/.dsh/profiles/web/$name", PhoneStorage.GUEST_PATH)

    fun bootedAtReady(atLaunch: ProfileSnapshot?, readNow: () -> ProfileSnapshot?): ProfileSnapshot? =
        atLaunch ?: try {
            readNow()
        } catch (_: Exception) {
            null
        }

    fun pinBooted(booted: ProfileSnapshot?, save: (ProfileSnapshot) -> Unit): Boolean {
        save(booted ?: return false)
        return true
    }

    private fun parse(json: JSONObject, dir: File, rootfs: File): ProfileSnapshot {
        val bundles = json.optJSONObject("dsh")?.optJSONObject("profile")?.optJSONArray("bundles").strings()
        val depsJson = json.optJSONObject("dependencies")
        val deps = LinkedHashSet<String>()
        depsJson?.keys()?.forEach { deps += it }
        val versions = LinkedHashMap<String, String>()
        for (name in deps) {
            val version = try {
                val text = io.github.ccch1mneyyy.dsh_app.files.GuestFiles.resolve(
                    rootfs, "/root/.dsh/profiles/web/node_modules/$name/package.json", PhoneStorage.GUEST_PATH,
                )?.readText() ?: continue
                JSONObject(text).optString("version")
            } catch (_: Exception) {
                null
            }
            if (!version.isNullOrEmpty()) versions[name] = version
        }
        val patch = profileSource(rootfs, "cordis.patch.yml")?.readText()
        return ProfileSnapshot(bundles, deps, versions, patch)
    }

    fun load(file: File): Record? {
        if (!file.isFile) return null
        return try {
            val json = JSONObject(file.readText())
            val versionsJson = json.optJSONObject("versions")
            val versions = LinkedHashMap<String, String>()
            versionsJson?.keys()?.forEach { versions[it] = versionsJson.optString(it) }
            Record(
                at = json.optLong("at"),
                snapshot = ProfileSnapshot(
                    bundles = json.optJSONArray("bundles").strings(),
                    deps = json.optJSONArray("deps").strings().toCollection(LinkedHashSet()),
                    versions = versions,
                    patch = if (json.isNull("patch")) null else json.optString("patch"),
                ),
            )
        } catch (_: Exception) {
            null
        }
    }

    fun save(file: File, snapshot: ProfileSnapshot, at: Long) {
        val versions = JSONObject()
        snapshot.versions.forEach { (k, v) -> versions.put(k, v) }
        val json = JSONObject()
            .put("at", at)
            .put("bundles", JSONArray(snapshot.bundles))
            .put("deps", JSONArray(snapshot.deps.toList()))
            .put("versions", versions)
            .put("patch", snapshot.patch ?: JSONObject.NULL)
        file.parentFile?.mkdirs()
        SafeMode.writeAtomic(file, json.toString(2) + "\n")
    }

    fun restore(
        rootfs: File, lkg: ProfileSnapshot, stamp: String,
        missingConfig: String = "找不到主配置 profiles/web/package.json", // l10n:keep test default
        busyConfig: String = "插件配置正被别的程序修改，稍后再试", // l10n:keep test default
    ): LkgPlan {
        val dir = webDir(rootfs)
        val pkg = File(dir, "package.json")
        if (profileSource(rootfs, "package.json") == null) throw IllegalStateException(missingConfig)
        return withLock(pkg, busyConfig) {
            val source = profileSource(rootfs, "package.json") ?: throw IllegalStateException(missingConfig)
            val json = JSONObject(source.readText())
            val plan = LkgPlan.of(lkg, parse(json, dir, rootfs))
            if (plan.bundlesChanged) {
                val dsh = json.optJSONObject("dsh") ?: JSONObject().also { json.put("dsh", it) }
                val profile = dsh.optJSONObject("profile") ?: JSONObject().also { dsh.put("profile", it) }
                profile.put("bundles", JSONArray(plan.target))
                SafeMode.writeAtomic(pkg, json.toString(2).replace("\\/", "/") + "\n")
            }
            if (plan.patchChanged) {
                val patchFile = File(dir, "cordis.patch.yml")
                profileSource(rootfs, "cordis.patch.yml")?.copyTo(File(dir, "cordis.patch.yml.bak-$stamp"), overwrite = true)
                val text = lkg.patch
                if (text != null) SafeMode.writeAtomic(patchFile, text) else Files.deleteIfExists(patchFile.toPath())
            }
            plan
        }
    }

    private val CORE_BUNDLES = setOf(
        "@deepseek-ai/dsh-base",
        "@deepseek-ai/dsh-web-app",
        "@deepseek-ai/dsh-client-ui-exec-host",
    )

    fun thirdPartyBundles(bundles: List<String>, deps: Set<String>): List<String> =
        bundles.filter { name ->
            name !in CORE_BUNDLES && (name in deps || !name.startsWith("@deepseek-ai/"))
        }.distinct()

    fun readThirdPartyBundles(rootfs: File): List<String> {
        val snapshot = read(rootfs) ?: return emptyList()
        return thirdPartyBundles(snapshot.bundles, snapshot.deps)
    }

    fun disableThirdPartyBundles(
        rootfs: File,
        missingConfig: String = "找不到主配置 profiles/web/package.json", // l10n:keep test default
        busyConfig: String = "插件配置正被别的程序修改，稍后再试", // l10n:keep test default
        pid: () -> Int = { android.os.Process.myPid() },
    ): List<String> {
        val dir = webDir(rootfs)
        val pkg = File(dir, "package.json")
        if (profileSource(rootfs, "package.json") == null) return emptyList()
        return withLock(pkg, busyConfig, pid) {
            val source = profileSource(rootfs, "package.json") ?: throw IllegalStateException(missingConfig)
            val json = JSONObject(source.readText())
            val dsh = json.optJSONObject("dsh") ?: return@withLock emptyList()
            val profile = dsh.optJSONObject("profile") ?: return@withLock emptyList()
            val bundles = profile.optJSONArray("bundles").strings()
            val deps = json.optJSONObject("dependencies")?.keys()?.asSequence()?.toSet() ?: emptySet()
            val disabled = thirdPartyBundles(bundles, deps)
            if (disabled.isEmpty()) return@withLock emptyList()
            val disabledSet = disabled.toSet()
            val kept = bundles.filterNot { it in disabledSet }
            profile.put("bundles", JSONArray(kept))
            SafeMode.writeAtomic(pkg, json.toString(2).replace("\\/", "/") + "\n")
            disabled
        }
    }

    internal fun lockHolderExited(record: String, proc: File = File("/proc")): Boolean {
        val lines = record.lines()
        val pid = lines.first().trim().toIntOrNull() ?: return false
        if (!File(proc, "$pid").exists()) return true
        val identity = lines.getOrNull(1)?.trim()?.split(':')?.takeIf { it.size == 2 } ?: return false
        val boot = runCatching { File(proc, "sys/kernel/random/boot_id").readText().trim() }.getOrNull() ?: return false
        if (boot != identity[0]) return true
        val stat = runCatching { File(proc, "$pid/stat").readText() }.getOrNull() ?: return false
        val end = stat.lastIndexOf(") ")
        if (end < 0) return false
        val start = stat.substring(end + 2).split(' ').getOrNull(19) ?: return false
        return start != identity[1]
    }

    private fun <T> withLock(
        file: File,
        busyConfig: String,
        pid: () -> Int = { android.os.Process.myPid() },
        block: () -> T,
    ): T {
        val lock = File(file.path + ".lock")
        val deadline = System.currentTimeMillis() + 3000
        val owner = File.createTempFile(".dsh-lkg-lock-", ".pid", file.parentFile)
        var published = false
        try {
            owner.writeText("${pid()}\n")
            while (true) {
                try {
                    Files.createSymbolicLink(lock.toPath(), owner.toPath().fileName)
                    published = true
                    break
                } catch (_: FileAlreadyExistsException) {
                }
                val record = try {
                    lock.readText()
                } catch (_: Exception) {
                    null
                }
                if (record != null && lockHolderExited(record)) {
                    if (lock.delete()) continue
                }
                if (System.currentTimeMillis() > deadline) throw IllegalStateException(busyConfig)
                Thread.sleep(50)
            }
            return block()
        } finally {
            if (!published || lock.delete()) owner.delete()
        }
    }

    private fun JSONArray?.strings(): List<String> {
        if (this == null) return emptyList()
        val out = ArrayList<String>(length())
        for (i in 0 until length()) optString(i).takeIf { it.isNotEmpty() }?.let { out += it }
        return out
    }
}
