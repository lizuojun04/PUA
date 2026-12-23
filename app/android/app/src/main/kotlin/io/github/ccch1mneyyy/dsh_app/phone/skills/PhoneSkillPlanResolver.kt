package io.github.ccch1mneyyy.dsh_app.phone.skills

import io.github.ccch1mneyyy.dsh_app.phone.Either
import io.github.ccch1mneyyy.dsh_app.phone.PhoneTasks
import io.github.ccch1mneyyy.dsh_app.phone.runtime.PhonePlan
import io.github.ccch1mneyyy.dsh_app.phone.runtime.PhonePlanResult
import io.github.ccch1mneyyy.dsh_app.phone.runtime.PlanInvocation
import io.github.ccch1mneyyy.dsh_app.phone.runtime.PlanOutcome
import java.util.concurrent.CompletableFuture
import java.util.concurrent.ExecutionException

internal object PhoneSkillPlanResolver {
    interface Worker {
        fun prepare(work: (PhoneSkillStore) -> Either<String, PhonePlan>): CompletableFuture<Either<String, PhonePlan>>
        fun complete(work: (Boolean) -> Unit)
    }

    fun resolve(name: String, params: Map<String, Any?>, owner: PhoneTasks.Owner,
                runs: PhoneSkillRuns, worker: Worker, onPrepared: ((PhonePlan) -> Unit)? = null): Either<String, PhonePlan> =
        resolve(name, params, owner, runs, worker, { emptyList() }, onPrepared = onPrepared)

    fun resolve(name: String, params: Map<String, Any?>, owner: PhoneTasks.Owner,
                runs: PhoneSkillRuns, worker: Worker,
                currentApps: (Set<String>) -> List<PhoneSkillScript.App>,
                onStateChange: ((PhoneSkillOrigin, PhoneSkillResult) -> Unit)? = null,
                onPrepared: ((PhonePlan) -> Unit)?): Either<String, PhonePlan> {
        val invocation = PlanInvocation()
        try {
            return worker.prepare { store ->
                when (val ready = PhoneSkillScriptReplay(store).prepare(name, params, currentApps)) {
                    is PhoneSkillScriptReplay.Preparation.NotStarted -> Either.Left(ready.message)
                    is PhoneSkillScriptReplay.Preparation.Ready -> {
                        var use: PhoneSkillRuns.ScriptUse? = null
                        invocation.attach(begin = { use = runs.beginScript(owner, ready.readStamp) }, finish = { result ->
                            runs.finishScript(use)
                            ready.prepareRepair(runs, use, result)
                            worker.complete { current ->
                                if (current) {
                                    val settled = ready.settle(result)
                                    runs.confirmScriptAccounting(use, !settled.accountingUncertain)
                                    val originalUse = use
                                    if (originalUse?.accountingConfirmed == true) settled.stateChange?.let { change ->
                                        onStateChange?.invoke(PhoneSkillOrigin(originalUse.key.session,
                                            originalUse.owner.taskId), change)
                                    }
                                } else ready.closeWithoutAccounting()
                            }
                        })
                        val plan = ready.plan.attachInvocation(invocation)
                        onPrepared?.invoke(plan)
                        Either.Right(plan)
                    }
                }
            }.get()
        } catch (failure: InterruptedException) {
            if (onPrepared == null) invocation.closeOnce(PhonePlanResult(PlanOutcome.STOPPED, stoppedAt = 1))
            Thread.currentThread().interrupt()
            throw failure
        } catch (failure: ExecutionException) {
            if (onPrepared == null) invocation.closeOnce(PhonePlanResult(PlanOutcome.STOPPED, stoppedAt = 1))
            throw (failure.cause as? Exception ?: failure)
        }
    }
}
