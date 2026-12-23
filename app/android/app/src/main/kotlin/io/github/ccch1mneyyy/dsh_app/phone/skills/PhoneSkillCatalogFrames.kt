package io.github.ccch1mneyyy.dsh_app.phone.skills

import io.github.ccch1mneyyy.dsh_app.phone.Json
import io.github.ccch1mneyyy.dsh_app.phone.McpServer

internal object PhoneSkillCatalogFrames {
    private const val MAX_FRAME = 2 * 1024 * 1024
    private const val PART_SIZE = 512 * 1024

    fun send(request: McpServer.Dispatch.Skills, reply: String, emit: (String) -> Unit) {
        if (reply.length < MAX_FRAME || request.params["op"] != "catalog" ||
            request.params["catalogParts"] != 1L || request.id !is Long) {
            emit(reply)
            return
        }
        var start = 0
        var index = 0
        while (start < reply.length) {
            var end = start + minOf(PART_SIZE, reply.length - start)
            if (end < reply.length && reply[end - 1].isHighSurrogate() && reply[end].isLowSurrogate()) end--
            emit(Json.write(mapOf("jsonrpc" to "2.0", "method" to "pua/phone-skills/catalog-part",
                "params" to mapOf("id" to request.id, "index" to index, "units" to reply.length, "text" to reply.substring(start, end)))))
            start = end
            index++
        }
        emit(McpServer.result(request.id, mapOf("catalogParts" to index)))
    }
}
