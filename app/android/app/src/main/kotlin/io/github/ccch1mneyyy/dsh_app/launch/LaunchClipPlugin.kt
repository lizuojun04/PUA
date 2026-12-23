package io.github.ccch1mneyyy.dsh_app.launch

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.graphics.Bitmap
import android.media.AudioManager
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.VideoSize
import androidx.media3.exoplayer.ExoPlayer
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.view.TextureRegistry
import java.io.File
import java.io.FileOutputStream
import kotlin.concurrent.thread

class LaunchClipPlugin : FlutterPlugin, MethodChannel.MethodCallHandler {
    private lateinit var methods: MethodChannel
    private lateinit var textures: TextureRegistry
    private var audio: AudioManager? = null
    private var context: Context? = null

    private val ringer = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            for (clip in clips.values) applyVolume(clip)
        }
    }
    private val main = Handler(Looper.getMainLooper())
    private val clips = HashMap<Long, Clip>()

    private class Clip(val producer: TextureRegistry.SurfaceProducer, val player: ExoPlayer) {
        var prepared = false
        var volume = 0f

        var rendered = false
    }

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        textures = binding.textureRegistry
        audio = binding.applicationContext.getSystemService(Context.AUDIO_SERVICE) as? AudioManager
        context = binding.applicationContext
        val filter = IntentFilter(AudioManager.RINGER_MODE_CHANGED_ACTION)
        runCatching {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                binding.applicationContext.registerReceiver(ringer, filter, Context.RECEIVER_NOT_EXPORTED)
            } else {
                @Suppress("UnspecifiedRegisterReceiverFlag")
                binding.applicationContext.registerReceiver(ringer, filter)
            }
        }
        methods = MethodChannel(binding.binaryMessenger, "dsh/launch_clip").also { it.setMethodCallHandler(this) }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        methods.setMethodCallHandler(null)
        runCatching { context?.unregisterReceiver(ringer) }
        context = null
        for (id in clips.keys.toList()) close(id)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "probe" -> {
                val path = call.argument<String>("path")
                val poster = call.argument<String>("poster")
                if (path == null || poster == null) {
                    result.error("invalid", null, null)
                    return
                }
                thread(name = "dsh-launch-probe", isDaemon = true) {
                    val answer = probe(path, poster)
                    main.post { result.success(answer) }
                }
            }
            "open" -> open(
                call.argument<String>("path"),
                loop = call.argument<Boolean>("loop") == true,
                volume = call.argument<Number>("volume")?.toFloat() ?: 0f,
                result = result,
            )
            "play" -> {
                val clip = clips[call.argument<Number>("texture")?.toLong() ?: -1L]
                if (clip != null) {
                    applyVolume(clip)
                    clip.player.play()
                }
                result.success(clip != null)
            }
            "pause" -> {
                val clip = clips[call.argument<Number>("texture")?.toLong() ?: -1L]
                clip?.player?.pause()
                result.success(clip != null)
            }
            "volume" -> {
                val clip = clips[call.argument<Number>("texture")?.toLong() ?: -1L]
                if (clip != null) {
                    clip.volume = call.argument<Number>("volume")?.toFloat() ?: 0f
                    applyVolume(clip)
                }
                result.success(clip != null)
            }
            "close" -> {
                call.argument<Number>("texture")?.toLong()?.let { close(it) }
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun applyVolume(clip: Clip) {
        val heard = audio?.ringerMode == AudioManager.RINGER_MODE_NORMAL
        val v = if (heard) clip.volume.coerceIn(0f, 1f) else 0f
        clip.player.volume = v
    }

    private fun open(path: String?, loop: Boolean, volume: Float, result: MethodChannel.Result) {
        if (path == null || !File(path).isFile) {
            result.success(null)
            return
        }
        val app = context ?: return result.success(null)
        val producer = textures.createSurfaceProducer()
        val player = ExoPlayer.Builder(app)
            .setAudioAttributes(
                AudioAttributes.Builder().setUsage(C.USAGE_MEDIA).setContentType(C.AUDIO_CONTENT_TYPE_MOVIE).build(),
                false,
            )
            .build()
        val clip = Clip(producer, player).also { it.volume = volume }
        val id = producer.id()
        clips[id] = clip
        var answered = false
        fun answer(value: Any?) {
            if (answered) return
            answered = true
            result.success(value)
        }
        fun publish() {
            if (!clip.prepared || answered) return
            val angle = if (producer.handlesCropAndRotation()) {
                0
            } else {
                LaunchClips.rotation(player.videoFormat?.rotationDegrees ?: 0)
            }
            answer(mapOf("texture" to id, "rotation" to angle, "showing" to clip.rendered))
        }
        try {
            player.setMediaItem(MediaItem.fromUri(Uri.fromFile(File(path))))
            applyVolume(clip)
            player.repeatMode = if (loop) Player.REPEAT_MODE_ONE else Player.REPEAT_MODE_OFF
            producer.setCallback(object : TextureRegistry.SurfaceProducer.Callback {
                override fun onSurfaceAvailable() {
                    player.setVideoSurface(producer.surface)
                }

                override fun onSurfaceCleanup() {
                    player.clearVideoSurface()
                }
            })
            player.addListener(object : Player.Listener {
                override fun onVideoSizeChanged(size: VideoSize) {
                    if (size.width <= 0 || size.height <= 0) return
                    val resized = producer.width != size.width || producer.height != size.height
                    producer.setSize(size.width, size.height)
                    if (resized && !producer.handlesCropAndRotation()) {
                        player.setVideoSurface(producer.surface)
                    }
                }

                override fun onRenderedFirstFrame() {
                    clip.rendered = true
                    if (answered) methods.invokeMethod("showing", mapOf("texture" to id))
                }

                override fun onPlaybackStateChanged(state: Int) {
                    when (state) {
                        Player.STATE_READY -> if (!clip.prepared) {
                            clip.prepared = true
                            publish()
                        }
                        Player.STATE_ENDED -> methods.invokeMethod("done", mapOf("texture" to id))
                        else -> {}
                    }
                }

                override fun onPlayerError(error: PlaybackException) {
                    if (!answered) close(id)
                    methods.invokeMethod("done", mapOf("texture" to id))
                    answer(null)
                }
            })
            player.setVideoSurface(producer.surface)
            player.prepare()
        } catch (_: Exception) {
            close(id)
            answer(null)
        }
    }

    private fun close(id: Long) {
        val clip = clips.remove(id) ?: return
        clip.player.release()
        runCatching { clip.producer.release() }
    }

    private fun probe(path: String, poster: String): Map<String, Any>? {
        val retriever = MediaMetadataRetriever()
        return try {
            retriever.setDataSource(path)
            if (retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_HAS_VIDEO) != "yes") return null
            val ms = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull() ?: return null
            val w = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH)?.toIntOrNull() ?: return null
            val h = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT)?.toIntOrNull() ?: return null
            val rotation = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_ROTATION)?.toIntOrNull() ?: 0
            val (width, height) = LaunchClips.shown(w, h, rotation)
            val sound = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_HAS_AUDIO) == "yes"
            val frame = retriever.getFrameAtTime(0, MediaMetadataRetriever.OPTION_CLOSEST_SYNC) ?: return null
            val scaled = LaunchClips.posterSize(frame.width, frame.height).let { (pw, ph) ->
                if (pw == frame.width && ph == frame.height) frame else Bitmap.createScaledBitmap(frame, pw, ph, true)
            }
            val encoded = FileOutputStream(poster).use { scaled.compress(Bitmap.CompressFormat.PNG, 100, it) }
            if (scaled !== frame) scaled.recycle()
            frame.recycle()
            if (!encoded) return null
            mapOf("durationMs" to ms.toInt(), "width" to width, "height" to height, "audio" to sound)
        } catch (_: Exception) {
            null
        } finally {
            runCatching { retriever.release() }
        }
    }
}

internal object LaunchClips {
    private const val POSTER_SIDE = 1440

    fun shown(width: Int, height: Int, rotation: Int): Pair<Int, Int> =
        if (rotation(rotation) == 90 || rotation(rotation) == 270) height to width else width to height

    fun rotation(degrees: Int): Int = when (((degrees % 360) + 360) % 360) {
        90 -> 90
        180 -> 180
        270 -> 270
        else -> 0
    }

    fun posterSize(width: Int, height: Int): Pair<Int, Int> {
        val long = maxOf(width, height)
        if (long <= POSTER_SIDE) return width to height
        val scale = POSTER_SIDE.toDouble() / long
        return maxOf(1, (width * scale).toInt()) to maxOf(1, (height * scale).toInt())
    }
}
