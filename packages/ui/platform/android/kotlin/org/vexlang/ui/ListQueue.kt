package org.vexlang.ui

// The list work of the patch buffers being applied that makes lists bind
// cells: batch updates and scrolls to an item. A list binds by calling into
// the core, which must not happen while the core is inside one of its own
// calls into the backend, nor in the middle of a buffer, so the backend
// queues the work while it applies a buffer and runs it once no buffer is
// being applied and no call into the core is in progress (the platform
// contract's re-entry guard). Free of Android types, so it is tested on the
// JVM.
internal class ListQueue<L : Any> {
    // The work in order: its list, its kind, and where its numbers start
    // in [data] and how many there are.
    private var lists = arrayOfNulls<Any>(8)
    private var ops = IntArray(8)
    private var starts = IntArray(8)
    private var lengths = IntArray(8)
    private var data = IntArray(64)
    private var head = 0
    private var size = 0
    private var used = 0
    private var depth = 0
    private var draining = 0

    // Whether a buffer is being applied, when lists must not bind.
    val busy: Boolean get() = depth > 0

    val pending: Boolean get() = head < size

    // Marks the start and the end of applying a buffer.
    fun enter() {
        depth++
    }

    fun leave() {
        depth--
    }

    // Queues the work [op], not 0, for [list], with [n] numbers to be
    // written with [put] from the returned index.
    fun add(list: L, op: Int, n: Int): Int {
        if (size == ops.size) {
            val m = size * 2
            lists = lists.copyOf(m)
            ops = ops.copyOf(m)
            starts = starts.copyOf(m)
            lengths = lengths.copyOf(m)
        }
        if (used + n > data.size) data = data.copyOf(maxOf(used + n, data.size * 2))
        lists[size] = list
        ops[size] = op
        starts[size] = used
        lengths[size] = n
        size++
        used += n
        return starts[size - 1]
    }

    fun put(at: Int, value: Int) {
        data[at] = value
    }

    // Runs the queued work in order with [run], given the list, the kind,
    // the numbers and where they start and how many there are, unless a
    // buffer is being applied. Work that the run queues, as binds that apply
    // buffers of their own do, runs in the same drain; the arrays are reused
    // only once the outermost drain ends.
    fun drain(run: (L, Int, IntArray, Int, Int) -> Unit) {
        if (depth > 0) return
        draining++
        try {
            while (head < size) {
                val i = head++
                @Suppress("UNCHECKED_CAST")
                val list = lists[i] as L
                lists[i] = null
                if (ops[i] != 0) run(list, ops[i], data, starts[i], lengths[i])
            }
        } finally {
            draining--
            if (draining == 0 && head == size) {
                head = 0
                size = 0
                used = 0
            }
        }
    }

    // Drops the queued work of [list], which went.
    fun forget(list: L) {
        for (i in head until size) if (lists[i] === list) ops[i] = 0
    }
}
