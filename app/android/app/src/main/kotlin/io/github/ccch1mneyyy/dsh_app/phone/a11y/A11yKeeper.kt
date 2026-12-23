package io.github.ccch1mneyyy.dsh_app.phone.a11y

import android.Manifest
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.SystemClock
import android.provider.Settings
import android.util.Log
import io.github.ccch1mneyyy.dsh_app.phone.PhoneControl

object A11yKeeper {
    private const val TAG = "DshA11yKeeper"

    private const val REBIND_GAP_MS = 1_000L

    private var plan: KeeperPlan? = null

    fun granted(context: Context): Boolean =
        context.checkSelfPermission(Manifest.permission.WRITE_SECURE_SETTINGS) == PackageManager.PERMISSION_GRANTED

    @Synchronized
    fun check(context: Context): Boolean {
        val app = context.applicationContext
        val plan = plan ?: KeeperPlan(app.packageName, PhoneA11yService::class.java.name).also { plan = it }
        val on = PhoneControl.switchedOn(app)
        val connected = PhoneA11yService.isConnected()
        val granted = on && !connected && granted(app)
        val list = if (granted) read(app) else null
        val step = plan.next(on, granted, list, connected, SystemClock.elapsedRealtime())
        try {
            when (step) {
                KeeperPlan.Step.ADD -> {
                    if (!writeIfAllowed(app, plan, enable = true)) return false
                }
                KeeperPlan.Step.REBIND -> {
                    if (!writeIfAllowed(app, plan, enable = false)) return false
                    SystemClock.sleep(REBIND_GAP_MS)
                    if (!writeIfAllowed(app, plan, enable = true)) return false
                }
                KeeperPlan.Step.NONE -> return granted
            }
            Log.i(TAG, "accessibility service ${if (step == KeeperPlan.Step.ADD) "re-added" else "rebound"}")
        } catch (e: Exception) {
            Log.w(TAG, "restore failed", e)
        }
        return granted
    }

    private fun writeIfAllowed(app: Context, plan: KeeperPlan, enable: Boolean): Boolean =
        synchronized(PhoneControl.keeperSwitchLock) {
            if (!PhoneControl.switchedOn(app) || !granted(app)) return@synchronized false
            val current = read(app)
            write(app, if (enable) plan.withMe(current) else plan.withoutMe(current), enable)
            true
        }

    private fun read(app: Context): String? =
        Settings.Secure.getString(app.contentResolver, Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES)

    private fun write(app: Context, list: String, enable: Boolean) {
        check(Settings.Secure.putString(app.contentResolver, Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES, list))
        if (enable) check(Settings.Secure.putInt(app.contentResolver, Settings.Secure.ACCESSIBILITY_ENABLED, 1))
    }

    class Receiver : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            if (intent.action != Intent.ACTION_MY_PACKAGE_REPLACED) return
            val pending = goAsync()
            Thread({
                try {
                    check(context)
                } finally {
                    pending.finish()
                }
            }, "dsh-a11y-keeper").start()
        }
    }
}

class KeeperPlan(private val pkg: String, private val cls: String) {
    enum class Step { NONE, ADD, REBIND }

    private val me = "$pkg/$cls"
    private var unboundSince = NEVER
    private var heldSince = NEVER
    private var writes = 0
    private var nextAt = 0L

    fun next(on: Boolean, granted: Boolean, list: String?, connected: Boolean, now: Long): Step {
        if (!on) {
            unboundSince = NEVER
            heldSince = NEVER
            writes = 0
            nextAt = 0L
            return Step.NONE
        }
        if (connected) {
            unboundSince = NEVER
            if (heldSince == NEVER) heldSince = now
            if (now - heldSince >= STABLE_MS) {
                writes = 0
                nextAt = 0L
            }
            return Step.NONE
        }
        heldSince = NEVER
        if (!granted) {
            unboundSince = NEVER
            return Step.NONE
        }
        val step = if (!listed(list)) {
            Step.ADD
        } else {
            if (unboundSince == NEVER) unboundSince = now
            if (now - unboundSince < UNBOUND_MS) return Step.NONE
            Step.REBIND
        }
        if (now < nextAt) return Step.NONE
        writes = (writes + 1).coerceAtMost(8)
        nextAt = now + backoff(writes)
        unboundSince = NEVER
        return step
    }

    fun listed(list: String?): Boolean = list.orEmpty().split(':').any(::ours)

    fun withMe(list: String?): String = when {
        listed(list) -> list.orEmpty()
        list.isNullOrEmpty() -> me
        else -> "$list:$me"
    }

    fun withoutMe(list: String?): String = list.orEmpty().split(':').filterNot(::ours).joinToString(":")

    private fun ours(entry: String): Boolean {
        val e = entry.trim()
        val slash = e.indexOf('/')
        if (slash <= 0 || e.substring(0, slash) != pkg) return false
        val c = e.substring(slash + 1)
        return c == cls || (c.startsWith('.') && pkg + c == cls)
    }

    companion object {
        private const val NEVER = Long.MIN_VALUE

        const val UNBOUND_MS = 10_000L

        const val STABLE_MS = 60_000L

        private const val FIRST_WAIT_MS = 5_000L
        private const val MAX_WAIT_MS = 10 * 60_000L

        fun backoff(n: Int): Long = minOf(FIRST_WAIT_MS shl (n - 1).coerceIn(0, 7), MAX_WAIT_MS)
    }
}
