package io.github.ccch1mneyyy.dsh_app.phone

internal class TestSystemLaunch(
    override val target: SystemTarget,
    val kind: String = "app",
    val spec: IntentSpec? = null,
    override val packageName: String? = null,
) : SystemLaunch
