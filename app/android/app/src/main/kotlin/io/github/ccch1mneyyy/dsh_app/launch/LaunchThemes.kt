package io.github.ccch1mneyyy.dsh_app.launch

import android.app.Activity
import android.content.Context
import android.content.res.Configuration
import android.content.res.Resources
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.Log
import io.github.ccch1mneyyy.dsh_app.R
import io.github.ccch1mneyyy.dsh_app.icons.LauncherIconPlugin
import io.github.ccch1mneyyy.dsh_app.icons.LauncherIcons
import org.json.JSONObject
import java.lang.ref.WeakReference
import java.util.concurrent.atomic.AtomicInteger
import kotlin.concurrent.thread

internal object LaunchThemes {
    const val BLANK = "LaunchTheme"
    const val WHITE = "LaunchTheme.White"
    const val BLACK = "LaunchTheme.Black"

    fun forIcon(variant: String): String = "LaunchTheme." + variant.replaceFirstChar { it.uppercaseChar() }

    val all: List<String> get() = listOf(BLANK, WHITE, BLACK) + LauncherIcons.variants.map(::forIcon)

    data class Custom(val backdrop: String, val edge: Int?)

    fun next(custom: Custom?, dark: Boolean, icon: () -> String): String =
        if (custom != null) plain(custom, dark) else forIcon(icon())

    fun plain(custom: Custom, dark: Boolean): String = when (custom.backdrop) {
        "white" -> WHITE
        "black" -> BLACK
        "edge" -> custom.edge?.let { nearest(it, dark) } ?: BLANK
        else -> BLANK
    }

    fun nearest(argb: Int, dark: Boolean): String {
        val page = if (dark) PAGE_DARK else PAGE_LIGHT
        return listOf(BLANK to page, WHITE to 0xFFFFFFFF.toInt(), BLACK to 0xFF000000.toInt())
            .minByOrNull { (_, c) -> distance(argb, c) }!!.first
    }

    fun showsIcon(applied: String?, icon: String): Boolean = applied != null && applied == forIcon(icon)

    fun background(applied: String?, dark: Boolean): Int = when (applied) {
        WHITE -> 0xFFFFFFFF.toInt()
        BLACK -> 0xFF000000.toInt()
        else -> if (dark) PAGE_DARK else PAGE_LIGHT
    }

    private fun distance(a: Int, b: Int): Int {
        fun ch(c: Int, s: Int) = (c shr s) and 0xFF
        val dr = ch(a, 16) - ch(b, 16)
        val dg = ch(a, 8) - ch(b, 8)
        val db = ch(a, 0) - ch(b, 0)
        return dr * dr + dg * dg + db * db
    }

    const val PAGE_LIGHT = 0xFFEBF1FE.toInt()
    const val PAGE_DARK = 0xFF1D222C.toInt()
}

internal object LaunchThemeSync {
    private const val TAG = "DshLaunch"
    private const val PREFS = "launch_theme"
    private const val KEY_APPLIED = "applied"

    private const val FLUTTER_PREFS = "FlutterSharedPreferences"
    private const val K_CUSTOM = "flutter.launch_custom"

    fun applied(context: Context): String? = if (Build.VERSION.SDK_INT >= 33) {
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getString(KEY_APPLIED, null)
    } else {
        null
    }

    fun custom(context: Context): LaunchThemes.Custom? = try {
        val raw = context.getSharedPreferences(FLUTTER_PREFS, Context.MODE_PRIVATE).getString(K_CUSTOM, null)
        val json = raw?.let(::JSONObject)
        if (json == null || !json.optBoolean("on", true)) {
            null
        } else {
            LaunchThemes.Custom(json.optString("backdrop", "auto"), if (json.has("edge")) json.getInt("edge") else null)
        }
    } catch (_: Exception) {
        null
    }

    fun dark(context: Context) =
        (context.resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK) == Configuration.UI_MODE_NIGHT_YES

    private val main by lazy { Handler(Looper.getMainLooper()) }
    private val syncGen = AtomicInteger(0)

    fun sync(activity: Activity, preReadVariant: String? = null) {
        if (Build.VERSION.SDK_INT < 33) return
        syncGen.incrementAndGet()
        try {
            val want = LaunchThemes.next(custom(activity), dark(activity)) {
                preReadVariant ?: LauncherIconPlugin.current(activity)
            }
            val prefs = activity.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            if (prefs.getString(KEY_APPLIED, null) == want) return
            activity.splashScreen.setSplashScreenTheme(styleOf(want))
            prefs.edit().putString(KEY_APPLIED, want).commit()
        } catch (e: Exception) {
            Log.w(TAG, "splash theme: ${e.javaClass.simpleName}")
            activity.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit().remove(KEY_APPLIED).commit()
        }
    }

    fun syncAsync(activity: Activity, preReadVariant: String? = null) {
        if (Build.VERSION.SDK_INT < 33) return
        val gen = syncGen.incrementAndGet()
        val app = activity.applicationContext
        val isDark = dark(activity)
        val ref = WeakReference(activity)
        thread(name = "dsh-launch-theme-sync", isDaemon = true) {
            try {
                val want = LaunchThemes.next(custom(app), isDark) {
                    preReadVariant ?: LauncherIconPlugin.current(app)
                }
                val prefs = app.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
                if (gen != syncGen.get() || prefs.getString(KEY_APPLIED, null) == want) return@thread
                val style = styleOf(want)
                main.post {
                    if (gen != syncGen.get()) return@post
                    val host = ref.get() ?: return@post
                    if (host.isFinishing || host.isDestroyed) return@post
                    try {
                        host.splashScreen.setSplashScreenTheme(style)
                        prefs.edit().putString(KEY_APPLIED, want).apply()
                    } catch (e: Exception) {
                        Log.w(TAG, "splash theme: ${e.javaClass.simpleName}")
                        prefs.edit().remove(KEY_APPLIED).apply()
                    }
                }
            } catch (e: Exception) {
                Log.w(TAG, "splash theme: ${e.javaClass.simpleName}")
                app.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit().remove(KEY_APPLIED).apply()
            }
        }
    }

    private fun styleOf(name: String): Int = when (name) {
        LaunchThemes.WHITE -> R.style.LaunchTheme_White
        LaunchThemes.BLACK -> R.style.LaunchTheme_Black
        LaunchThemes.forIcon(LauncherIcons.MIST) -> R.style.LaunchTheme_Mist
        LaunchThemes.forIcon(LauncherIcons.NIGHT) -> R.style.LaunchTheme_Night
        LaunchThemes.forIcon(LauncherIcons.FROST) -> R.style.LaunchTheme_Frost
        LaunchThemes.forIcon(LauncherIcons.INK) -> R.style.LaunchTheme_Ink
        else -> Resources.ID_NULL
    }
}
