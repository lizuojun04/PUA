package io.github.ccch1mneyyy.dsh_app.notify

import android.app.AlarmManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import io.flutter.plugin.common.MethodCall
import io.github.ccch1mneyyy.dsh_app.MainActivity
import io.github.ccch1mneyyy.dsh_app.R
import io.github.ccch1mneyyy.dsh_app.i18n.AppStrings
import io.github.ccch1mneyyy.dsh_app.phone.PhoneNotificationMarker
import io.github.ccch1mneyyy.dsh_app.theme.ThemeAccent

internal object TimerAlarm {
    private const val CHANNEL = "dsh-timer"
    private val texts = listOf("title", "text", "publicText", "sessionId", "host")

    fun schedule(context: Context, call: MethodCall) {
        val id = requireNotNull(call.argument<String>("id")?.takeIf { it.isNotEmpty() }) { "id is required" }
        val at = requireNotNull(call.argument<Number>("atMs")) { "atMs is required" }.toLong()
        context.getSystemService(NotificationManager::class.java).createNotificationChannel(
            NotificationChannel(CHANNEL, call.argument<String>("channelName") ?: AppStrings.APP_NAME,
                NotificationManager.IMPORTANCE_HIGH),
        )
        val intent = Intent(context, Receiver::class.java).setData(uri(id))
        for (key in texts) intent.putExtra(key, call.argument<String>(key))
        val alarm = PendingIntent.getBroadcast(context, 0, intent,
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        val alarms = context.getSystemService(AlarmManager::class.java)
        if (Build.VERSION.SDK_INT < 31 || alarms.canScheduleExactAlarms()) {
            alarms.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, at, alarm)
        } else {
            alarms.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, at, alarm)
        }
    }

    fun cancel(context: Context, id: String) {
        PendingIntent.getBroadcast(context, 0, Intent(context, Receiver::class.java).setData(uri(id)),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_NO_CREATE)?.let {
            context.getSystemService(AlarmManager::class.java).cancel(it)
            it.cancel()
        }
        context.getSystemService(NotificationManager::class.java).cancel(tag(id), 0)
    }

    private fun uri(id: String): Uri = Uri.Builder().scheme("dsh-timer").authority("alarm").appendPath(id).build()

    private fun tag(id: String) = "dsh-timer|$id"

    class Receiver : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            val id = intent.data?.lastPathSegment ?: return
            val session = intent.getStringExtra("sessionId")
            val host = intent.getStringExtra("host")
            val code = tag(id).hashCode()
            val open = if (!session.isNullOrEmpty() && host != null) {
                ChatNotifier(context).sessionIntent(session, host, "timer", null, code)
            } else {
                PendingIntent.getActivity(context, code,
                    Intent(context, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
                    PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
            }
            val public = Notification.Builder(context, CHANNEL)
                .setSmallIcon(R.drawable.ic_stat_dsh)
                .setColor(ThemeAccent.notificationColor(context))
                .setContentTitle(PhoneNotificationMarker.label(AppStrings.APP_NAME))
                .setContentText(intent.getStringExtra("publicText"))
                .build()
            val notification = Notification.Builder(context, CHANNEL)
                .setSmallIcon(R.drawable.ic_stat_dsh)
                .setColor(ThemeAccent.notificationColor(context))
                .setContentTitle(PhoneNotificationMarker.label(intent.getStringExtra("title") ?: AppStrings.APP_NAME))
                .setContentText(intent.getStringExtra("text"))
                .setCategory(Notification.CATEGORY_ALARM)
                .setVisibility(Notification.VISIBILITY_PRIVATE)
                .setPublicVersion(public)
                .setShowWhen(true)
                .setAutoCancel(true)
                .setContentIntent(open)
                .build()
            context.getSystemService(NotificationManager::class.java).notify(tag(id), 0, notification)
        }
    }
}
