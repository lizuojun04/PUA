package io.github.ccch1mneyyy.dsh_app.phone.background

import io.github.ccch1mneyyy.dsh_app.phone.PhoneAppIdentity

internal object TargetIdentity {
    fun requested(pkg: String, uid: Any?): PhoneAppIdentity? = (uid as? Int)?.takeIf { it >= 0 }?.let { PhoneAppIdentity(pkg, it) }

    fun sameApp(shownPackage: String?, shownUid: Int?, target: PhoneAppIdentity): Boolean =
        shownPackage == target.packageName && (shownUid == null || shownUid == target.uid)

    enum class Placement(val wire: String) { OTHER_DISPLAY("leftDisplay"), NONE("closed"), OWNED_DISPLAY("behind") }

    fun placement(pkg: String, ownedDisplay: Int, tasks: List<Pair<Int, Set<String>>>): Placement = when {
        tasks.any { it.first == ownedDisplay && pkg in it.second } -> Placement.OWNED_DISPLAY
        tasks.any { pkg in it.second } -> Placement.OTHER_DISPLAY
        else -> Placement.NONE
    }

    fun supported(version: Any?): Boolean = version is Int && version == 1

    fun matches(expected: PhoneAppIdentity, packageName: String?, uid: Int?): Boolean =
        packageName == expected.packageName && uid == expected.uid

    fun receipt(expected: PhoneAppIdentity, version: Any?, pkg: Any?, uid: Any?): Boolean =
        supported(version) && pkg is String && uid is Int && matches(expected, pkg, uid)

    fun shown(pkg: Any?, uid: Any?): PhoneAppIdentity? =
        if (pkg is String && uid is Int && uid >= 0) PhoneAppIdentity(pkg, uid) else null

    fun backgroundOpenConfirmed(expected: PhoneAppIdentity, ok: Any?, evidence: Any?, displayId: Any?,
                                targetVersion: Any?, pkg: Any?, uid: Any?): Boolean =
        ok is Boolean && ok && evidence is Int && evidence == 1 && displayId is Int && displayId > 0 &&
            receipt(expected, targetVersion, pkg, uid)
}
