package io.github.ccch1mneyyy.dsh_app.phone.a11y

import android.content.Context
import android.content.SharedPreferences
import kotlin.math.roundToInt

data class OverlayPrefs(
    val idleOpacity: Float = DEFAULT_OPACITY,
    val autoFold: Boolean = DEFAULT_AUTO_FOLD,
    val edgeGlow: Boolean = DEFAULT_EDGE_GLOW,
    val systemIsland: Boolean = DEFAULT_SYSTEM_ISLAND,
) {
    fun toMap(): Map<String, Any?> = linkedMapOf(
        "idleOpacity" to idleOpacity.toDouble(), "autoCollapse" to autoFold, "edgeGlow" to edgeGlow, "systemIsland" to systemIsland,
    )

    companion object {
        const val FILE = "dsh_phone_overlay"
        const val K_OPACITY = "idleOpacity"
        const val K_AUTO_FOLD = "autoFold"
        const val K_EDGE_GLOW = "edgeGlow"
        const val K_SYSTEM_ISLAND = "systemIsland"
        private const val K_CAPSULE_ANCHOR = "capsuleAnchor"
        private const val K_CAPSULE_Y = "capsuleY"

        const val DEFAULT_OPACITY = 0.7f
        const val MIN_OPACITY = 0.3f
        const val MAX_OPACITY = 1f

        const val DEFAULT_AUTO_FOLD = false

        const val DEFAULT_EDGE_GLOW = true

        const val DEFAULT_SYSTEM_ISLAND = true

        fun clampOpacity(v: Float): Float =
            if (v.isNaN()) DEFAULT_OPACITY else ((v.coerceIn(MIN_OPACITY, MAX_OPACITY) * 100).roundToInt() / 100f)

        fun prefs(context: Context): SharedPreferences = context.getSharedPreferences(FILE, Context.MODE_PRIVATE)

        fun read(context: Context): OverlayPrefs = from(prefs(context))

        fun from(p: SharedPreferences): OverlayPrefs = OverlayPrefs(
            clampOpacity(p.getFloat(K_OPACITY, DEFAULT_OPACITY)),
            p.getBoolean(K_AUTO_FOLD, DEFAULT_AUTO_FOLD),
            p.getBoolean(K_EDGE_GLOW, DEFAULT_EDGE_GLOW),
            p.getBoolean(K_SYSTEM_ISLAND, DEFAULT_SYSTEM_ISLAND),
        )

        fun write(context: Context, map: Map<*, *>?): OverlayPrefs {
            val p = prefs(context)
            val edit = p.edit()
            (map?.get("idleOpacity") as? Number)?.let { edit.putFloat(K_OPACITY, clampOpacity(it.toFloat())) }
            (map?.get("autoCollapse") as? Boolean)?.let { edit.putBoolean(K_AUTO_FOLD, it) }
            (map?.get("edgeGlow") as? Boolean)?.let { edit.putBoolean(K_EDGE_GLOW, it) }
            (map?.get("systemIsland") as? Boolean)?.let { edit.putBoolean(K_SYSTEM_ISLAND, it) }
            edit.apply()
            return from(p)
        }

        internal fun spot(p: SharedPreferences): CapsuleSpot = CapsuleSpot(
            CapsuleAnchor.entries.firstOrNull { it.name == p.getString(K_CAPSULE_ANCHOR, null) } ?: CapsuleAnchor.CENTRE,
            p.getFloat(K_CAPSULE_Y, CapsulePlacement.TOP),
        )

        internal fun saveSpot(p: SharedPreferences, spot: CapsuleSpot) {
            p.edit().putString(K_CAPSULE_ANCHOR, spot.anchor.name).putFloat(K_CAPSULE_Y, spot.fraction).apply()
        }
    }
}
