package io.github.ccch1mneyyy.dsh_app.performance

import android.content.Context

class DeviceProfile
object DevicePerformance {
    fun read(context: Context): DeviceProfile = DeviceProfile()
}
object PerformancePolicy {
    fun autoStart(context: Context, profile: DeviceProfile): Boolean =
        context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
            .getBoolean("flutter.auto_start_local", true)
}
