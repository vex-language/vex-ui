// Tests of a list's layout by anchor: binding the visible lines, scrolling,
// recycling, batch updates and heights that differ from their estimates,
// run on the JVM with no device: tools/check.sh compiles them with
// ListModel.kt and ListLayout.kt.
package org.vexlang.ui

private var failures = 0

private fun check(ok: Boolean, what: String) {
    if (!ok) {
        failures++
        System.err.println("FAIL $what")
    }
}

// A cell as the layout sees it.
private class Cell(val id: Int) {
    var item = -1
    var top = 0
}

// A layout over cells that records binds and recycles; row heights come
// from [rowHeight].
private class Fake(model: ListModel, var rowHeight: (Int) -> Int) : ListLayout<Cell>(model) {
    var binds = 0
    var made = 0
    val pool = ArrayList<Cell>()
    val bound = HashMap<Cell, Int>()
    val recycled = ArrayList<Cell>()

    override fun obtain(pos: Int): Cell {
        binds++
        val c = if (pool.isEmpty()) Cell(++made) else pool.removeAt(pool.size - 1)
        c.item = pos
        bound[c] = rowHeight(pos)
        model.noteHeight(pos, bound[c]!!, 1)
        return c
    }

    override fun rebind(cell: Cell, pos: Int) {
        binds++
        bound[cell] = rowHeight(pos)
        model.noteHeight(pos, bound[cell]!!, 1)
    }

    override fun heightOf(cell: Cell): Int = bound[cell]!!

    override fun recycle(cell: Cell) {
        bound.remove(cell)
        recycled.add(cell)
        cell.item = -1
        pool.add(cell)
    }

    override fun place(cell: Cell, pos: Int, top: Int, height: Int) {
        cell.item = pos
        cell.top = top
    }

    override fun moveBy(cell: Cell, dy: Int) {
        cell.top += dy
    }

    // Returns the items shown, in order.
    fun items(): List<Int> = (0 until shown).map { itemAt(it) }

    // Checks that the cells sit where the layout says and line up.
    fun consistent(): Boolean {
        for (i in 0 until shown) {
            val c = cell(i)
            if (c.top != topAt(i) || c.item != itemAt(i)) return false
            if (i > 0 && lineAt(i) != lineAt(i - 1) && topAt(i) != topAt(i - 1) + heightAt(i - 1)) return false
        }
        return true
    }
}

private fun list(count: Int, rowHeight: (Int) -> Int = { 50 }): Fake {
    val m = ListModel(44)
    m.reset(intArrayOf(count))
    val f = Fake(m, rowHeight)
    f.viewport = 500
    f.relayout(Relayout.KEEP)
    return f
}

fun main() {
    // Only the visible rows are bound.
    val a = list(1000)
    check(a.items() == (0 until 10).toList() && a.binds == 10, "the first layout binds the ten visible rows: ${a.items()}")
    check(a.consistent(), "cells follow each other")

    // Scrolling binds the rows entering and recycles the ones leaving.
    check(a.scrollBy(120) == 120, "a scroll inside the range moves fully")
    check(a.items() == (2 until 13).toList() && a.firstTop == -20, "rows above the view are recycled: ${a.items()} ${a.firstTop}")
    check(a.made <= 13, "scrolling reuses cells: ${a.made}")
    check(a.anchorLine == 2 && a.anchorTop == -20, "the anchor is the first line on screen")
    for (k in 0 until 400) a.scrollBy(137)
    check(a.made <= 14 && a.consistent(), "a long scroll reuses the same few cells: ${a.made}")
    check(a.scrollBy(-100000) > -100000 && a.firstLine == 0 && a.firstTop == 0, "scrolling stops at the top")
    check(!a.canScroll(-1) && a.canScroll(1), "at the top it scrolls only down")

    // At the end the last row rests at the bottom inset.
    val b = list(30)
    b.padBottom = 20
    var moved = 0
    while (true) {
        val d = b.scrollBy(300)
        if (d == 0) break
        moved += d
    }
    check(moved == 30 * 50 + 20 - 500 && b.lastBottom == 480, "scrolling stops at the end: $moved ${b.lastBottom}")
    check(!b.canScroll(1), "at the end it scrolls only up")

    // A short list rests at the top.
    val c = list(3)
    check(c.scrollBy(50) == 0 && c.scrollBy(-50) == 0 && c.items() == listOf(0, 1, 2), "a short list doesn't scroll")

    // Heights that differ from their estimates above the anchor don't move
    // the content on screen.
    val d = list(1000)
    d.scrollBy(5000)
    val line = d.anchorLine
    val top = d.anchorTop
    d.model.noteHeight(3, 400, 1)
    d.relayout(Relayout.KEEP)
    check(d.anchorLine == line && d.anchorTop == top, "content stays put when a row above changes height")
    val offset = d.offset()
    d.model.noteHeight(2, 200, 1)
    check(d.offset() == offset + 150 && d.anchorTop == top, "only the estimated offset follows a height above")

    // A row on screen that grows pushes the rows below it.
    val e = list(100)
    val grown = e.cell(1)
    e.bound[grown] = 150
    e.resized(grown, 150)
    e.relayout(Relayout.KEEP)
    check(e.topAt(2) == 200 && e.consistent(), "a taller row moves the rows below: ${e.topAt(2)}")

    // A batch update keeps the first row on screen in place.
    val f = list(100)
    f.scrollBy(260)
    val firstItem = f.itemAt(0)
    val firstTop = f.firstTop
    val binds = f.binds
    val map = f.model.apply(intArrayOf(ListChange.INSERT, 0, 0, 0, ListChange.INSERT, 0, 1, 0), 0, 2)
    f.changed(map)
    check(f.itemAt(0) == firstItem + 2 && f.firstTop == firstTop, "inserts above keep the content in place")
    check(f.binds == binds, "inserts off screen bind nothing")
    val removing = f.cell(3)
    f.recycled.clear()
    f.changed(f.model.apply(intArrayOf(ListChange.REMOVE, 0, f.itemAt(3), 0), 0, 1))
    check(f.recycled.contains(removing), "a removed row's cell is recycled")
    check(f.consistent(), "rows close the gap of a removed one")

    // A reload binds every cell afresh.
    val g = list(50)
    val before = g.binds
    g.changed(g.model.apply(intArrayOf(ListChange.SECTIONS, 0, 1, 0, ListChange.COUNT, 0, 20, 0), 0, 2))
    check(g.binds == before + 10 && g.items() == (0 until 10).toList(), "a reload binds the visible rows again")

    // Jumping to a line near the end rests at the end.
    val h = list(100)
    h.jumpTo(98)
    check(h.lastBottom == 500 && h.lastLine == 99, "a jump past the range rests at the end")
    check(h.distanceTo(95) == (h.topAt(h.indexOf(95)) - h.padTop).toLong(), "the distance to a shown line is exact")

    // A jump places a line at the top, in the middle or at the bottom.
    val p = list(100)
    p.jumpTo(50, Place.BOTTOM)
    check(p.distanceTo(50, Place.BOTTOM) == 0L && p.lastLine == 50, "a line jumps to the bottom")
    p.jumpTo(50, Place.CENTER)
    check(p.distanceTo(50, Place.CENTER) == 0L && p.indexOf(50) > 0, "a line jumps to the middle")
    p.jumpTo(0, Place.BOTTOM)
    check(p.offset() == 0L, "a jump before the range rests at the start")

    // The last line at the bottom is the end, though it is taller than the
    // view.
    val tm = ListModel(44)
    tm.reset(intArrayOf(30))
    val tall = Fake(tm) { if (it == 29) 1500 else 50 }
    tall.viewport = 500
    tall.relayout(Relayout.KEEP)
    tall.jumpTo(29, Place.BOTTOM)
    check(tall.lastBottom == 500 && !tall.canScroll(1), "the end of a tall last line is reached: ${tall.lastBottom}")

    // Grids lay lines of cells side by side.
    val m = ListModel(44)
    m.reset(intArrayOf(10))
    m.setColumns(3)
    val grid = Fake(m) { if (it == 4) 80 else 50 }
    grid.viewport = 150
    grid.relayout(Relayout.KEEP)
    check(grid.items() == (0 until 9).toList(), "a grid binds whole lines: ${grid.items()}")
    check(grid.topAt(6) == 130 && grid.lineAt(6) == 2, "a line is as tall as its tallest cell")

    // A new width binds the cells again in place.
    val r = list(100)
    val made = r.made
    r.rowHeight = { 25 }
    r.model.clearHeights()
    r.relayout(Relayout.REBIND)
    check(r.made > made && r.items().size == 20 && r.consistent(), "rows bound again at a new height fill the view")

    // A snapping list rests with the line nearest where a fling would stop
    // at the place asked for, or on the next line for a fling that would go
    // back.
    val sn = list(1000) { 44 }
    check(sn.snapLine(0, 44 * 24 + 10, 0, Place.TOP) == 24, "snaps to the nearest line's top")
    check(sn.snapLine(0, 900, 0, Place.CENTER) == 26, "snaps to the nearest line's centre")
    check(sn.snapLine(0, 900, 0, Place.BOTTOM) == 31, "snaps to the nearest line's bottom")
    check(sn.snapLine(0, 10, 1, Place.TOP) == 1, "a fling down the content goes on to the next line")
    sn.scrollBy(44 * 24)
    check(sn.snapLine(sn.offset(), sn.offset() - 6, -1, Place.TOP) == 23, "a fling up the content goes back a line")
    check(sn.snapLine(sn.offset(), 1_000_000, 0, Place.TOP) == 999, "a fling past the end snaps to the last line")

    if (failures > 0) kotlin.system.exitProcess(1)
    println("ok   list layout")
}
