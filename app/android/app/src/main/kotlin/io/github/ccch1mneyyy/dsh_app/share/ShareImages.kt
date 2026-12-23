package io.github.ccch1mneyyy.dsh_app.share

import android.content.ContentResolver
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.ImageDecoder
import android.graphics.Matrix
import android.media.ExifInterface
import android.net.Uri
import android.os.Build
import androidx.annotation.RequiresApi
import java.io.File
import kotlin.math.max
import kotlin.math.roundToInt

internal object ShareImages {
    const val MAX_SIDE = 2560
    private const val QUALITY = 88
    private val keepAsIs = setOf("image/png", "image/jpeg", "image/webp")

    fun scalable(mime: String?): Boolean =
        mime != null && mime.startsWith("image/") && mime != "image/gif" && !mime.startsWith("image/svg")

    fun mimeOf(file: File): String = if (file.name.endsWith(".png")) "image/png" else "image/jpeg"

    fun fit(width: Int, height: Int): Pair<Int, Int> {
        val long = max(width, height)
        if (long <= MAX_SIDE) return width to height
        val scale = MAX_SIDE.toDouble() / long
        return max(1, (width * scale).roundToInt()) to max(1, (height * scale).roundToInt())
    }

    fun prepare(resolver: ContentResolver, uri: Uri, target: File): File? {
        val bitmap = (if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) decodeP(resolver, uri) else decodeLegacy(resolver, uri))
            ?: return null
        try {
            val png = bitmap.hasAlpha()
            val name = ShareNames.replaceExtension(target.name, if (png) "png" else "jpg")
            val out = ShareNames.unique(target.parentFile!!, name)
            var complete = false
            try {
                val encoded = out.outputStream().use {
                    bitmap.compress(if (png) Bitmap.CompressFormat.PNG else Bitmap.CompressFormat.JPEG, QUALITY, it)
                }
                if (!encoded) return null
                complete = true
                return out
            } finally {
                if (!complete) out.delete()
            }
        } finally {
            bitmap.recycle()
        }
    }

    private class KeepOriginal : RuntimeException()

    @RequiresApi(Build.VERSION_CODES.P)
    private fun decodeP(resolver: ContentResolver, uri: Uri): Bitmap? {
        return try {
            ImageDecoder.decodeBitmap(ImageDecoder.createSource(resolver, uri)) { decoder, info, _ ->
                val (w, h) = fit(info.size.width, info.size.height)
                if (info.mimeType in keepAsIs && w == info.size.width && h == info.size.height) throw KeepOriginal()
                decoder.setTargetSize(w, h)
                decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
            }
        } catch (_: KeepOriginal) {
            null
        } catch (_: Exception) {
            null
        }
    }

    private fun decodeLegacy(resolver: ContentResolver, uri: Uri): Bitmap? {
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        val stream = resolver.openInputStream(uri) ?: return null
        stream.use { BitmapFactory.decodeStream(it, null, bounds) }
        val width = bounds.outWidth
        val height = bounds.outHeight
        if (width <= 0 || height <= 0) return null
        val (w, h) = fit(width, height)
        val orientation = orientation(resolver, uri)
        val turn = upright(orientation)
        if (bounds.outMimeType in keepAsIs && w == width && h == height && (turn.mirror || turn.degrees == 0)) return null
        var sample = 1
        while (max(width, height) / (sample * 2) >= MAX_SIDE) sample *= 2
        val options = BitmapFactory.Options().apply { inSampleSize = sample }
        val decoded = resolver.openInputStream(uri)?.use { BitmapFactory.decodeStream(it, null, options) } ?: return null
        val matrix = Matrix().apply {
            val (fw, fh) = fit(decoded.width, decoded.height)
            postScale(fw.toFloat() / decoded.width, fh.toFloat() / decoded.height)
        }
        upright(matrix, orientation)
        if (matrix.isIdentity) return decoded
        val transformed = Bitmap.createBitmap(decoded, 0, 0, decoded.width, decoded.height, matrix, true)
        if (transformed !== decoded) decoded.recycle()
        return transformed
    }

    internal fun orientation(resolver: ContentResolver, uri: Uri): Int = try {
        resolver.openInputStream(uri)?.use {
            ExifInterface(it).getAttributeInt(ExifInterface.TAG_ORIENTATION, ExifInterface.ORIENTATION_NORMAL)
        } ?: ExifInterface.ORIENTATION_NORMAL
    } catch (_: Exception) {
        ExifInterface.ORIENTATION_NORMAL
    }

    internal data class Upright(val degrees: Int, val mirror: Boolean)

    internal fun upright(orientation: Int): Upright = when (orientation) {
        ExifInterface.ORIENTATION_ROTATE_90 -> Upright(90, false)
        ExifInterface.ORIENTATION_ROTATE_180 -> Upright(180, false)
        ExifInterface.ORIENTATION_ROTATE_270 -> Upright(270, false)
        ExifInterface.ORIENTATION_FLIP_HORIZONTAL -> Upright(0, true)
        ExifInterface.ORIENTATION_FLIP_VERTICAL -> Upright(180, true)
        ExifInterface.ORIENTATION_TRANSPOSE -> Upright(90, true)
        ExifInterface.ORIENTATION_TRANSVERSE -> Upright(270, true)
        else -> Upright(0, false)
    }

    internal fun upright(matrix: Matrix, orientation: Int): Matrix = matrix.apply {
        val turn = upright(orientation)
        if (turn.degrees != 0) postRotate(turn.degrees.toFloat())
        if (turn.mirror) postScale(-1f, 1f)
    }
}
