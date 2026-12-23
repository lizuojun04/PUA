package io.github.ccch1mneyyy.dsh_app.phone.background

import java.util.concurrent.atomic.AtomicLong

class PrivilegedActionGate {
    private val generation = AtomicLong()
    fun select(): Long = generation.incrementAndGet()
    fun snapshot(): Long = generation.get()
    fun current(ticket: Long): Boolean = generation.get() == ticket
}
