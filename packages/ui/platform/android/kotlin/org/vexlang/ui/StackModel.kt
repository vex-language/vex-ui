package org.vexlang.ui

// The bookkeeping of a stack of screens: the screens the core gave it, in
// order, the one on screen, the ones the platform popped that the core
// hasn't destroyed yet, and the transition between two of them. The core's
// changes are taken as they arrive and made visible once per buffer by
// [commit]; a screen the core destroys stays a child until no transition
// shows it. Free of Android types, so it is tested on the JVM.
internal class StackModel<S : Any> {
    // What a commit or a native pop changes on screen: the screen shown
    // before and the one shown after, whether the change goes forward (a
    // push) or backward (a pop), whether it animates, whether the running
    // transition stops first, and the screens to drop at once.
    class Plan<S>(
        val from: S?,
        val to: S?,
        val forward: Boolean,
        val animate: Boolean,
        val cancel: Boolean,
        val drop: List<S>,
    )

    // The core's screens, bottom first.
    val entries = ArrayList<S>()
    // Every child of the stack: the entries and the destroyed screens a
    // transition still shows.
    val children = ArrayList<S>()
    // The screen on screen, or the one a running transition ends on.
    var top: S? = null
        private set
    // The two screens of the running transition, outgoing first.
    val moving = ArrayList<S>()
    // Whether the next commit takes effect without a transition.
    var skip = false

    // The entries as of the last commit, which tell a push from a pop.
    private val committed = ArrayList<S>()
    // Screens above [top] that the platform popped, waiting for their
    // destroy, or for a move that shows them again.
    private val popped = ArrayList<S>()
    // Destroyed screens dropped when the running transition ends.
    private val dropLater = ArrayList<S>()

    // The depth of the screen on screen, 0 for the bottom one, -1 for none.
    val depth: Int get() = top?.let { entries.indexOf(it) } ?: -1

    // Whether the platform's back can pop a screen.
    val canPop: Boolean get() = depth > 0

    // Whether a transition is running.
    val animating: Boolean get() = moving.isNotEmpty()

    // Takes [s] into the entries before [anchor], or last when it is null.
    fun insert(s: S, anchor: S?) {
        entries.add(at(anchor), s)
        if (!children.contains(s)) children.add(s)
    }

    // Moves the entry [s] before [anchor], or last; a screen the platform
    // popped shows again.
    fun move(s: S, anchor: S?) {
        entries.remove(s)
        entries.add(at(anchor), s)
        popped.remove(s)
    }

    // Takes [s] out of the entries; it stays a child until a commit drops it.
    fun remove(s: S) {
        entries.remove(s)
        popped.remove(s)
    }

    private fun at(anchor: S?): Int {
        if (anchor == null) return entries.size
        val i = entries.indexOf(anchor)
        return if (i < 0) entries.size else i
    }

    // Makes the screen on screen the last entry the platform didn't pop;
    // [animations] says whether a change may animate. Returns what changes.
    fun commit(animations: Boolean): Plan<S> {
        val skipped = skip
        skip = false
        var i = entries.size - 1
        while (i >= 0 && popped.contains(entries[i])) i--
        val to = if (i >= 0) entries[i] else null
        popped.retainAll { entries.indexOf(it) > i }
        val from = top
        val dead = children.filter { !entries.contains(it) }
        if (to === from) {
            val drop = dead.filter { !moving.contains(it) }
            for (d in dead) if (moving.contains(d) && !dropLater.contains(d)) dropLater.add(d)
            children.removeAll(drop)
            remember()
            return Plan(from, to, true, false, false, drop)
        }
        val was = committed.indexOf(to)
        val forward = to == null || was < 0 || was > committed.indexOf(from)
        val animate = animations && !skipped && from != null && to != null
        return change(from, to, forward, animate, dead).also { remember() }
    }

    // Pops the screens above depth [left] as the platform's back does;
    // returns what changes, or null when [left] isn't below the screen
    // shown.
    fun pop(left: Int, animations: Boolean): Plan<S>? {
        val d = depth
        if (left < 0 || left >= d) return null
        for (k in left + 1 until entries.size) if (!popped.contains(entries[k])) popped.add(entries[k])
        val dead = children.filter { !entries.contains(it) }
        return change(top, entries[left], false, animations, dead)
    }

    private fun change(from: S?, to: S?, forward: Boolean, animate: Boolean, dead: List<S>): Plan<S> {
        val cancel = moving.isNotEmpty()
        moving.clear()
        dropLater.clear()
        val drop = ArrayList<S>()
        for (d in dead) {
            if (animate && d === from) dropLater.add(d) else drop.add(d)
        }
        children.removeAll(drop)
        if (animate) {
            moving.add(from!!)
            moving.add(to!!)
        }
        top = to
        return Plan(from, to, forward, animate, cancel, drop)
    }

    private fun remember() {
        committed.clear()
        committed.addAll(entries)
    }

    // Ends the running transition; returns the destroyed screens it showed,
    // which go now.
    fun transitionEnded(): List<S> {
        moving.clear()
        val drop = ArrayList(dropLater)
        dropLater.clear()
        children.removeAll(drop)
        return drop
    }

    // Forgets every screen, as the stack goes.
    fun clear() {
        entries.clear()
        children.clear()
        committed.clear()
        popped.clear()
        moving.clear()
        dropLater.clear()
        top = null
        skip = false
    }
}
