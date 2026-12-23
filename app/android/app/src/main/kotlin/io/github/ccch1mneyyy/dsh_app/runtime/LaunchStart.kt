package io.github.ccch1mneyyy.dsh_app.runtime

import android.content.Context
import android.os.Handler
import android.os.Looper
import io.github.ccch1mneyyy.dsh_app.performance.DevicePerformance
import io.github.ccch1mneyyy.dsh_app.performance.DeviceProfile
import io.github.ccch1mneyyy.dsh_app.performance.PerformancePolicy
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import kotlin.concurrent.thread

object LaunchStart {
    private const val FLUTTER_PREFS = "FlutterSharedPreferences"
    private const val K_PHONE_STORAGE = "flutter.phone_storage"
    private const val K_VISUAL_REPLIES = "flutter.visual_replies"

    @Volatile private var tried = false
    private val decisionLatch = CountDownLatch(1)

    @Volatile var decided: Boolean? = null
        private set

    fun awaitDecision(timeoutMs: Long): Boolean? {
        if (decided != null || !tried || timeoutMs <= 0L) return decided
        runCatching { decisionLatch.await(timeoutMs, TimeUnit.MILLISECONDS) }
        return decided
    }

    internal fun cancelPending() {
        if (!tried || decided != null) return
        decided = false
        decisionLatch.countDown()
    }

    fun shouldStart(autoStart: Boolean, phase: String?, safeState: String?, autoSafe: Boolean, strikes: Int): Boolean =
        autoStart && phase == RuntimeController.Phase.INSTALLED.wire &&
            !(safeState == SafeState.OFF.wire && !autoSafe && strikes >= 2)

    fun onActivityCreate(context: Context) {
        if (tried) return
        tried = true
        val app = context.applicationContext
        thread(name = "dsh-launch-policy", isDaemon = true) {
            val profile = runCatching { DevicePerformance.read(app) }.getOrDefault(DeviceProfile())
            Handler(Looper.getMainLooper()).post { startIfAllowed(app, profile) }
        }
    }

    private fun startIfAllowed(context: Context, profile: DeviceProfile) {
        try {
            if (decided != null) return
            val prefs = context.getSharedPreferences(FLUTTER_PREFS, Context.MODE_PRIVATE)
            val controller = RuntimeController.get(context)
            if (!controller.shouldAutoStart(PerformancePolicy.autoStart(context, profile))) {
                decided = false
                return
            }
            controller.start(
                emptyMap(),
                phoneStorage = prefs.getBoolean(K_PHONE_STORAGE, false),
                mode = null,
                visualReplies = prefs.getBoolean(K_VISUAL_REPLIES, true),
            )
            decided = true
        } catch (_: Exception) {
            decided = false
        } finally {
            decisionLatch.countDown()
        }
    }
}
