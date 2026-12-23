package io.github.ccch1mneyyy.dsh_app.nativemedia

import android.content.SharedPreferences

class NativeTrial(private val marks: Marks, private val key: String) {
    interface Marks {
        fun has(name: String): Boolean

        fun set(name: String, on: Boolean)
    }

    fun blocked(): Boolean {
        if (marks.has("$key.bad")) return true
        if (!marks.has("$key.trying")) return false
        marks.set("$key.bad", true)
        marks.set("$key.trying", false)
        return true
    }

    val proven: Boolean get() = marks.has("$key.ok")

    fun begin() = marks.set("$key.trying", true)

    fun passed() {
        marks.set("$key.ok", true)
        marks.set("$key.trying", false)
    }

    fun dropped() = marks.set("$key.trying", false)

    companion object {
        fun marks(prefs: SharedPreferences) = object : Marks {
            override fun has(name: String) = prefs.getBoolean(name, false)

            override fun set(name: String, on: Boolean) {
                prefs.edit().putBoolean(name, on).commit()
            }
        }
    }
}
