package io.github.ccch1mneyyy.dsh_app.pet
internal class CompanionTuck(private val idleMs: Long) {
    var tucked = false
    private var byHand = false
    private var heldAt = 0L
    private var putAwayBubble: String? = null

    fun wanted(bubble: Boolean, held: Boolean, blocked: Boolean, calm: Boolean, lastCallAt: Long, now: Long): Boolean {
        if (held || bubble) heldAt = now
        val idle = calm && now - maxOf(lastCallAt, heldAt) >= idleMs
        val want = !bubble && !blocked && (byHand || idle)
        if (!want) byHand = false
        return want
    }

    fun putAway(bubbleId: String?) {
        byHand = true
        putAwayBubble = bubbleId
    }

    fun keeps(bubbleId: String) = tucked && bubbleId == putAwayBubble

    fun letGo() {
        byHand = false
    }

    fun reset() {
        tucked = false
        byHand = false
        heldAt = 0L
        putAwayBubble = null
    }
}
