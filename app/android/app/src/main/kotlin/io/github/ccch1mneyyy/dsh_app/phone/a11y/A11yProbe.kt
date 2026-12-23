package io.github.ccch1mneyyy.dsh_app.phone.a11y

import io.github.ccch1mneyyy.dsh_app.i18n.AppStrings
import io.github.ccch1mneyyy.dsh_app.R
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.util.Log
import android.view.accessibility.AccessibilityManager
import io.github.ccch1mneyyy.dsh_app.phone.AppVisibility
import io.github.ccch1mneyyy.dsh_app.phone.ConfirmRequest
import io.github.ccch1mneyyy.dsh_app.phone.PhoneProbeCommand
import io.github.ccch1mneyyy.dsh_app.phone.PhoneProbeRun
import io.github.ccch1mneyyy.dsh_app.phone.PhoneControl
import java.io.File
import java.util.concurrent.Executors

internal class A11yProbe(private val service: PhoneA11yService, private val driver: MainScreenDriver, private val overlay: ControlOverlay) {
    private val executor = Executors.newSingleThreadExecutor { r -> Thread(r, "dsh-a11y-probe") }
    private val dir = File(service.filesDir, "a11y-probe").apply { mkdirs() }

    private val control = PhoneControl.get(service)
    @Volatile private var attached = true
    private val replies = ProbeReplyFiles(dir) { attached && PhoneA11yService.instance === service }
    private var managed: PhoneProbeRun? = null
    private var explicitBeginId: Long? = null

    @Synchronized private fun managedRun(): PhoneProbeRun {
        check(attached)
        return managed ?: control.newDebugProbeRun().also { managed = it }
    }

    private fun closeManaged(detaching: Boolean = false): Boolean {
        val old = synchronized(this) {
            if (detaching) attached = false
            managed.also { managed = null }
        }
        return old?.close() == true
    }

    private val receiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            val seq = intent.getIntExtra("seq", 0)
            val cmd = intent.getStringExtra("cmd") ?: return
            val args = Args(intent)
            executor.execute { run(seq, cmd, args) }
        }
    }

    private class Args(val intent: Intent) {
        fun s(name: String) = intent.getStringExtra(name)
        fun i(name: String) = intent.getStringExtra(name)?.toIntOrNull() ?: intent.getIntExtra(name, -1).takeIf { it >= 0 }
        fun b(name: String) = intent.getStringExtra(name)?.toBooleanStrictOrNull() ?: intent.getBooleanExtra(name, false)
    }

    fun register() {
        val filter = IntentFilter(ACTION)
        if (Build.VERSION.SDK_INT >= 33) service.registerReceiver(receiver, filter, "android.permission.DUMP", null, Context.RECEIVER_EXPORTED)
        else service.registerReceiver(receiver, filter, "android.permission.DUMP", null)
        Log.i(TAG, "debug probe listening for $ACTION")
    }

    fun unregister() {
        runCatching { service.unregisterReceiver(receiver) }
        closeManaged(detaching = true)
        executor.shutdownNow()
    }

    private fun run(seq: Int, cmd: String, a: Args) {
        if (cmd in PhoneProbeCommand.names || cmd == "target") {
            managedCommand(seq, cmd, a)
            return
        }
        if (cmd == "navigation-material") {
            try {
                PhoneControl.get(service).collectNavigationMaterial(driver, seq) { bytes ->
                    replies.publishText(bytes)
                }
            } catch (_: Exception) {   }
            return
        }
        val t0 = SystemClock.uptimeMillis()
        val out = try {
            when (cmd) {
                "fg" -> "fg=${driver.foregroundPackage()} availability=${driver.availability()} enabled=${PhoneA11yService.isEnabled(service)}"
                "status" -> { overlay.status(a.s("text")); "ok" }
                "confirm" -> overlay.confirm(ConfirmRequest(a.s("sentence") ?: AppStrings.get(service, R.string.overlay_probe_confirm), a.s("app"), null, a.b("first"), (a.i("ms") ?: 30_000).toLong())).name
                "handoff" -> overlay.handoff(a.s("reason") ?: AppStrings.get(service, R.string.overlay_probe_password), (a.i("ms") ?: 60_000).toLong()).name
                "injecttest" -> injectTest(a.b("relax"))
                "guard" -> "lastGuardVerdict=${overlay.lastGuardVerdict}"
                "task" -> PhoneControl.get(service).tasks.snapshot().toString()
                "interrupt" -> {
                    val before = PhoneControl.get(service).tasks.snapshot()
                    val manager = service.getSystemService(AccessibilityManager::class.java)
                    if (!manager.isEnabled) "requested=false accessibility-disabled before=$before" else {
                        manager.interrupt()
                        "requested=true callback=pending before=$before"
                    }
                }
                "begin" -> {
                    closeManaged()
                    control.tasks.begin()
                    control.tasks.snapshot().also { explicitBeginId = it.id }.toMap().toString()
                }
                "finish" -> finish(a.s("session"), a.s("host"), a.intent.getBooleanExtra("reopen", true))
                "palette" -> {
                    overlay.debugDark = when (a.s("mode")) { "dark" -> true; "light" -> false; else -> null }
                    overlay.onConfigurationChanged()
                    "palette=${overlay.debugDark}"
                }
                "overlay" -> OverlayPrefs.write(
                    service,
                    buildMap {
                        a.s("opacity")?.toFloatOrNull()?.let { put("idleOpacity", it) }
                        a.s("auto")?.toBooleanStrictOrNull()?.let { put("autoCollapse", it) }
                    },
                ).toString()
                "form" -> { overlay.debugForm(a.s("form") ?: "capsule"); "ok" }
                "press" -> { overlay.debugKey(a.s("key") ?: "pause"); "ok" }
                "unlocks" -> {
                    overlay.debugUnlocks = when (a.s("set")) {
                        "none" -> io.github.ccch1mneyyy.dsh_app.phone.PhoneUnlocks()
                        "system" -> io.github.ccch1mneyyy.dsh_app.phone.PhoneUnlocks(systemPages = true)
                        "secrets" -> io.github.ccch1mneyyy.dsh_app.phone.PhoneUnlocks(secretFields = true)
                        "all" -> io.github.ccch1mneyyy.dsh_app.phone.PhoneUnlocks(systemPages = true, secretFields = true, ownApp = true)
                        else -> null
                    }
                    "unlocks=${overlay.debugUnlocks}"
                }
                "app" -> { overlay.debugApp = a.s("name"); "app=${overlay.debugApp}" }
                "freeze" -> { overlay.debugFreeze = a.b("on"); "freeze=${overlay.debugFreeze}" }
                "state" -> overlay.debugState()
                "windows" -> windows()
                else -> "unknown cmd $cmd"
            }
        } catch (e: Throwable) {
            Log.w(TAG, "probe $cmd failed", e)
            "ERROR ${e.javaClass.simpleName}: ${e.message}"
        }
        val text = "seq=$seq cmd=$cmd ms=${SystemClock.uptimeMillis() - t0}\n$out\n"
        if (replies.publishText(text.toByteArray(Charsets.UTF_8))) text.chunked(3_000).forEach { Log.i(TAG, it) }
    }

    private fun managedCommand(seq: Int, cmd: String, args: Args) {
        val start = SystemClock.uptimeMillis()
        val command = if (cmd == "target") null else try {
            PhoneProbeCommand.from(cmd, args::s, args::i, args::b)
        } catch (_: IllegalArgumentException) { null }
        replies.publish(seq, cmd, { SystemClock.uptimeMillis() - start }, { closeManaged() }) {
            if (cmd == "target") {
                (managedRun().target(args.s("sid"), args.i("id")) ?: "target unavailable") to null
            } else if (command == null) {
                "ok=false msg=invalid arguments" to null
            } else {
                val reply = managedRun().call(command)
                reply.body(cmd) to reply.image
            }
        }
    }

    private fun injectTest(relax: Boolean): String {
        val result = arrayOfNulls<String>(1)
        val thread = Thread {
            result[0] = overlay.confirm(ConfirmRequest(AppStrings.get(service, R.string.overlay_probe_injection), AppStrings.get(service, R.string.overlay_probe_app), null, false, 8_000)).name
        }
        thread.start()
        SystemClock.sleep(1_500)
        val button = overlay.debugButtonCenter(AppStrings.get(service, R.string.overlay_allow_once)) ?: return "allow button not found".also { thread.join(10_000) }
        overlay.debugIgnoreInjectGuard = relax
        val sent = try {
            if (relax) {
                val path = android.graphics.Path().apply { moveTo(button.first.toFloat(), button.second.toFloat()) }
                val gesture = android.accessibilityservice.GestureDescription.Builder()
                    .addStroke(android.accessibilityservice.GestureDescription.StrokeDescription(path, 0, 60)).build()
                val latch = java.util.concurrent.CountDownLatch(1)
                service.dispatchGesture(gesture, object : android.accessibilityservice.AccessibilityService.GestureResultCallback() {
                    override fun onCompleted(g: android.accessibilityservice.GestureDescription?) { latch.countDown() }
                    override fun onCancelled(g: android.accessibilityservice.GestureDescription?) { latch.countDown() }
                }, Handler(Looper.getMainLooper()))
                latch.await(3, java.util.concurrent.TimeUnit.SECONDS)
            } else {
                Actuator(service, overlay).let { act -> act.tap(button.first, button.second).also { act.close() } }
            }
        } finally { overlay.debugIgnoreInjectGuard = false }
        thread.join(12_000)
        return "button=${button.first},${button.second} sent=$sent relax=$relax decision=${result[0]} guard=${overlay.lastGuardVerdict}"
    }

    private fun finish(session: String?, host: String?, reopen: Boolean): String {
        val control = PhoneControl.get(service)
        val managedClosed = closeManaged()
        val legacy = explicitBeginId
        explicitBeginId = null
        val closed = when {
            legacy != null -> control.finishTask(legacy) || managedClosed
            managedClosed -> true
            else -> control.finishTask()
        }
        if (!closed || !reopen || AppVisibility.visible) return "closed=$closed opened=${AppVisibility.visible} launched=false"
        val launched = control.reopen(session, host)
        val deadline = SystemClock.uptimeMillis() + 3_000
        while (launched && !AppVisibility.visible && SystemClock.uptimeMillis() < deadline) SystemClock.sleep(50)
        return "closed=true opened=${AppVisibility.visible} launched=$launched after=${3_000 - (deadline - SystemClock.uptimeMillis())}ms"
    }

    private fun windows(): String {
        val sb = StringBuilder()
        val active = service.rootInActiveWindow
        sb.append("rootInActiveWindow: window=${active?.windowId} pkg=${active?.packageName} children=${active?.childCount}\n")
        for (w in service.windows.sortedByDescending { it.layer }) {
            val root = w.root
            sb.append("id=${w.id} type=${w.type} layer=${w.layer} active=${w.isActive} focused=${w.isFocused} title=${w.title} ")
            sb.append("root=${if (root == null) "NULL" else "${root.packageName} children=${root.childCount} visible=${root.isVisibleToUser}"}\n")
        }
        return sb.toString()
    }

    companion object {
        private const val TAG = "DshA11yProbe"
        const val ACTION = "io.github.ccch1mneyyy.dsh_app.A11Y_PROBE"
    }
}
