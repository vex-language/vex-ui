// Tests of a list's data, lines, heights and batch updates, run on the JVM
// with no device: tools/check.sh compiles them with ListModel.kt.
package org.vexlang.ui

private var failures = 0

private fun check(ok: Boolean, what: String) {
    if (!ok) {
        failures++
        System.err.println("FAIL $what")
    }
}

private fun batch(vararg changes: Int): IntArray = changes

private fun order(old: Int, removed: IntArray, inserted: IntArray, from: IntArray, to: IntArray): List<Int> =
    ListModel.order(old, removed, removed.size, inserted, inserted.size, from, to, from.size).toList()

fun main() {
    // The order after a batch: the old index of each new item, -1 inserted.
    check(order(5, intArrayOf(1), intArrayOf(), intArrayOf(), intArrayOf()) == listOf(0, 2, 3, 4), "a remove closes the gap")
    check(order(3, intArrayOf(), intArrayOf(0), intArrayOf(), intArrayOf()) == listOf(-1, 0, 1, 2), "an insert at the start")
    check(order(4, intArrayOf(), intArrayOf(), intArrayOf(0), intArrayOf(3)) == listOf(1, 2, 3, 0), "a move to the end")
    check(
        order(5, intArrayOf(0, 4), intArrayOf(1), intArrayOf(3), intArrayOf(0)) == listOf(3, -1, 1, 2),
        "removes by old index, inserts and move targets by new",
    )

    val m = ListModel(44)
    m.reset(intArrayOf(10))
    check(m.count == 10 && m.lines == 10 && m.sections == 1, "one section of ten rows")
    check(m.lineHeight(3) == 44 && m.offsetOfLine(4) == 176L, "unbound rows use the default estimate")
    m.noteHeight(0, 60, 1)
    m.noteHeight(1, 40, 1)
    check(m.estimate(5) == 50, "unbound rows use the average of the bound ones")
    check(m.offsetOfLine(3) == 60L + 40 + 50, "offsets add known heights and estimates")
    m.noteHeight(2, 100, 2)
    check(m.estimate(2) == 100 && m.groupOf(2) == 2, "a bound row keeps its group")
    m.noteHeight(1, 30, 0)
    check(m.heightOf(1) == 30 && m.offsetOfLine(2) == 90L, "a row's new height replaces its old one")

    // Grids: each section starts a line.
    val g = ListModel(10)
    g.reset(intArrayOf(5, 3))
    g.setColumns(2)
    check(g.lines == 5, "five items in two columns and three more make five lines")
    check(g.lineOf(4) == 2 && g.lineOf(5) == 3 && g.columnOf(4) == 0 && g.columnOf(6) == 1, "lines and columns per section")
    check(g.firstOfLine(3) == 5 && g.itemsOnLine(2) == 1 && g.itemsOnLine(4) == 1, "a section's last line may be short")
    check(g.sectionOf(5) == 1 && g.itemOf(5) == 0 && g.position(1, 2) == 7, "items number across sections")
    check(g.endsSection(2) && g.startsSection(3) && !g.endsSection(1), "section edges by line")
    g.noteHeight(0, 30, 1)
    g.noteHeight(1, 50, 1)
    check(g.lineHeight(0) == 50, "a line is as tall as its tallest cell")

    // Batches carry heights with their items.
    val b = ListModel(44)
    b.reset(intArrayOf(4))
    for (i in 0 until 4) b.noteHeight(i, 10 * (i + 1), 1)
    val map = b.apply(batch(ListChange.REMOVE, 0, 1, 0, ListChange.INSERT, 0, 0, 0, ListChange.MOVE, 0, 3, 1), 0, 3)!!
    check(map.toList() == listOf(2, -1, 3, 1), "old items map to their new places")
    check(b.count == 4 && b.heightOf(0) == -1 && b.heightOf(1) == 40 && b.heightOf(2) == 10 && b.heightOf(3) == 30, "heights move with their items")

    // A batch that starts with the sections replaces the data.
    check(b.apply(batch(ListChange.SECTIONS, 0, 2, 0, ListChange.COUNT, 0, 3, 0, ListChange.COUNT, 1, 7, 0), 0, 3) == null, "a reload returns no map")
    check(b.sections == 2 && b.count == 10 && b.heightOf(0) == -1, "a reload sets the sections and forgets heights")
    val reload = b.apply(batch(ListChange.COUNT, 1, 2, 0), 0, 1)!!
    check(b.count == 5 && reload[3] == -1 && reload[0] == 0, "a count in a batch reloads its section")

    val e = ListModel(44)
    e.reset(intArrayOf(0, 2))
    check(e.sectionOf(0) == 1 && e.lineOf(1) == 1, "empty sections take no lines")
    e.clearHeights()
    check(e.lines == 2, "clearing heights keeps the lines")

    if (failures > 0) kotlin.system.exitProcess(1)
    println("ok   list model")
}
