package io.github.ccch1mneyyy.dsh_app.phone.skills

import android.content.Context
import io.github.ccch1mneyyy.dsh_app.phone.SkillReplaySupport
import io.github.ccch1mneyyy.dsh_app.phone.a11y.MarkorNavigation

internal object PhoneSkillReplayApps {
    val descriptors: Map<String, PhoneSkillRoute.Descriptor> = emptyMap()
    data class Choice(val app: PhoneSkillReplaySelections.App, val label: String)

    fun choices(context: Context, descriptorId: String): List<Choice> {
        if (descriptorId !in descriptors) return emptyList()
        if (descriptorId != "markor-navigation-v1") return emptyList()
        return try {
            val info = context.packageManager.getApplicationInfo(MarkorNavigation.PACKAGE, 0)
            val observed = MarkorNavigation.selectedApp(context, MarkorNavigation.PACKAGE, info.uid) ?: return emptyList()
            listOf(Choice(PhoneSkillReplaySelections.App(MarkorNavigation.PACKAGE, observed.uid,
                observed.version, observed.updated, observed.signers), context.packageManager.getApplicationLabel(info).toString()))
        } catch (_: Exception) { emptyList() }
    }
    fun summary(route: PhoneSkillRoute.Route): String? {
        if (route.descriptorId !in descriptors || SkillReplaySupport.screen(route) == null) return null
        return route.steps.indices.joinToString("\n") { index ->
            "${index + 1}. 核对当前所选应用、导航页面和唯一更多选项；已选中不再点击，否则只尝试一次，并核对实际选中状态。"
        }
    }
}
