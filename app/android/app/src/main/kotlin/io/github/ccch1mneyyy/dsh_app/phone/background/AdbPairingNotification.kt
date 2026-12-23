package io.github.ccch1mneyyy.dsh_app.phone.background

import io.github.ccch1mneyyy.dsh_app.i18n.AppStrings
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.RemoteInput
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.util.Log
import io.github.ccch1mneyyy.dsh_app.MainActivity
import io.github.ccch1mneyyy.dsh_app.R
import io.github.ccch1mneyyy.dsh_app.phone.PhoneNotificationMarker

object AdbPairingNotification {
    const val CHANNEL_ID = "dsh_phone_pairing"
    const val NOTIFICATION_ID = 0x05D4
    const val CODE_KEY = "dsh_pairing_code"
    private const val ACTION_SUBMIT = "io.github.ccch1mneyyy.dsh_app.PHONE_ADB_PAIR_CODE"

    fun show(context: Context) {
        val manager = context.getSystemService(NotificationManager::class.java)
        manager.createNotificationChannel(
            NotificationChannel(CHANNEL_ID, AppStrings.get(context, R.string.pairing_channel), NotificationManager.IMPORTANCE_HIGH))
        val remoteInput = RemoteInput.Builder(CODE_KEY).setLabel(PhoneNotificationMarker.label(AppStrings.get(context, R.string.pairing_code))).build()
        val submit = Intent(ACTION_SUBMIT).setPackage(context.packageName)
        val pending = PendingIntent.getBroadcast(
            context, 0, submit, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_MUTABLE)
        val action = Notification.Action.Builder(0, PhoneNotificationMarker.label(AppStrings.get(context, R.string.pairing_enter)), pending)
            .addRemoteInput(remoteInput)
            .setAllowGeneratedReplies(false)
            .build()
        val notification = Notification.Builder(context, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_stat_dsh)
            .setContentTitle(PhoneNotificationMarker.label(AppStrings.get(context, R.string.pairing_title)))
            .setContentText(AppStrings.get(context, R.string.pairing_text))
            .setOngoing(true)
            .addAction(action)
            .build()
        manager.notify(NOTIFICATION_ID, notification)
    }

    fun dismiss(context: Context) {
        context.getSystemService(NotificationManager::class.java).cancel(NOTIFICATION_ID)
    }

    internal fun showResult(context: Context, result: Map<String, Any?>) {
        val text = if (result["ok"] == true) {
            AppStrings.get(context, R.string.pairing_complete)
        } else {
            val reason = result["reason"] as? String ?: AppStrings.get(context, R.string.pairing_failed)
            AppStrings.get(context, R.string.pairing_result_failure, reason)
        }
        val open = PendingIntent.getActivity(
            context, NOTIFICATION_ID,
            Intent(context, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        context.getSystemService(NotificationManager::class.java).notify(
            NOTIFICATION_ID,
            Notification.Builder(context, CHANNEL_ID)
                .setSmallIcon(R.drawable.ic_stat_dsh)
                .setContentTitle(PhoneNotificationMarker.label(AppStrings.get(context, R.string.pairing_title)))
                .setContentText(text)
                .setStyle(Notification.BigTextStyle().bigText(text))
                .setContentIntent(open)
                .setOnlyAlertOnce(true)
                .setAutoCancel(true)
                .build(),
        )
    }

    fun codeFrom(intent: Intent): String? =
        RemoteInput.getResultsFromIntent(intent)?.getCharSequence(CODE_KEY)?.toString()?.trim()

    class Receiver : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            val code = codeFrom(intent) ?: return
            Log.i("DshAdbPairing", "notification: received")
            BackgroundControl.get(context.applicationContext).adbPairFromNotification(code)
        }
    }
}
