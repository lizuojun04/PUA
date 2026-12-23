package io.github.ccch1mneyyy.dsh_app.text

import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.systemchannels.ProcessTextChannel
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.text.ProcessTextPlugin

class CachedTextActions(
    private val inner: ProcessTextChannel.ProcessTextMethodHandler,
) : ProcessTextChannel.ProcessTextMethodHandler {
    private var actions: Map<String, String>? = null

    override fun queryTextActions(): Map<String, String> =
        actions ?: inner.queryTextActions().also { actions = it }

    override fun processTextAction(id: String, text: String, readOnly: Boolean, result: MethodChannel.Result) =
        inner.processTextAction(id, text, readOnly, result)

    fun forget() {
        actions = null
    }

    companion object {
        fun install(engine: FlutterEngine): CachedTextActions? {
            val plugin = engine.plugins.get(ProcessTextPlugin::class.java) as? ProcessTextPlugin ?: return null
            return CachedTextActions(plugin).also { engine.processTextChannel.setMethodHandler(it) }
        }
    }
}
