package io.github.ccch1mneyyy.dsh_app.nativemedia

enum class TurnPause(
    val doneMs: Int,
    val forceMs: Int,
    val hangoverMs: Int,
) {
    QUICK(200, 3000, 700),
    NORMAL(600, 3500, 1000),
    PATIENT(1200, 5000, 1600);

    companion object {
        fun of(name: String?): TurnPause = entries.firstOrNull { it.name.equals(name, ignoreCase = true) } ?: NORMAL
    }
}
