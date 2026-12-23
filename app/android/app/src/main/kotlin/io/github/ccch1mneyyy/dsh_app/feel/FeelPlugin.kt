package io.github.ccch1mneyyy.dsh_app.feel

import android.app.NotificationManager
import android.content.Context
import android.media.AudioAttributes
import android.media.AudioManager
import android.media.SoundPool
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.os.VibrationAttributes
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import android.util.Log
import androidx.annotation.RequiresApi
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import kotlin.math.max
import kotlin.math.roundToInt

class FeelPlugin : FlutterPlugin, MethodChannel.MethodCallHandler {
    private lateinit var methods: MethodChannel
    private lateinit var context: Context
    private var vibrator: Vibrator? = null

    private var lastHaptic: String? = null
    private var lastHapticUntil = 0L
    private var pool: SoundPool? = null
    private val sounds = HashMap<String, Int>()
    private val ready = HashSet<Int>()

    private val playing = HashMap<String, Int>()

    private val wanted = HashMap<Int, Pair<String, Long>>()
    private val patterns = HashMap<String, List<Beat>>()
    private val plans = HashMap<String, List<Step>>()
    private var primitives: Primitives? = null
    private var motor: Motor? = null

    private val later = Handler(Looper.getMainLooper())

    private data class Beat(val at: Int, val intensity: Float, val sharpness: Float, val swell: Int)

    private class Step(val at: Int, val effect: VibrationEffect, val length: Int = 0)

    private enum class Motor { COMPOSED, TUNED, AMPLITUDE, BASIC }

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        vibrator = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            context.getSystemService(VibratorManager::class.java)?.defaultVibrator
        } else {
            context.getSystemService(Vibrator::class.java)
        }
        methods = MethodChannel(binding.binaryMessenger, CHANNEL).also { it.setMethodCallHandler(this) }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        methods.setMethodCallHandler(null)
        later.removeCallbacksAndMessages(null)
        pool?.release()
        pool = null
        sounds.clear()
        ready.clear()
        playing.clear()
        wanted.clear()
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "probe" -> {
                val usable = vibrator?.takeIf { Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q && it.hasVibrator() }
                result.success(
                    mapOf(
                        "haptics" to (usable != null),
                        "sounds" to true,
                        "motor" to (usable?.let { motor(it).name.lowercase() } ?: "basic"),
                    ),
                )
            }
            "patterns" -> {
                (call.arguments as? Map<*, *>)?.let(::setPatterns)
                result.success(null)
            }
            "haptic" -> {
                (call.arguments as? String)?.let(::vibrate)
                result.success(null)
            }
            "load" -> {
                @Suppress("UNCHECKED_CAST")
                (call.arguments as? Map<String, String>)?.let(::load)
                result.success(null)
            }
            "play" -> {
                (call.arguments as? String)?.let(::play)
                result.success(null)
            }
            "stop" -> {
                (call.arguments as? String)?.let(::stop)
                result.success(null)
            }
            "stopPending" -> {
                wanted.clear()
                later.removeCallbacksAndMessages(null)
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    private fun setPatterns(raw: Map<*, *>) {
        patterns.clear()
        plans.clear()
        for ((name, beats) in raw) {
            if (name !is String || beats !is List<*>) continue
            patterns[name] = beats.mapNotNull { beat ->
                val values = (beat as? List<*>)?.map { (it as? Number)?.toFloat() ?: return@mapNotNull null }
                if (values == null || values.size != 4) return@mapNotNull null
                Beat(values[0].roundToInt(), values[1].coerceIn(0f, 1f), values[2].coerceIn(0f, 1f), values[3].roundToInt())
            }.sortedBy { it.at }
        }
    }

    private fun vibrate(name: String) {
        val vibrator = vibrator ?: return
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return
        val steps = plans.getOrPut(name) { plan(vibrator, patterns[name] ?: return) ?: return }
        later.removeCallbacksAndMessages(null)
        val start = SystemClock.uptimeMillis()
        for (step in steps) {
            if (step.at <= 0) {
                vibrateNow(vibrator, step.effect)
            } else {
                later.postAtTime({
                    vibrateNow(vibrator, step.effect)
                    lastHapticUntil = max(lastHapticUntil, SystemClock.uptimeMillis() + step.length + 150)
                }, name, start + step.at)
            }
        }
        lastHaptic = name
        lastHapticUntil = start + (patterns[name]?.maxOfOrNull { it.at + it.swell } ?: 0) + 150
    }

    private fun vibrateNow(vibrator: Vibrator, effect: VibrationEffect) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            vibrator.vibrate(effect, VibrationAttributes.createForUsage(VibrationAttributes.USAGE_TOUCH))
        } else {
            @Suppress("DEPRECATION")
            vibrator.vibrate(effect, TOUCH)
        }
    }

    private fun motor(vibrator: Vibrator): Motor = motor ?: when {
        Build.VERSION.SDK_INT >= Build.VERSION_CODES.S && Primitives(vibrator).also { primitives = it }.crisp ->
            Motor.COMPOSED
        Build.VERSION.SDK_INT >= Build.VERSION_CODES.R && tunedClicks(vibrator) -> Motor.TUNED
        vibrator.hasAmplitudeControl() -> Motor.AMPLITUDE
        else -> Motor.BASIC
    }.also {
        motor = it
        Log.i(TAG, "haptics: $it")
    }

    @RequiresApi(Build.VERSION_CODES.R)
    private fun tunedClicks(vibrator: Vibrator) = vibrator.areEffectsSupported(*TUNED_CLICKS).all {
        it == Vibrator.VIBRATION_EFFECT_SUPPORT_YES
    }

    private fun plan(vibrator: Vibrator, beats: List<Beat>): List<Step>? {
        if (beats.isEmpty()) return null
        val motor = motor(vibrator)
        if (motor == Motor.COMPOSED && Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            composed(vibrator, beats)?.let { return listOf(Step(0, it)) }
        }
        if (motor == Motor.TUNED && Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            tuned(vibrator, beats)?.let { return it }
        }
        if (vibrator.hasAmplitudeControl()) return listOf(Step(0, waveform(beats)))
        return predefined(beats)?.let { listOf(Step(0, it)) }
    }

    @RequiresApi(Build.VERSION_CODES.Q)
    private fun tuned(vibrator: Vibrator, beats: List<Beat>): List<Step>? {
        val steps = ArrayList<Step>()
        for ((index, beat) in beats.withIndex()) {
            if (beat.swell > 0) {
                if (!vibrator.hasAmplitudeControl()) continue
                val end = beats.getOrNull(index + 1)?.at ?: (beat.at + beat.swell)
                val length = minOf(beat.swell, end - beat.at)
                if (length > 0) steps.add(Step(beat.at, waveform(listOf(beat.copy(at = 0, swell = length))), length))
            } else {
                val id = when {
                    beat.intensity < 0.55f -> VibrationEffect.EFFECT_TICK
                    beat.intensity < 0.8f -> VibrationEffect.EFFECT_CLICK
                    else -> VibrationEffect.EFFECT_HEAVY_CLICK
                }
                steps.add(Step(beat.at, VibrationEffect.createPredefined(id)))
            }
        }
        return steps.ifEmpty { null }
    }

    @RequiresApi(Build.VERSION_CODES.S)
    private class Primitives(vibrator: Vibrator) {
        private val ids = intArrayOf(
            VibrationEffect.Composition.PRIMITIVE_CLICK,
            VibrationEffect.Composition.PRIMITIVE_TICK,
            VibrationEffect.Composition.PRIMITIVE_THUD,
            VibrationEffect.Composition.PRIMITIVE_LOW_TICK,
            VibrationEffect.Composition.PRIMITIVE_QUICK_RISE,
            VibrationEffect.Composition.PRIMITIVE_SLOW_RISE,
        )
        private val supported = ids.zip(vibrator.arePrimitivesSupported(*ids).toList()).toMap()
        private val lengths = ids.zip(vibrator.getPrimitiveDurations(*ids).toList()).toMap()

        fun has(id: Int) = supported[id] == true
        fun length(id: Int) = lengths[id] ?: 0

        val crisp get() =
            has(VibrationEffect.Composition.PRIMITIVE_CLICK) && has(VibrationEffect.Composition.PRIMITIVE_TICK)
    }

    @RequiresApi(Build.VERSION_CODES.S)
    private fun composed(vibrator: Vibrator, beats: List<Beat>): VibrationEffect? {
        val kit = primitives ?: Primitives(vibrator).also { primitives = it }
        val click = VibrationEffect.Composition.PRIMITIVE_CLICK
        val tick = VibrationEffect.Composition.PRIMITIVE_TICK
        if (!kit.crisp) return null
        fun tap(beat: Beat): Pair<Int, Float> {
            val light = beat.intensity < 0.45f
            val round = beat.sharpness < 0.5f
            val id = when {
                round && light && kit.has(VibrationEffect.Composition.PRIMITIVE_LOW_TICK) ->
                    VibrationEffect.Composition.PRIMITIVE_LOW_TICK
                round && !light && kit.has(VibrationEffect.Composition.PRIMITIVE_THUD) ->
                    VibrationEffect.Composition.PRIMITIVE_THUD
                light -> tick
                else -> click
            }
            val scale = if (light) (beat.intensity * 1.8f).coerceIn(0.2f, 1f) else beat.intensity.coerceIn(0.2f, 1f)
            return id to scale
        }
        val composition = VibrationEffect.startComposition()
        var cursor = 0
        var added = 0
        for ((index, beat) in beats.withIndex()) {
            val (id, scale, start) = if (beat.swell > 0) {
                val rise = if (beat.swell >= 250) VibrationEffect.Composition.PRIMITIVE_SLOW_RISE else VibrationEffect.Composition.PRIMITIVE_QUICK_RISE
                if (!kit.has(rise)) continue
                val from = max(beat.at, beat.at + beat.swell - kit.length(rise))
                val next = beats.getOrNull(index + 1)
                if (next != null && max(cursor, from) + kit.length(rise) > next.at) continue
                Triple(rise, beat.intensity.coerceIn(0.1f, 1f), from)
            } else {
                val (id, scale) = tap(beat)
                Triple(id, scale, beat.at)
            }
            composition.addPrimitive(id, scale, max(0, start - cursor))
            cursor = max(cursor, start) + kit.length(id)
            added++
        }
        return if (added == 0) null else composition.compose()
    }

    private fun waveform(beats: List<Beat>): VibrationEffect {
        val timings = ArrayList<Long>()
        val amplitudes = ArrayList<Int>()
        var cursor = 0
        fun hold(ms: Int, amplitude: Int) {
            if (ms <= 0) return
            timings.add(ms.toLong())
            amplitudes.add(amplitude)
            cursor += ms
        }
        for (beat in beats) {
            hold(beat.at - cursor, 0)
            if (beat.swell > 0) {
                val steps = 4
                val each = max(1, beat.swell / steps)
                for (step in 1..steps) hold(each, amplitude(beat.intensity * step / steps))
            } else {
                hold(if (beat.sharpness >= 0.5f) 12 else 22, amplitude(beat.intensity))
            }
        }
        return VibrationEffect.createWaveform(timings.toLongArray(), amplitudes.toIntArray(), -1)
    }

    private fun amplitude(intensity: Float) = (intensity.coerceIn(0f, 1f) * 255).roundToInt().coerceIn(1, 255)

    private fun predefined(beats: List<Beat>): VibrationEffect? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return null
        val taps = beats.filter { it.swell == 0 }
        val strongest = taps.maxOfOrNull { it.intensity } ?: return null
        val id = when {
            taps.size > 1 -> VibrationEffect.EFFECT_DOUBLE_CLICK
            strongest >= 0.75f -> VibrationEffect.EFFECT_HEAVY_CLICK
            strongest >= 0.45f -> VibrationEffect.EFFECT_CLICK
            else -> VibrationEffect.EFFECT_TICK
        }
        return VibrationEffect.createPredefined(id)
    }

    private fun load(files: Map<String, String>) {
        val player = pool ?: SoundPool.Builder()
            .setMaxStreams(4)
            .setAudioAttributes(SOUNDS)
            .build()
            .also { created ->
                created.setOnLoadCompleteListener { player, id, status ->
                    val want = wanted.remove(id)
                    if (status != 0) return@setOnLoadCompleteListener
                    ready.add(id)
                    if (want != null && SystemClock.uptimeMillis() - want.second <= LATE_MS) {
                        start(player, want.first, id)
                    }
                }
                pool = created
            }
        for ((name, path) in files) {
            if (name in sounds) continue
            sounds[name] = player.load(path, 1)
        }
    }

    private fun play(name: String) {
        val player = pool ?: return
        val id = sounds[name] ?: return
        if (id !in ready) {
            wanted[id] = name to SystemClock.uptimeMillis()
            return
        }
        start(player, name, id)
    }

    private fun start(player: SoundPool, name: String, id: Int) {
        val audio = context.getSystemService(AudioManager::class.java)
        if (audio != null && audio.ringerMode != AudioManager.RINGER_MODE_NORMAL) return
        val zen = context.getSystemService(NotificationManager::class.java)?.currentInterruptionFilter ?: 0
        if (zen > NotificationManager.INTERRUPTION_FILTER_ALL) return
        val stream = player.play(id, 1f, 1f, 1, 0, 1f)
        if (stream != 0) playing[name] = stream
    }

    private fun stop(name: String) {
        if (lastHaptic == name) {
            later.removeCallbacksAndMessages(null)
            if (SystemClock.uptimeMillis() < lastHapticUntil) vibrator?.cancel()
            lastHaptic = null
        }
        sounds[name]?.let { wanted.remove(it) }
        val stream = playing.remove(name) ?: return
        pool?.stop(stream)
    }

    companion object {
        private const val CHANNEL = "dsh/feel"
        private const val TAG = "DshFeel"

        private const val LATE_MS = 300L
        private val TUNED_CLICKS = intArrayOf(
            VibrationEffect.EFFECT_TICK,
            VibrationEffect.EFFECT_CLICK,
            VibrationEffect.EFFECT_HEAVY_CLICK,
        )

        private val TOUCH: AudioAttributes = AudioAttributes.Builder()
            .setUsage(AudioAttributes.USAGE_ASSISTANCE_SONIFICATION)
            .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
            .build()

        private val SOUNDS: AudioAttributes = AudioAttributes.Builder()
            .setUsage(AudioAttributes.USAGE_MEDIA)
            .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
            .build()
    }
}
