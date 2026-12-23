package io.github.ccch1mneyyy.dsh_app.share

import android.app.Activity
import android.content.ClipData
import android.content.Intent
import android.os.Bundle
import io.github.ccch1mneyyy.dsh_app.MainActivity

class ShareActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val received = intent
        val forward = Intent(received).apply {
            setClass(this@ShareActivity, MainActivity::class.java)
            action = SharePlugin.ACTION_SHARE
            putExtra(SharePlugin.EXTRA_SENT_AS, received.action)
            if (clipData == null) {
                val streams = SharePlugin.streamsOf(received)
                if (streams.isNotEmpty()) {
                    clipData = ClipData.newRawUri(null, streams.first()).also { clip ->
                        for (uri in streams.drop(1)) clip.addItem(ClipData.Item(uri))
                    }
                }
            }
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                Intent.FLAG_ACTIVITY_SINGLE_TOP or
                Intent.FLAG_ACTIVITY_CLEAR_TOP or
                Intent.FLAG_GRANT_READ_URI_PERMISSION
        }
        try {
            startActivity(forward)
        } catch (_: SecurityException) {
            forward.removeFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            forward.clipData = null
            try {
                startActivity(forward)
            } catch (_: Exception) {
            }
        } catch (_: Exception) {
        }
        finish()
        @Suppress("DEPRECATION")
        overridePendingTransition(0, 0)
    }
}
