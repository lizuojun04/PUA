package io.github.ccch1mneyyy.dsh_app.phone.background

import android.os.Bundle
import java.io.InputStream
import java.io.OutputStream
import java.util.concurrent.atomic.AtomicBoolean

class AdbFramedSession(
    private val input: InputStream,
    private val output: OutputStream,
    private val transportAlive: () -> Boolean,
    private val closeTransport: () -> Unit,
) {
    private val lock = Any()
    private val closed = AtomicBoolean(false)
    private var synced = false
    private val muxGuard = Any()
    @Volatile private var mux: FramedMuxSession<Bundle>? = null

    internal fun installMux(peer: String, retired: () -> Unit, deadlineMs: Long = FramedMuxSession.REQUEST_DEADLINE_MS) =
        synchronized(muxGuard) {
            check(!closed.get() && synced && mux == null)
            FramedMuxSession(input, output, { MuxProtocol.unwrap(Bundles.unmarshal(it), peer) },
                { retired(); close() }, deadlineMs).also { mux = it; it.start() }
        }

    internal fun exchangeMux(request: Bundle, peer: String): Bundle =
        checkNotNull(mux).exchange { id -> Bundles.marshal(MuxProtocol.request(request, peer, id)) }

    fun alive(): Boolean = !closed.get() && transportAlive()

    fun exchange(request: ByteArray): ByteArray? = synchronized(lock) {
        if (!alive()) {
            close()
            return@synchronized null
        }
        try {
            if (!synced) {
                if (!Frames.syncToMagic(input)) {
                    close()
                    return@synchronized null
                }
                synced = true
            }
            Frames.write(output, request)
            val response = Frames.read(input)
            if (response == null) close()
            if (closed.get()) null else response
        } catch (error: Exception) {
            close()
            if (error is InterruptedException || error.cause is InterruptedException) {
                Thread.currentThread().interrupt()
            }
            throw error
        }
    }

    fun close() {
        val current = synchronized(muxGuard) {
            if (!closed.compareAndSet(false, true)) return
            mux
        }
        current?.close()
        Thread({ runCatching { closeTransport() } }, "dsh-adb-close").apply {
            isDaemon = true
            start()
        }
    }
}
