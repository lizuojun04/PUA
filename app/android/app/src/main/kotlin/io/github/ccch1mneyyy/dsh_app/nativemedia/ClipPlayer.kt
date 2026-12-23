package io.github.ccch1mneyyy.dsh_app.nativemedia

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.media.MediaPlayer
import java.io.File
import java.io.FileInputStream

class ClipPlayer(context: Context, private val listener: Listener) {
    interface Listener {
        fun onStarted()

        fun onEnded()

        fun onStopped(reason: String)

        fun onError(reason: String)
    }

    private val audio = context.getSystemService(AudioManager::class.java)
    private var player: MediaPlayer? = null
    private var generation = 0
    private var focus: AudioFocusRequest? = null
    private var prepared = false
    private var startWhenPrepared = true

    val active get() = player != null
    var playing = false
        private set

    fun play(file: File): Boolean {
        release()
        val gen = ++generation
        val p = MediaPlayer()
        player = p
        return try {
            p.setAudioAttributes(ATTRIBUTES)
            p.setOnPreparedListener {
                if (gen != generation) return@setOnPreparedListener
                prepared = true
                if (!startWhenPrepared) return@setOnPreparedListener
                if (!requestFocus()) {
                    finish(gen) { listener.onStopped("focus") }
                    return@setOnPreparedListener
                }
                try {
                    it.start()
                    playing = true
                    listener.onStarted()
                } catch (_: RuntimeException) {
                    finish(gen) { listener.onError("start") }
                }
            }
            p.setOnCompletionListener { if (gen == generation) finish(gen) { listener.onEnded() } }
            p.setOnErrorListener { _, _, _ ->
                if (gen == generation) finish(gen) { listener.onError("player") }
                true
            }
            FileInputStream(file).use { p.setDataSource(it.fd) }
            p.prepareAsync()
            true
        } catch (_: Exception) {
            release()
            false
        }
    }

    fun pause(): Boolean {
        val p = player ?: return false
        if (!prepared) {
            startWhenPrepared = false
            return true
        }
        if (!playing) return true
        return runCatching { p.pause() }.onSuccess { playing = false }.isSuccess
    }

    fun resume(): Boolean {
        val p = player ?: return false
        if (!prepared) {
            startWhenPrepared = true
            return true
        }
        if (playing) return true
        if (!requestFocus()) return false
        return runCatching { p.start() }.onSuccess {
            playing = true
            if (!startWhenPrepared) {
                startWhenPrepared = true
                listener.onStarted()
            }
        }.isSuccess
    }

    fun release(): Boolean {
        generation++
        playing = false
        prepared = false
        startWhenPrepared = true
        val p = player ?: return true
        player = null
        abandonFocus()
        return runCatching { p.release() }.isSuccess
    }

    private inline fun finish(gen: Int, then: () -> Unit) {
        if (gen != generation) return
        release()
        then()
    }

    private fun requestFocus(): Boolean {
        val am = audio ?: return true
        val gen = generation
        val request = focus ?: AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_MAY_DUCK)
            .setAudioAttributes(ATTRIBUTES)
            .setOnAudioFocusChangeListener { change ->
                if (change == AudioManager.AUDIOFOCUS_LOSS || change == AudioManager.AUDIOFOCUS_LOSS_TRANSIENT) {
                    if (player != null) finish(gen) { listener.onStopped("interrupted") }
                }
            }
            .build()
            .also { focus = it }
        return am.requestAudioFocus(request) == AudioManager.AUDIOFOCUS_REQUEST_GRANTED
    }

    private fun abandonFocus() {
        val request = focus ?: return
        focus = null
        runCatching { audio?.abandonAudioFocusRequest(request) }
    }

    private companion object {
        val ATTRIBUTES: AudioAttributes = AudioAttributes.Builder()
            .setUsage(AudioAttributes.USAGE_MEDIA)
            .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
            .build()
    }
}
