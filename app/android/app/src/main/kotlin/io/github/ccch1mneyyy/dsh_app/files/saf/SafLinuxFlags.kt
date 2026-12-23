package io.github.ccch1mneyyy.dsh_app.files.saf

object SafLinuxFlags {
    const val O_CLOEXEC = 0x80000
    const val O_PATH = 0x200000

    fun directory(noFollow: Int): Int = when (noFollow) {
        0x8000 -> 0x4000
        0x20000 -> 0x10000
        else -> throw IllegalArgumentException("unsupported Linux open flags")
    }
}
