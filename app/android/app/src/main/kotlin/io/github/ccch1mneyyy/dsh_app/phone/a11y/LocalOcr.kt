package io.github.ccch1mneyyy.dsh_app.phone.a11y

import android.graphics.Bitmap

internal interface LocalOcr {
    val unavailableReason: LocalOcrResult.Reason?
    fun recognize(bitmap: Bitmap, deadlineUptimeMs: Long, cancelled: () -> Boolean): LocalOcrResult
}

internal object NoLocalOcr : LocalOcr {
    override val unavailableReason = LocalOcrResult.Reason.NOT_INSTALLED
    override fun recognize(bitmap: Bitmap, deadlineUptimeMs: Long, cancelled: () -> Boolean) =
        LocalOcrResult.Unavailable(unavailableReason)
}
