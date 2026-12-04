package org.vexlang.ui

// The core's one window, held by the host that showed last: a host that
// takes it detaches the one holding it, and a host that lets go detaches
// only while it still holds it, so a late release never tears down a newer
// host's attachment.
internal class Attachment<T : Any>(private val detach: () -> Unit) {
    // The host the backend is attached for, or null.
    var owner: T? = null
        private set

    // Makes [host] the owner, detaching the previous owner first; the caller
    // then attaches the backend for [host].
    fun take(host: T) {
        if (owner != null) {
            owner = null
            detach()
        }
        owner = host
    }

    // Detaches when [host] is still the owner; returns whether it was.
    fun release(host: T): Boolean {
        if (owner !== host) return false
        owner = null
        detach()
        return true
    }

    fun holds(host: T) = owner === host
}
