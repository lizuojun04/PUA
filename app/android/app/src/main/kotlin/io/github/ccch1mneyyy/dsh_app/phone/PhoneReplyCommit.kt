package io.github.ccch1mneyyy.dsh_app.phone

class PhoneReplyCommit internal constructor() {
    private var encoded = false
    @Volatile internal var committed = false
        private set

    internal fun encoded() { encoded = true }

    internal fun commitIfEncoded() { if (encoded) committed = true }
}
