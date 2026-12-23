package io.github.ccch1mneyyy.dsh_app.phone.background

import io.github.ccch1mneyyy.dsh_app.R

object SecureSettingsGrant {
    const val PERMISSION = "android.permission.WRITE_SECURE_SETTINGS"

    const val GRANTED = "granted"

    const val SHIZUKU = "shizuku"

    const val ADB = "adb"

    const val SHIZUKU_PERMISSION = "shizukuPermission"

    const val SUI = "sui"
    const val SUI_PERMISSION = "suiPermission"
    const val ROOT = "root"

    const val SETUP = "setup"

    fun path(granted: Boolean, shizuku: ShizukuStatus, adb: AdbStatus): String = when {
        granted -> GRANTED
        shizuku.running && shizuku.granted -> SHIZUKU
        adb.paired && adb.wirelessDebugging != false -> ADB
        shizuku.running -> SHIZUKU_PERMISSION
        else -> SETUP
    }

    fun command(packageName: String): String = "adb shell pm grant $packageName $PERMISSION"

    enum class Attempt { UNAVAILABLE, DENIED, EXECUTED, FAILED, CANCELLED }

    fun attempt(ok: Boolean, error: String?): Attempt = when {
        ok -> Attempt.EXECUTED
        error == "systemOperationDenied" -> Attempt.DENIED
        error == "deviceUnavailable" -> Attempt.UNAVAILABLE
        else -> Attempt.FAILED
    }

    fun failureReason(granted: Boolean, attempt: Attempt): Int? = if (granted) null else when (attempt) {
        Attempt.UNAVAILABLE -> R.string.a11y_keeper_grant_unavailable
        Attempt.DENIED -> R.string.a11y_keeper_grant_denied
        Attempt.EXECUTED -> R.string.a11y_keeper_grant_not_acquired
        Attempt.FAILED -> R.string.a11y_keeper_grant_failed
        Attempt.CANCELLED -> R.string.background_selection_cancelled
    }

    fun privilegedPath(granted: Boolean, shizuku: ShizukuStatus, adb: AdbStatus, rootSelected: Boolean, rootConnected: Boolean): String {
        val legacy = path(granted, shizuku, adb)
        return when {
            granted -> GRANTED
            rootSelected -> if (rootConnected) ROOT else SETUP
            shizuku.provider != ShizukuStatus.SUI -> legacy
            legacy == SHIZUKU -> SUI
            legacy == SHIZUKU_PERMISSION -> SUI_PERMISSION
            else -> legacy
        }
    }
}
