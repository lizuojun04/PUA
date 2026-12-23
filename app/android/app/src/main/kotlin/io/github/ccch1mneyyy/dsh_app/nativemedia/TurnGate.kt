package io.github.ccch1mneyyy.dsh_app.nativemedia

interface TurnGate : AutoCloseable {
    fun consume(frame: ShortArray, levelDb: Double, nowMs: Long): SpeechGate.Edge
    fun setPlaying(on: Boolean, nowMs: Long)

    var pause: TurnPause
    fun reset() {}
    override fun close() {}
}
