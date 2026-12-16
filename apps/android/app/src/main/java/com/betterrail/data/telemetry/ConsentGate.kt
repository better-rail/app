package com.betterrail.data.telemetry

/**
 * Orders the rider's telemetry choice. The startup reads the stored choice (suspending on disk) while the Privacy
 * switch can change it; a startup decision taken before a switch change is discarded instead of applied, so it can't
 * turn the SDKs back on after an opt-out (or off after an opt-in). Both sides apply their decision under one lock.
 */
class ConsentGate {
    private var version = 0L

    /** Taken before reading the stored choice */
    fun snapshot(): Long = synchronized(this) { version }

    /** A switch change: supersedes every earlier snapshot. [apply] runs under the gate. */
    fun change(apply: () -> Unit) = synchronized(this) {
        version++
        apply()
    }

    /** Runs [apply] with the decision read since [snapshot], unless a switch change came in between. */
    fun applyIfCurrent(snapshot: Long, apply: () -> Unit): Boolean = synchronized(this) {
        if (version != snapshot) return false
        apply()
        true
    }
}
