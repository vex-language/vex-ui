package org.vexlang.ui

// The kinds of a listUpdate change, as vxui.h numbers them.
internal object ListChange {
    const val SECTIONS = 1
    const val COUNT = 2
    const val REMOVE = 3
    const val INSERT = 4
    const val MOVE = 5
}

// The data of a list as the core sent it: its sections and item counts,
// the lines its items fill in rows or a grid, the height in pixels of each
// item bound so far and an estimate for the rest. Items are numbered across
// sections, each section starting a new line. Free of Android types, so it
// is tested on the JVM.
internal class ListModel(private val defaultHeight: Int) {
    var sections = 0
        private set
    var columns = 1
        private set
    // The first item and the first line of each section, and the totals at
    // [sections].
    private var starts = IntArray(2)
    private var lineStarts = IntArray(2)
    // The height of each item, -1 until bound, and its reuse group, 0 until
    // known.
    private var heights = IntArray(0)
    private var groups = IntArray(0)
    // The height of each line, the tallest of its items bound so far, or -1.
    private var lineHeights = IntArray(0)
    // Fenwick trees over the lines: the known heights and how many are known.
    private var lineSums = LongArray(1)
    private var lineKnown = IntArray(1)
    private var knownSum = 0L
    private var knownLines = 0
    // Running sums of the bound heights, per reuse group and in all.
    private var groupSums = LongArray(8)
    private var groupCounts = IntArray(8)
    private var allSum = 0L
    private var allCount = 0

    val count: Int get() = starts[sections]
    val lines: Int get() = lineStarts[sections]

    // Replaces the data with sections of [sectionCounts]; every height is
    // unknown again.
    fun reset(sectionCounts: IntArray) {
        sections = sectionCounts.size
        starts = IntArray(sections + 1)
        for (s in 0 until sections) starts[s + 1] = starts[s] + maxOf(0, sectionCounts[s])
        heights = IntArray(count) { -1 }
        groups = IntArray(count)
        relines()
    }

    // Lays the items out [n] to a line.
    fun setColumns(n: Int) {
        val c = maxOf(1, n)
        if (c == columns) return
        columns = c
        relines()
    }

    // Forgets every height, as after the cells' width changed.
    fun clearHeights() {
        heights.fill(-1)
        groupSums.fill(0)
        groupCounts.fill(0)
        allSum = 0
        allCount = 0
        relines()
    }

    private fun relines() {
        lineStarts = IntArray(sections + 1)
        for (s in 0 until sections) {
            val n = starts[s + 1] - starts[s]
            lineStarts[s + 1] = lineStarts[s] + (n + columns - 1) / columns
        }
        lineHeights = IntArray(lines)
        for (l in 0 until lines) lineHeights[l] = tallest(l)
        lineSums = LongArray(lines + 1)
        lineKnown = IntArray(lines + 1)
        knownSum = 0
        knownLines = 0
        for (l in 0 until lines) {
            if (lineHeights[l] < 0) continue
            knownSum += lineHeights[l]
            knownLines++
            var i = l + 1
            while (i <= lines) {
                lineSums[i] += lineHeights[l].toLong()
                lineKnown[i]++
                i += i and -i
            }
        }
    }

    // Returns the section of the item [pos].
    fun sectionOf(pos: Int): Int = search(starts, pos)

    // Returns the section of the line [line].
    fun sectionOfLine(line: Int): Int = search(lineStarts, line)

    // Returns the last section whose start in [a] is at or before [x]; empty
    // sections share their start with the next one.
    private fun search(a: IntArray, x: Int): Int {
        var lo = 0
        var hi = sections - 1
        while (lo < hi) {
            val mid = (lo + hi + 1) ushr 1
            if (a[mid] <= x) lo = mid else hi = mid - 1
        }
        return lo
    }

    // Returns the index of the item [pos] in its section.
    fun itemOf(pos: Int): Int = pos - starts[sectionOf(pos)]

    // Returns the item [item] of [section] numbered across sections, or -1.
    fun position(section: Int, item: Int): Int {
        if (section < 0 || section >= sections || item < 0 || item >= starts[section + 1] - starts[section]) return -1
        return starts[section] + item
    }

    fun lineOf(pos: Int): Int {
        val s = sectionOf(pos)
        return lineStarts[s] + (pos - starts[s]) / columns
    }

    fun columnOf(pos: Int): Int = (pos - starts[sectionOf(pos)]) % columns

    // Returns the first item of the line [line].
    fun firstOfLine(line: Int): Int {
        val s = sectionOfLine(line)
        return starts[s] + (line - lineStarts[s]) * columns
    }

    // Returns the number of items on the line [line].
    fun itemsOnLine(line: Int): Int {
        val s = sectionOfLine(line)
        val first = starts[s] + (line - lineStarts[s]) * columns
        return minOf(columns, starts[s + 1] - first)
    }

    // Returns whether [line] is the last line of its section.
    fun endsSection(line: Int): Boolean = line + 1 == lineStarts[sectionOfLine(line) + 1]

    // Returns whether [line] is the first line of its section.
    fun startsSection(line: Int): Boolean = line == lineStarts[sectionOfLine(line)]

    // Returns the height of the item [pos], or -1 while unknown.
    fun heightOf(pos: Int): Int = heights[pos]

    fun groupOf(pos: Int): Int = groups[pos]

    // Records the height [h] of the item [pos] of the reuse group [group].
    fun noteHeight(pos: Int, h: Int, group: Int) {
        if (group > 0) {
            if (group >= groupSums.size) {
                val n = maxOf(group + 1, groupSums.size * 2)
                groupSums = groupSums.copyOf(n)
                groupCounts = groupCounts.copyOf(n)
            }
            groups[pos] = group
        }
        val g = groups[pos]
        val old = heights[pos]
        heights[pos] = h
        if (old < 0) {
            allSum += h
            allCount++
            if (g > 0) {
                groupSums[g] += h.toLong()
                groupCounts[g]++
            }
        } else {
            allSum += h - old
            if (g > 0 && groupCounts[g] > 0) groupSums[g] += (h - old).toLong()
        }
        val l = lineOf(pos)
        val t = tallest(l)
        val was = lineHeights[l]
        if (t == was) return
        lineHeights[l] = t
        val dk = (if (t >= 0) 1 else 0) - (if (was >= 0) 1 else 0)
        val ds = (if (t >= 0) t else 0) - (if (was >= 0) was else 0)
        knownSum += ds
        knownLines += dk
        var i = l + 1
        while (i <= lines) {
            lineSums[i] += ds.toLong()
            lineKnown[i] += dk
            i += i and -i
        }
    }

    private fun tallest(line: Int): Int {
        val first = firstOfLine(line)
        var t = -1
        for (p in first until first + itemsOnLine(line)) t = maxOf(t, heights[p])
        return t
    }

    // Returns the estimated height of the item [pos]: the average of its
    // reuse group, else of every item bound, else the default.
    fun estimate(pos: Int): Int {
        val g = groups[pos]
        if (g > 0 && groupCounts[g] > 0) return (groupSums[g] / groupCounts[g]).toInt()
        if (allCount > 0) return (allSum / allCount).toInt()
        return defaultHeight
    }

    // Returns the height of [line], estimated while none of its items is
    // bound.
    fun lineHeight(line: Int): Int {
        if (lineHeights[line] >= 0) return lineHeights[line]
        val first = firstOfLine(line)
        var t = 0
        for (p in first until first + itemsOnLine(line)) t = maxOf(t, estimate(p))
        return t
    }

    // The height of a line no item of which is bound yet.
    private fun unknownLine(): Long = when {
        knownLines > 0 -> knownSum / knownLines
        allCount > 0 -> allSum / allCount
        else -> defaultHeight.toLong()
    }

    // Returns the height of the lines before [line], known or estimated.
    fun offsetOfLine(line: Int): Long {
        var sum = 0L
        var known = 0
        var i = line.coerceIn(0, lines)
        val n = i
        while (i > 0) {
            sum += lineSums[i]
            known += lineKnown[i]
            i -= i and -i
        }
        return sum + (n - known) * unknownLine()
    }

    // Returns the height of every line, known or estimated.
    fun totalHeight(): Long = offsetOfLine(lines)

    // Applies the [n] changes at [at] in [changes], four numbers each as
    // vxui_list_change lays them out. Returns the new number of each item
    // before the batch, -1 for one removed, or null when the batch replaced
    // the data.
    fun apply(changes: IntArray, at: Int, n: Int): IntArray? {
        if (n > 0 && changes[at] == ListChange.SECTIONS) {
            val c = IntArray(maxOf(0, changes[at + 2]))
            for (k in 1 until n) {
                val e = at + 4 * k
                if (changes[e] == ListChange.COUNT && changes[e + 1] in c.indices) c[changes[e + 1]] = changes[e + 2]
            }
            reset(c)
            return null
        }
        val oldCount = count
        val map = IntArray(oldCount) { -1 }
        val newCounts = IntArray(sections)
        val orders = arrayOfNulls<IntArray>(sections)
        val removed = IntArray(n)
        val inserted = IntArray(n)
        val from = IntArray(n)
        val to = IntArray(n)
        for (s in 0 until sections) {
            val size = starts[s + 1] - starts[s]
            var nr = 0
            var ni = 0
            var nm = 0
            var reload = -1
            for (k in 0 until n) {
                val e = at + 4 * k
                if (changes[e + 1] != s) continue
                when (changes[e]) {
                    ListChange.COUNT -> reload = changes[e + 2]
                    ListChange.REMOVE -> removed[nr++] = changes[e + 2]
                    ListChange.INSERT -> inserted[ni++] = changes[e + 2]
                    ListChange.MOVE -> {
                        from[nm] = changes[e + 2]
                        to[nm++] = changes[e + 3]
                    }
                }
            }
            val order = if (reload >= 0) IntArray(reload) { -1 } else order(size, removed, nr, inserted, ni, from, to, nm)
            orders[s] = order
            newCounts[s] = order.size
        }
        val newStarts = IntArray(sections + 1)
        for (s in 0 until sections) newStarts[s + 1] = newStarts[s] + newCounts[s]
        val newHeights = IntArray(newStarts[sections]) { -1 }
        val newGroups = IntArray(newStarts[sections])
        for (s in 0 until sections) {
            val order = orders[s]!!
            for (j in order.indices) {
                val old = order[j]
                if (old < 0) continue
                val p = starts[s] + old
                val q = newStarts[s] + j
                map[p] = q
                newHeights[q] = heights[p]
                newGroups[q] = groups[p]
            }
        }
        starts = newStarts
        heights = newHeights
        groups = newGroups
        relines()
        return map
    }

    companion object {
        // Returns, for each item of a section after a batch, its index
        // before it, or -1 for an inserted one. Removes and the sources of
        // moves name old indexes; inserts and the targets of moves new ones.
        fun order(
            oldCount: Int,
            removed: IntArray, nRemoved: Int,
            inserted: IntArray, nInserted: Int,
            from: IntArray, to: IntArray, nMoved: Int,
        ): IntArray {
            val gone = BooleanArray(oldCount)
            for (k in 0 until nRemoved) gone[removed[k]] = true
            for (k in 0 until nMoved) gone[from[k]] = true
            var kept = 0
            for (g in gone) if (!g) kept++
            val out = IntArray(kept + nInserted + nMoved) { -2 }
            for (k in 0 until nInserted) out[inserted[k]] = -1
            for (k in 0 until nMoved) out[to[k]] = from[k]
            var next = 0
            for (j in out.indices) {
                if (out[j] != -2) continue
                while (next < oldCount && gone[next]) next++
                out[j] = next++
            }
            return out
        }
    }
}
