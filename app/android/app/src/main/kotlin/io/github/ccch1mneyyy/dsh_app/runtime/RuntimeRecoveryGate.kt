package io.github.ccch1mneyyy.dsh_app.runtime

internal class RuntimeNotStoppedException : IllegalStateException("runtime stop or cleanup incomplete")

internal object RuntimeRecoveryGate {
    data class State(
        val phase: RuntimeController.Phase,
        val hasProcess: Boolean,
        val safeRun: Boolean,
        val resetting: Boolean,
    )

    fun check(
        state: State,
        mainProfileOnly: Boolean,
        cleanup: () -> Boolean,
    ) {
        val (phase, hasProcess, safeRun, resetting) = state
        val safeProfile = mainProfileOnly && safeRun && hasProcess &&
            phase == RuntimeController.Phase.RUNNING && !resetting
        if (safeProfile) return
        if (hasProcess || resetting || phase in setOf(
                RuntimeController.Phase.STARTING, RuntimeController.Phase.RUNNING,
                RuntimeController.Phase.STOPPING, RuntimeController.Phase.INSTALLING,
            )) throw RuntimeNotStoppedException()
        if (!cleanup()) throw RuntimeNotStoppedException()
    }
}
