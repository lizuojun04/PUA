package io.github.ccch1mneyyy.dsh_app.i18n

import android.content.Context
import android.content.res.Configuration
import androidx.annotation.PluralsRes
import androidx.annotation.StringRes
import java.util.Locale

object AppStrings {
    const val APP_NAME = "PUA"

    private const val PREFS = "FlutterSharedPreferences"
    private const val KEY = "flutter.app_language"

    private val LOCALES: Map<String, Locale> = mapOf(
        "zh" to Locale.SIMPLIFIED_CHINESE,
        "en" to Locale.ENGLISH,
    )

    @Volatile private var cache: Pair<String, Context>? = null

    fun supportedLanguage(raw: String?): String? {
        val code = raw?.trim()?.lowercase(Locale.ROOT)?.substringBefore('-')?.substringBefore('_') ?: return null
        return code.takeIf { it in LOCALES }
    }

    fun language(ctx: Context): String? =
        supportedLanguage(
            (ctx.applicationContext ?: ctx)
                .getSharedPreferences(PREFS, Context.MODE_PRIVATE)
                .getString(KEY, null),
        )

    fun isEnglish(ctx: Context): Boolean =
        context(ctx).resources.configuration.locales[0].language != "zh"

    fun context(ctx: Context): Context {
        val app = ctx.applicationContext ?: ctx
        val lang = language(app) ?: return app
        cache?.let { (l, c) -> if (l == lang) return c }
        val locale = LOCALES[lang] ?: return app
        val config = Configuration(app.resources.configuration).apply { setLocale(locale) }
        return app.createConfigurationContext(config).also { cache = lang to it }
    }

    fun get(ctx: Context, @StringRes id: Int): String = context(ctx).getString(id)

    fun get(ctx: Context, @StringRes id: Int, vararg args: Any): String = context(ctx).getString(id, *args)

    fun getForLocale(ctx: Context, localeOverride: String?, @StringRes id: Int): String {
        val lang = supportedLanguage(localeOverride) ?: return get(ctx, id)
        val app = ctx.applicationContext ?: ctx
        val locale = LOCALES[lang] ?: return get(ctx, id)
        val config = Configuration(app.resources.configuration).apply { setLocale(locale) }
        return app.createConfigurationContext(config).getString(id)
    }

    fun plural(ctx: Context, @PluralsRes id: Int, count: Int, vararg args: Any): String =
        context(ctx).resources.getQuantityString(id, count, *args)
}
