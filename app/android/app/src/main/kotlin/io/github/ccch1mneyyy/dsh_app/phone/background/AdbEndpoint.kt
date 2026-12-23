package io.github.ccch1mneyyy.dsh_app.phone.background

import java.net.InetAddress

internal data class AdbEndpoint(val address: InetAddress, val port: Int) {
    companion object {
        fun discovered(address: InetAddress?, port: Int): AdbEndpoint? =
            if (address != null && port in 1..65535) AdbEndpoint(address, port) else null
    }
}

internal class AdbDiscoverySlot {
    private var owner: Any? = null
    private var endpoint: AdbEndpoint? = null

    @Synchronized fun begin(): Any = Any().also {
        owner = it
        endpoint = null
    }

    @Synchronized fun retire() {
        owner = null
        endpoint = null
    }

    @Synchronized fun publish(ticket: Any, address: InetAddress?, port: Int): Boolean {
        if (owner !== ticket) return false
        val value = AdbEndpoint.discovered(address, port) ?: return false
        endpoint = value
        return true
    }

    @Synchronized fun current(): AdbEndpoint? = endpoint

    @Synchronized fun discard(expected: AdbEndpoint?) {
        if (endpoint === expected) endpoint = null
    }
}
