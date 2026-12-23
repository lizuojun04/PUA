package io.github.ccch1mneyyy.dsh_app.speech

import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioTrack
import android.os.Build
import android.os.Handler
import io.github.ccch1mneyyy.dsh_app.nativemedia.SpeechGate
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.atomic.AtomicLong
import kotlin.math.max
import kotlin.math.min

class PcmStream(
    val id: String,
    private val rate: Int,
    val call: Boolean,
    private val levels: Boolean,
    private val main: Handler,
    private val listener: Listener,
) {
    interface Listener {
        fun onStart(stream: PcmStream)
        fun onLevel(stream: PcmStream, value: Double)
        fun onDone(stream: PcmStream)
        fun onStopped(stream: PcmStream)
        fun onError(stream: PcmStream, reason: String)
    }

    private val queue = LinkedBlockingQueue<ByteArray>()

    private val waiting = AtomicLong(0)
    private var bufferBytes = 0
    @Volatile private var stopped = false
    @Volatile private var finished = false
    private var track: AudioTrack? = null
    private var thread: Thread? = null

    @Volatile var started = false
        private set

    fun open(): Boolean {
        val min = AudioTrack.getMinBufferSize(rate, AudioFormat.CHANNEL_OUT_MONO, AudioFormat.ENCODING_PCM_16BIT)
        if (min <= 0) return false
        val t = runCatching {
            AudioTrack.Builder()
                .setAudioAttributes(
                    AudioAttributes.Builder()
                        .setUsage(if (call) AudioAttributes.USAGE_VOICE_COMMUNICATION else AudioAttributes.USAGE_MEDIA)
                        .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                        .build(),
                )
                .setAudioFormat(
                    AudioFormat.Builder()
                        .setSampleRate(rate)
                        .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                        .setChannelMask(AudioFormat.CHANNEL_OUT_MONO)
                        .build(),
                )
                .setBufferSizeInBytes(max(min, rate * 2 * 2 / 5))
                .setTransferMode(AudioTrack.MODE_STREAM)
                .build()
        }.getOrNull() ?: return false
        if (t.state != AudioTrack.STATE_INITIALIZED) {
            t.release()
            return false
        }
        bufferBytes = runCatching { t.bufferSizeInFrames * 2 }.getOrDefault(rate * 2 * 2 / 5)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) runCatching { t.setStartThresholdInFrames(rate / 10) }
        track = t
        thread = Thread({ run(t) }, "dsh-speech-pcm").also { it.start() }
        return true
    }

    fun write(bytes: ByteArray): Long {
        if (stopped || finished) return -1
        if (bytes.isNotEmpty()) {
            waiting.addAndGet(bytes.size.toLong())
            queue.offer(bytes)
        }
        return waiting.get()
    }

    fun waiting(): Long = if (stopped) -1 else waiting.get()

    fun end() {
        if (stopped || finished) return
        finished = true
        queue.offer(END)
    }

    fun duck(on: Boolean) {
        runCatching { track?.setVolume(if (on) DUCKED else 1f) }
    }

    fun stop() {
        if (stopped) return
        stopped = true
        queue.offer(END)
        val t = track ?: return
        runCatching {
            t.pause()
            t.flush()
        }
    }

    private fun run(t: AudioTrack) {
        var frames = 0L
        var carry: Byte? = null
        val frameBytes = rate * 2 * LEVEL_MS / 1000
        val pending = ByteArray(frameBytes)
        val samples = if (levels) ShortArray(frameBytes / 2) else null
        var pendingLength = 0
        var failed: String? = null
        try {
            while (!stopped) {
                val chunk = queue.take()
                if (chunk === END) break
                waiting.addAndGet(-chunk.size.toLong())
                val data = carry?.let { byteArrayOf(it) + chunk } ?: chunk
                val even = data.size and 1.inv()
                carry = if (even < data.size) data[data.size - 1] else null
                if (even == 0) continue
                if (!started) {
                    t.play()
                    started = true
                    main.post { if (!stopped) listener.onStart(this) }
                }
                var offset = 0
                while (offset < even && !stopped) {
                    val n = t.write(data, offset, even - offset)
                    if (n < 0) {
                        failed = "write $n"
                        break
                    }
                    if (n == 0) Thread.sleep(5)
                    if (samples != null) {
                        var i = offset
                        while (i < offset + n) {
                            val take = min(frameBytes - pendingLength, offset + n - i)
                            System.arraycopy(data, i, pending, pendingLength, take)
                            pendingLength += take
                            i += take
                            if (pendingLength == frameBytes) {
                                val value = loudness(pending, samples)
                                val ahead = (frames + (i - offset) / 2 - t.playbackHeadPosition.toLong()).coerceAtLeast(0)
                                main.postDelayed({ if (!stopped) listener.onLevel(this, value) }, ahead * 1000 / rate)
                                pendingLength = 0
                            }
                        }
                    }
                    frames += n / 2
                    offset += n
                }
                if (failed != null) break
            }
            if (!stopped && failed == null && started) {
                val silence = ByteArray(bufferBytes)
                var at = 0
                while (at < silence.size && !stopped) {
                    val n = t.write(silence, at, silence.size - at)
                    if (n <= 0) break
                    at += n
                }
                val deadline = System.nanoTime() + (frames * 1000 / rate + 1500) * 1_000_000
                while (!stopped && t.playbackHeadPosition.toLong() and 0xFFFFFFFFL < frames && System.nanoTime() < deadline) {
                    Thread.sleep(20)
                }
            }
        } catch (_: InterruptedException) {
            stopped = true
        } catch (error: RuntimeException) {
            failed = error.javaClass.simpleName
        } finally {
            runCatching { t.stop() }
            runCatching { t.release() }
            track = null
        }
        val reason = failed
        main.post {
            when {
                stopped -> listener.onStopped(this)
                reason != null -> listener.onError(this, reason)
                else -> listener.onDone(this)
            }
        }
    }

    private fun loudness(bytes: ByteArray, samples: ShortArray): Double {
        for (k in samples.indices) {
            samples[k] = ((bytes[2 * k].toInt() and 0xFF) or (bytes[2 * k + 1].toInt() shl 8)).toShort()
        }
        val db = SpeechGate.levelOf(samples, samples.size)
        return ((db + 50.0) / 40.0).coerceIn(0.0, 1.0)
    }

    private companion object {
        val END = ByteArray(0)
        const val LEVEL_MS = 40

        const val DUCKED = 0.25f
    }
}
