package io.github.ccch1mneyyy.dsh_app.phone

class PhoneCaller
class ToolOutput(val text: String, val isError: Boolean = false)

fun main(excluded: Array<String>) {
    print(Json.write(PhoneToolCatalog.listJson().filterNot { it["name"] in excluded }))
}
