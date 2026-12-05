// Tests that list work waits until no patch buffer is being applied and no
// call into the core is in progress (the platform contract's re-entry
// guard), run on the JVM with no device: tools/check.sh compiles them with
// ListQueue.kt.
package org.vexlang.ui

private var failures = 0

private fun check(ok: Boolean, what: String) {
    if (!ok) {
        failures++
        System.err.println("FAIL $what")
    }
}

private class FakeList(val name: String)

// A core whose calls into the backend set its re-entry guard, and a
// backend that applies buffers as the Android one does: buffers handed
// over inside a core call queue their list work, buffers applied after the
// call returned run it at the end of their decode loop.
private class Harness {
    val queue = ListQueue<FakeList>()
    var guard = false
    val log = ArrayList<String>()
    var nested: (() -> Unit)? = null

    val run: (FakeList, Int, IntArray, Int, Int) -> Unit = { list, op, data, at, n ->
        log.add("${list.name} $op ${(at until at + n).map { data[it] }} guard=$guard busy=${queue.busy}")
        nested?.let {
            nested = null
            it()
        }
    }

    // Decodes a buffer holding [records], each queued list work.
    fun decode(records: List<Pair<FakeList, Int>>) {
        queue.enter()
        try {
            for ((list, value) in records) {
                val at = queue.add(list, 1, 1)
                queue.put(at, value)
                // A drain in the middle of the buffer does nothing.
                queue.drain(run)
            }
        } finally {
            queue.leave()
        }
    }

    // A buffer the core applies from inside one of its calls.
    fun applyInCore(records: List<Pair<FakeList, Int>>) {
        decode(records)
    }

    // A buffer applied after the core call that made it returned.
    fun apply(records: List<Pair<FakeList, Int>>) {
        decode(records)
        queue.drain(run)
    }

    // A core call that applies [records] while its guard is set.
    fun coreCall(records: List<Pair<FakeList, Int>>): List<Pair<FakeList, Int>> {
        guard = true
        applyInCore(records)
        guard = false
        return emptyList()
    }
}

fun main() {
    val h = Harness()
    val a = FakeList("a")
    val b = FakeList("b")

    // A frame's buffer: the core returns, then Kotlin decodes and drains.
    h.apply(listOf(a to 1, b to 2))
    check(h.log == listOf("a 1 [1] guard=false busy=false", "b 1 [2] guard=false busy=false"), "a frame's list updates run after its buffer, in order: ${h.log}")

    // A buffer the core applies from inside a call waits for it to return.
    h.log.clear()
    h.coreCall(listOf(a to 3))
    check(h.log.isEmpty() && h.queue.pending, "updates applied inside a core call wait")
    h.queue.drain(h.run)
    check(h.log == listOf("a 1 [3] guard=false busy=false"), "they run once the call returned: ${h.log}")

    // A bind's buffer, applied while the queue drains, queues work that
    // runs in the same drain, after the work that bound.
    h.log.clear()
    h.nested = { h.apply(listOf(b to 5)) }
    h.apply(listOf(a to 4, a to 6))
    check(h.log == listOf("a 1 [4] guard=false busy=false", "a 1 [6] guard=false busy=false", "b 1 [5] guard=false busy=false"), "nested work runs in order: ${h.log}")
    check(!h.queue.pending, "the queue empties")

    // A list that went drops its work.
    h.log.clear()
    h.decode(listOf(a to 7, b to 8))
    h.queue.forget(a)
    h.queue.drain(h.run)
    check(h.log == listOf("b 1 [8] guard=false busy=false"), "a destroyed list's work is dropped: ${h.log}")

    // Numbers past the first growth keep their values.
    h.log.clear()
    h.queue.enter()
    val at = h.queue.add(a, 2, 100)
    for (k in 0 until 100) h.queue.put(at + k, k)
    h.queue.leave()
    var sum = 0
    h.queue.drain { _, _, data, s, n -> for (k in s until s + n) sum += data[k] }
    check(sum == 4950, "long payloads survive: $sum")

    if (failures > 0) kotlin.system.exitProcess(1)
    println("ok   list queue")
}
