// Tests of where snapping scroll views and lists come to rest, run on the
// JVM with no device: tools/check.sh compiles them with Snap.kt.
package org.vexlang.ui

private var failures = 0

private fun check(ok: Boolean, what: String) {
    if (!ok) {
        failures++
        System.err.println("FAIL $what")
    }
}

fun main() {
    val offsets = longArrayOf(0, 100, 250, 700, 0)
    val n = 4
    check(Snap.pick(offsets, n, 0, 230, 0, 300) == 250L, "a slow release rests at the nearest offset")
    check(Snap.pick(offsets, n, 0, 160, 0, 300) == 100L, "the nearest offset may be behind")
    check(Snap.pick(offsets, n, 0, 30, 1000, 300) == 100L, "a fling goes on to the next offset")
    check(Snap.pick(offsets, n, 250, 240, -1000, 300) == 100L, "a fling back goes to the offset before")
    check(Snap.pick(offsets, n, 250, 650, 3000, 300) == 700L, "a long fling rests nearest its natural end")
    check(Snap.pick(offsets, n, 700, 900, 1000, 300) == 700L, "the last offset holds a fling past it")
    check(Snap.pick(offsets, 0, 10, 90, 0, 300) == 90L, "no offsets leave the fling alone")

    check(Snap.page(380, 0, 300, 1000, 5000) == 0L, "a slow release rests on the nearest page")
    check(Snap.page(620, 0, 300, 1000, 5000) == 1000L, "past half a page it rests on the next")
    check(Snap.page(120, 1000, 300, 1000, 5000) == 1000L, "a fling moves one page on")
    check(Snap.page(1880, -1000, 300, 1000, 5000) == 1000L, "a fling back moves one page back")
    check(Snap.page(1000, 1000, 300, 1000, 5000) == 2000L, "a fling from a resting page moves to the next")
    check(Snap.page(4800, 1000, 300, 1000, 4500) == 4500L, "the last page ends at the content's end")

    if (failures > 0) kotlin.system.exitProcess(1)
    println("ok   snap")
}
