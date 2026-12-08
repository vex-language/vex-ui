package org.vexlang.ui

import kotlin.math.abs

// How a list lays out its cells again.
internal object Relayout {
    // Cells keep the items they show.
    const val KEEP = 0
    // Cells keep their items and are bound again, at a new width.
    const val REBIND = 1
    // Every cell is recycled and the items bound afresh, after new data.
    const val RELOAD = 2
}

// Where a scroll to an item places it in the visible area, as the flags of
// a scrollToItem command number it.
internal object Place {
    const val TOP = 0
    const val CENTER = 2
    const val BOTTOM = 4
}

// The cells a list shows, laid out by anchor: the first line on screen and
// its top. Scrolling moves the cells it shows and binds lines entering at
// an edge; a full layout from the anchor happens only for new data, a new
// size or a row whose height changed, so content never jumps when heights
// above it differ from their estimates. Positions are in pixels from the
// top of the list's view; [C] is the cell type, which this class knows
// only through the hooks. Free of Android types, so it is tested on the
// JVM.
internal abstract class ListLayout<C : Any>(val model: ListModel) {
    // The height of the view and the space kept clear above the first line
    // and below the last at rest.
    var viewport = 0
    var padTop = 0
    var padBottom = 0
    var anchorLine = 0
    var anchorTop = 0

    // The cells shown, in item order, a line's cells next to each other.
    private var cells = arrayOfNulls<Any>(32)
    private var items = IntArray(32)
    private var lineOfCell = IntArray(32)
    private var tops = IntArray(32)
    private var heights = IntArray(32)
    var shown = 0
        private set

    // The cells of the last layout not placed again yet.
    private var scrap = arrayOfNulls<Any>(32)
    private var scrapItems = IntArray(32)
    private var scrapCount = 0
    private var mode = Relayout.KEEP

    // A line's cells while it is placed at the start.
    private var lineCells = arrayOfNulls<Any>(4)
    private var lineHeights = IntArray(4)

    // Returns a cell bound to the item [pos], or null when none can be.
    protected abstract fun obtain(pos: Int): C?

    // Binds [cell] to the item [pos] it shows again, at the current width.
    protected abstract fun rebind(cell: C, pos: Int)

    // Returns the height of the row [cell] shows.
    protected abstract fun heightOf(cell: C): Int

    // Gives back [cell], which no longer shows an item on screen.
    protected abstract fun recycle(cell: C)

    // Gives back [cell], whose item a batch removed.
    protected open fun removed(cell: C) = recycle(cell)

    // Places [cell], showing [pos], with its top at [top].
    protected abstract fun place(cell: C, pos: Int, top: Int, height: Int)

    // Moves [cell] down by [dy].
    protected abstract fun moveBy(cell: C, dy: Int)

    // Called once the shown cells moved down by [dy].
    protected open fun moved(dy: Int) {}

    @Suppress("UNCHECKED_CAST")
    fun cell(i: Int): C = cells[i] as C

    fun itemAt(i: Int): Int = items[i]

    fun lineAt(i: Int): Int = lineOfCell[i]

    fun topAt(i: Int): Int = tops[i]

    fun heightAt(i: Int): Int = heights[i]

    val firstLine: Int get() = if (shown == 0) -1 else lineOfCell[0]
    val lastLine: Int get() = if (shown == 0) -1 else lineOfCell[shown - 1]
    val firstTop: Int get() = if (shown == 0) 0 else tops[0]

    // Returns the bottom of the line whose cells end at [end] - 1.
    private fun bottomBefore(end: Int): Int {
        val line = lineOfCell[end - 1]
        var b = Int.MIN_VALUE
        var i = end - 1
        while (i >= 0 && lineOfCell[i] == line) {
            b = maxOf(b, tops[i] + heights[i])
            i--
        }
        return b
    }

    val lastBottom: Int get() = if (shown == 0) 0 else bottomBefore(shown)

    // Returns the index of the shown cell of [pos], or -1.
    fun indexOf(pos: Int): Int {
        for (i in 0 until shown) if (items[i] == pos) return i
        return -1
    }

    // Returns the index of the shown [cell], or -1.
    fun indexOfCell(cell: C): Int {
        for (i in 0 until shown) if (cells[i] === cell) return i
        return -1
    }

    private fun room(n: Int) {
        if (n <= cells.size) return
        val size = maxOf(n, cells.size * 2)
        cells = cells.copyOf(size)
        items = items.copyOf(size)
        lineOfCell = lineOfCell.copyOf(size)
        tops = tops.copyOf(size)
        heights = heights.copyOf(size)
    }

    // Returns a cell for [pos]: the one of the last layout that showed it,
    // else a new binding.
    private fun take(pos: Int): C? {
        if (mode != Relayout.RELOAD) {
            for (k in 0 until scrapCount) {
                if (scrapItems[k] != pos) continue
                @Suppress("UNCHECKED_CAST")
                val c = scrap[k] as C
                scrapCount--
                scrap[k] = scrap[scrapCount]
                scrapItems[k] = scrapItems[scrapCount]
                scrap[scrapCount] = null
                if (mode == Relayout.REBIND) rebind(c, pos)
                return c
            }
        }
        return obtain(pos)
    }

    // Adds the line [line] below the shown cells, its top at [top]; returns
    // false when a cell couldn't be bound.
    private fun addBelow(line: Int, top: Int): Boolean {
        val first = model.firstOfLine(line)
        val n = model.itemsOnLine(line)
        room(shown + n)
        for (k in 0 until n) {
            val c = take(first + k) ?: return false
            val i = shown++
            cells[i] = c
            items[i] = first + k
            lineOfCell[i] = line
            tops[i] = top
            heights[i] = heightOf(c)
            place(c, first + k, top, heights[i])
        }
        return true
    }

    // Adds the line [line] above the shown cells, its bottom at [bottom].
    private fun addAbove(line: Int, bottom: Int): Boolean {
        val first = model.firstOfLine(line)
        val n = model.itemsOnLine(line)
        if (lineCells.size < n) {
            lineCells = arrayOfNulls(n)
            lineHeights = IntArray(n)
        }
        var tall = 0
        for (k in 0 until n) {
            val c = take(first + k)
            if (c == null) {
                for (j in 0 until k) {
                    @Suppress("UNCHECKED_CAST")
                    recycle(lineCells[j] as C)
                    lineCells[j] = null
                }
                return false
            }
            lineCells[k] = c
            lineHeights[k] = heightOf(c)
            tall = maxOf(tall, lineHeights[k])
        }
        val top = bottom - tall
        room(shown + n)
        System.arraycopy(cells, 0, cells, n, shown)
        System.arraycopy(items, 0, items, n, shown)
        System.arraycopy(lineOfCell, 0, lineOfCell, n, shown)
        System.arraycopy(tops, 0, tops, n, shown)
        System.arraycopy(heights, 0, heights, n, shown)
        shown += n
        for (k in 0 until n) {
            @Suppress("UNCHECKED_CAST")
            val c = lineCells[k] as C
            lineCells[k] = null
            cells[k] = c
            items[k] = first + k
            lineOfCell[k] = line
            tops[k] = top
            heights[k] = lineHeights[k]
            place(c, first + k, top, heights[k])
        }
        return true
    }

    // Binds lines below the shown ones until they reach [limit].
    private fun fillDown(limit: Int) {
        while (shown > 0 && lastLine < model.lines - 1) {
            val b = lastBottom
            if (b >= limit || !addBelow(lastLine + 1, b)) return
        }
    }

    // Binds lines above the shown ones until they reach [limit].
    private fun fillUp(limit: Int) {
        while (shown > 0 && firstLine > 0) {
            val t = tops[0]
            if (t <= limit || !addAbove(firstLine - 1, t)) return
        }
    }

    // Moves the shown cells down by [dy].
    private fun offsetAll(dy: Int) {
        if (dy == 0) return
        for (i in 0 until shown) {
            tops[i] += dy
            moveBy(cell(i), dy)
        }
        moved(dy)
    }

    // Removes the first [n] shown cells.
    private fun dropFirst(n: Int) {
        for (i in 0 until n) {
            recycle(cell(i))
        }
        System.arraycopy(cells, n, cells, 0, shown - n)
        System.arraycopy(items, n, items, 0, shown - n)
        System.arraycopy(lineOfCell, n, lineOfCell, 0, shown - n)
        System.arraycopy(tops, n, tops, 0, shown - n)
        System.arraycopy(heights, n, heights, 0, shown - n)
        for (i in shown - n until shown) cells[i] = null
        shown -= n
    }

    // Recycles the lines wholly outside the view, keeping one at least.
    private fun trim() {
        while (shown > 0) {
            val line = lineOfCell[0]
            var end = 1
            while (end < shown && lineOfCell[end] == line) end++
            if (end == shown || bottomBefore(end) > 0) break
            dropFirst(end)
        }
        while (shown > 0) {
            val line = lineOfCell[shown - 1]
            var start = shown - 1
            while (start > 0 && lineOfCell[start - 1] == line) start--
            if (start == 0 || tops[start] < viewport) break
            for (i in start until shown) {
                recycle(cell(i))
                cells[i] = null
            }
            shown = start
        }
    }

    // Keeps the first line on screen as the anchor.
    private fun updateAnchor() {
        if (shown == 0) return
        var i = 0
        while (i < shown) {
            var end = i + 1
            while (end < shown && lineOfCell[end] == lineOfCell[i]) end++
            if (bottomBefore(end) > 0 || end == shown) {
                anchorLine = lineOfCell[i]
                anchorTop = tops[i]
                return
            }
            i = end
        }
    }

    // Moves the content back within its range: the first line no lower
    // than the top inset, the last no higher than the bottom one unless
    // the content is shorter than the view.
    private fun clamp() {
        repeat(4) {
            if (shown == 0) return
            var shift = 0
            if (firstLine == 0 && tops[0] > padTop) {
                shift = padTop - tops[0]
            } else if (lastLine == model.lines - 1 && lastBottom < viewport - padBottom) {
                shift = viewport - padBottom - lastBottom
                if (firstLine == 0) shift = minOf(shift, padTop - tops[0])
            }
            if (shift == 0) return
            offsetAll(shift)
            fillDown(viewport)
            fillUp(0)
        }
    }

    // Lays the cells out from the anchor; [how] is a [Relayout] value.
    fun relayout(how: Int) {
        mode = how
        if (scrap.size < shown) {
            scrap = arrayOfNulls(cells.size)
            scrapItems = IntArray(cells.size)
        }
        for (i in 0 until shown) {
            scrap[i] = cells[i]
            scrapItems[i] = items[i]
            cells[i] = null
        }
        scrapCount = shown
        shown = 0
        if (how == Relayout.RELOAD) recycleScrap()
        if (model.lines > 0 && viewport > 0) {
            anchorLine = anchorLine.coerceIn(0, model.lines - 1)
            if (addBelow(anchorLine, anchorTop)) {
                fillDown(viewport)
                fillUp(0)
                clamp()
            }
        }
        mode = Relayout.KEEP
        recycleScrap()
        trim()
        updateAnchor()
    }

    private fun recycleScrap() {
        for (k in 0 until scrapCount) {
            @Suppress("UNCHECKED_CAST")
            recycle(scrap[k] as C)
            scrap[k] = null
        }
        scrapCount = 0
    }

    // Scrolls the content up by [dy], or down for a negative one, binding
    // lines that come into view; returns the distance scrolled, less than
    // asked at either end.
    fun scrollBy(dy: Int): Int {
        if (shown == 0 || dy == 0) return 0
        var d: Int
        if (dy > 0) {
            fillDown(viewport + dy)
            d = dy
            if (lastLine == model.lines - 1) d = minOf(dy, maxOf(0, lastBottom - (viewport - padBottom)))
        } else {
            fillUp(dy)
            d = dy
            if (firstLine == 0) d = maxOf(dy, -maxOf(0, padTop - tops[0]))
        }
        offsetAll(-d)
        trim()
        updateAnchor()
        return d
    }

    // Takes the height [h] of the shown cell [cell]; the next layout moves
    // the lines below it.
    fun resized(cell: C, h: Int) {
        val i = indexOfCell(cell)
        if (i >= 0) heights[i] = h
    }

    // Applies a batch of changes the model already took, given the new
    // number of each item before it ([map]) or null for new data: cells of
    // removed items go, the others follow their items, and the anchor stays
    // on the first item on screen that is still there.
    fun changed(map: IntArray?) {
        if (map == null) {
            relayout(Relayout.RELOAD)
            return
        }
        var anchor = -1
        var anchorAt = anchorTop
        for (i in 0 until shown) {
            val q = map[items[i]]
            if (q >= 0 && tops[i] + heights[i] > 0) {
                anchor = q
                anchorAt = tops[i]
                break
            }
        }
        if (anchor < 0 && shown > 0) {
            var p = items[0]
            while (p < map.size && map[p] < 0) p++
            anchor = if (p < map.size) map[p] else model.count - 1
        }
        var kept = 0
        for (i in 0 until shown) {
            val c = cell(i)
            val q = map[items[i]]
            if (q < 0) {
                removed(c)
                continue
            }
            cells[kept] = c
            items[kept] = q
            tops[kept] = tops[i]
            heights[kept] = heights[i]
            kept++
        }
        for (i in kept until shown) cells[i] = null
        shown = kept
        // Moves can reorder the cells.
        for (i in 1 until shown) {
            var j = i
            while (j > 0 && items[j - 1] > items[j]) {
                swap(j - 1, j)
                j--
            }
        }
        for (i in 0 until shown) lineOfCell[i] = model.lineOf(items[i])
        if (anchor >= 0 && model.count > 0) {
            anchorLine = model.lineOf(anchor.coerceIn(0, model.count - 1))
            anchorTop = anchorAt
        }
        relayout(Relayout.KEEP)
    }

    private fun swap(a: Int, b: Int) {
        val c = cells[a]
        cells[a] = cells[b]
        cells[b] = c
        val p = items[a]
        items[a] = items[b]
        items[b] = p
        val t = tops[a]
        tops[a] = tops[b]
        tops[b] = t
        val h = heights[a]
        heights[a] = heights[b]
        heights[b] = h
    }

    // Shows the line [line] where [place], a [Place] value, says, or as near
    // as the range allows, laying out as [how] says.
    fun jumpTo(line: Int, place: Int = Place.TOP, how: Int = Relayout.KEEP) {
        anchorLine = line
        anchorTop = padTop
        relayout(how)
        // Bound now, the line has its own height.
        if (place != Place.TOP) scrollBy(distanceTo(line, place).toInt())
    }

    // Returns the distance to scroll to bring [line] where [place] says
    // between the insets: exact when it is shown, else from the estimates.
    fun distanceTo(line: Int, place: Int = Place.TOP): Long {
        var top = Long.MIN_VALUE
        var height = 0
        for (i in 0 until shown) {
            if (lineOfCell[i] != line) continue
            top = tops[i].toLong()
            height = maxOf(height, heights[i])
        }
        if (top == Long.MIN_VALUE) {
            top = model.offsetOfLine(line) - offset() + padTop
            height = model.lineHeight(line)
        }
        val free = viewport - padTop - padBottom - height
        return top - padTop - when (place) {
            Place.CENTER -> free / 2
            Place.BOTTOM -> free
            else -> 0
        }
    }

    // Returns the offset at which [line] sits where [place] says: exact
    // when it is shown, else from the estimates.
    fun alignedOffset(line: Int, place: Int): Long = offset() + distanceTo(line, place)

    // Returns the line a list snapping by [place] rests with, for content
    // released from the offset [current] that would stop at [natural],
    // moving down the content for a positive [direction] and up for a
    // negative one: the line nearest to [natural], or the next one on when
    // that would go back; -1 for no lines.
    fun snapLine(current: Long, natural: Long, direction: Int, place: Int): Int {
        val n = model.lines
        if (n == 0) return -1
        val visible = (viewport - padTop - padBottom).toLong()
        val point = natural + when (place) {
            Place.CENTER -> visible / 2
            Place.BOTTOM -> visible
            else -> 0
        }
        // The line holding [point], by the estimates.
        var lo = 0
        var hi = n - 1
        while (lo < hi) {
            val mid = (lo + hi + 1) / 2
            if (model.offsetOfLine(mid) <= point) lo = mid else hi = mid - 1
        }
        var best = lo
        for (k in maxOf(0, lo - 1)..minOf(n - 1, lo + 1)) {
            if (abs(alignedOffset(k, place) - natural) < abs(alignedOffset(best, place) - natural)) best = k
        }
        if (direction > 0) {
            while (best < n - 1 && alignedOffset(best, place) <= current) best++
        } else if (direction < 0) {
            while (best > 0 && alignedOffset(best, place) >= current) best--
        }
        return best
    }

    // Returns how far the content is scrolled from its place at rest, from
    // the estimates above the anchor.
    fun offset(): Long = model.offsetOfLine(anchorLine) - (anchorTop - padTop)

    // Returns the height of the content and its insets, from the estimates.
    fun range(): Long = model.totalHeight() + padTop + padBottom

    // Returns whether the content can scroll up ([direction] > 0) or down.
    fun canScroll(direction: Int): Boolean {
        if (shown == 0) return false
        return if (direction > 0) {
            lastLine < model.lines - 1 || lastBottom > viewport - padBottom
        } else {
            firstLine > 0 || tops[0] < padTop
        }
    }

    // Recycles every cell shown.
    fun clear() {
        for (i in 0 until shown) {
            recycle(cell(i))
            cells[i] = null
        }
        shown = 0
    }
}
