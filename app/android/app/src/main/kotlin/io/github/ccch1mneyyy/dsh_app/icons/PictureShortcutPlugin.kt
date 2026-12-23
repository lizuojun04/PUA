package io.github.ccch1mneyyy.dsh_app.icons

import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.ShortcutInfo
import android.content.pm.ShortcutManager
import android.graphics.BitmapFactory
import android.graphics.drawable.Icon
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.github.ccch1mneyyy.dsh_app.shortcuts.EntryActivity
import io.github.ccch1mneyyy.dsh_app.shortcuts.ShortcutsPlugin

class PictureShortcutPlugin : FlutterPlugin, MethodChannel.MethodCallHandler {
    private lateinit var context: Context
    private lateinit var methods: MethodChannel
    private val main = Handler(Looper.getMainLooper())
    private var receiver: BroadcastReceiver? = null

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        methods = MethodChannel(binding.binaryMessenger, CHANNEL).also { it.setMethodCallHandler(this) }
        val r = object : BroadcastReceiver() {
            override fun onReceive(c: Context, intent: Intent) {
                main.post { methods.invokeMethod("pinned", null) }
            }
        }
        try {
            if (Build.VERSION.SDK_INT >= 33) {
                context.registerReceiver(r, IntentFilter(ACTION_PINNED), Context.RECEIVER_NOT_EXPORTED)
            } else {
                context.registerReceiver(r, IntentFilter(ACTION_PINNED))
            }
            receiver = r
        } catch (_: Exception) {
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        methods.setMethodCallHandler(null)
        receiver?.let { runCatching { context.unregisterReceiver(it) } }
        receiver = null
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "pin" -> {
                val label = PictureShortcuts.label(call.argument<String>("label"))
                val png = call.argument<ByteArray>("png")
                if (png == null || png.isEmpty() || png.size > PictureShortcuts.MAX_PNG_BYTES) {
                    result.error("invalid", "no picture", null)
                    return
                }
                ShortcutsPlugin.worker.execute {
                    val answer = pin(label, png)
                    main.post { result.success(answer) }
                }
            }
            else -> result.notImplemented()
        }
    }

    private fun pin(label: String, png: ByteArray): Map<String, Boolean> {
        val manager = context.getSystemService(ShortcutManager::class.java)
        if (manager == null || !manager.isRequestPinShortcutSupported) {
            return mapOf("supported" to false, "requested" to false)
        }
        return try {
            val bitmap = BitmapFactory.decodeByteArray(png, 0, png.size)
                ?: return mapOf("supported" to true, "requested" to false)
            val info = ShortcutInfo.Builder(context, PictureShortcuts.id(System.currentTimeMillis()))
                .setShortLabel(label)
                .setLongLabel(label)
                .setIcon(Icon.createWithAdaptiveBitmap(bitmap))
                .setIntent(EntryActivity.openApp(context))
                .build()
            val callback = PendingIntent.getBroadcast(
                context,
                REQUEST,
                Intent(ACTION_PINNED).setPackage(context.packageName),
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
            )
            mapOf("supported" to true, "requested" to manager.requestPinShortcut(info, callback.intentSender))
        } catch (_: Exception) {
            mapOf("supported" to true, "requested" to false)
        }
    }

    companion object {
        const val CHANNEL = "dsh/picture_shortcut"
        private const val ACTION_PINNED = "io.github.ccch1mneyyy.dsh_app.action.PICTURE_SHORTCUT_PINNED"
        private const val REQUEST = 0x5049
    }
}

internal object PictureShortcuts {
    const val MAX_PNG_BYTES = 2 * 1024 * 1024

    private const val MAX_LABEL = 24

    const val PREFIX = "picture:"

    fun id(now: Long) = "$PREFIX$now"

    fun label(raw: String?): String {
        val clean = raw.orEmpty().replace(Regex("\\s+"), " ").trim()
        if (clean.isEmpty()) return "PUA"
        return if (clean.codePointCount(0, clean.length) <= MAX_LABEL) clean
        else clean.substring(0, clean.offsetByCodePoints(0, MAX_LABEL))
    }
}
