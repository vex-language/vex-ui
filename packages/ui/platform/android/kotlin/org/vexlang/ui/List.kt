package org.vexlang.ui

import android.animation.ValueAnimator
import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Canvas
import android.graphics.Paint
import android.os.Build
import android.os.Bundle
import android.view.Choreographer
import android.view.MotionEvent
import android.view.SurfaceControl
import android.view.VelocityTracker
import android.view.View
import android.view.ViewConfiguration
import android.view.accessibility.AccessibilityEvent
import android.view.accessibility.AccessibilityNodeInfo
import android.view.animation.AnimationUtils
import android.widget.EdgeEffect
import android.widget.OverScroller
import kotlin.math.abs

// The height of a row no row has been bound to estimate, in dp.
private const val ESTIMATE_DP = 44.0
// How long batch updates animate, before the system's duration scale.
private const val CHANGE_MILLIS = 250L
// How long a scroll to an item animates.
private const val SCROLL_MILLIS = 300
// How many view heights a scroll to an item animates at most; a longer one
// jumps to that distance first.
private const val SCROLL_SCREENS = 3
// The leading inset of separators, and the margins and corner radius of the
// cards of inset and grouped lists, in dp.
private const val SEPARATOR_INSET_DP = 16.0
private const val CARD_MARGIN_DP = 16.0
private const val CARD_RADIUS_DP = 10.0
// Cells bound ahead of a scroll, at most.
private const val SPARES = 8
// Binds the idle-time prefetch makes in a frame, at most.
private const val PREFETCH_PER_FRAME = 2
// The kinds of list work waiting for the list's own.
private const val WAIT_UPDATE = 1
private const val WAIT_SCROLL = 2

// The calls a list makes into the core for its cells, on the main thread,
// never while a patch buffer is applied.
internal interface ListCalls {
    // Returns the reuse group of the item [item] of [section] of [list].
    fun cellType(list: Int, section: Int, item: Int): Int

    // Binds [cell] to the item [item] of [section] laid out [width] dp
    // wide, the core naming a cell with no id first; returns the row's
    // height in dp, or a negative value when no cell was bound.
    fun bind(list: Int, cell: VexListCell, section: Int, item: Int, width: Double): Double

    // Tells the core [cell] left the screen; it keeps its views.
    fun unbind(list: Int, cell: VexListCell)
}

// The list the backend drives: the counts and batch updates the core sends,
// the bind and unbind calls into the core, scroll commands and its looks,
// with nothing of how it recycles cells, so another recycler can take its
// place.
internal interface NativeList {
    var calls: ListCalls

    // Applies a listUpdate batch of [count] changes, four numbers each from
    // [at] in [changes]; called only when no buffer is being applied.
    fun update(changes: IntArray, at: Int, count: Int)

    // Scrolls the item [item] of [section] to the top; called only when no
    // buffer is being applied.
    fun scrollToItem(section: Int, item: Int, flags: Int)

    // Takes the new [height] in dp of the row [cell] shows.
    fun rowHeight(cell: VexListCell, height: Double)

    fun setColumns(n: Int)
    fun setListStyle(style: Int)

    // Sets the insets around the content in dp: top, leading, bottom,
    // trailing.
    fun setInsets(top: Double, leading: Double, bottom: Double, trailing: Double)
    fun showIndicators(on: Boolean)
    fun setKeyboardDismiss(mode: Int)
    // Sets whether a drag scrolls the list; scroll commands still do.
    fun setScrollEnabled(on: Boolean)
    // Sets where the list comes to rest when a drag ends, a scrollSnap case.
    fun setSnap(mode: Int)

    // Takes the colours of the current appearance.
    fun restyle()

    // Adds every cell the list holds, on screen or not, to [out].
    fun cells(out: ArrayList<VexListCell>)

    // Forgets [cell], which the core destroyed.
    fun dropCell(cell: VexListCell)

    // Stops the list, which went.
    fun release()
}

// A cell of a list: the native views of the row the core last bound to it,
// at their frames, measured to the height the core gave.
internal class VexListCell(context: Context) : VexContainer(context) {
    var owner: NativeList? = null
    // The reuse group, whether the core has a row bound to it, the item
    // shown numbered across sections or -1, and its line and column.
    var group = 0
    var bound = false
    var item = -1
    var line = 0
    var column = 0
    // The height of the row and the width of the cell it was bound at, in
    // pixels.
    var rowHeight = 0
    var boundWidth = 0
    // The batch update that last saw the cell on screen, and its top then.
    var mark = 0
    var oldTop = 0
    var dead = false
    private var leave: Runnable? = null

    init {
        isScreenReaderFocusable = true
    }

    // Returns the action that recycles the cell once its removal from
    // [list] animated.
    fun leaveAction(list: VexListView): Runnable = leave ?: Runnable { list.finishLeaving(this) }.also { leave = it }

    override fun onInitializeAccessibilityNodeInfo(info: AccessibilityNodeInfo) {
        super.onInitializeAccessibilityNodeInfo(info)
        if (item < 0) return
        @Suppress("DEPRECATION")
        info.collectionItemInfo = AccessibilityNodeInfo.CollectionItemInfo.obtain(line, 1, column, 1, false)
    }
}

// The host's recycling list. Cells are laid out by anchor ([ListLayout]);
// scrolling moves them with no layout pass and binds only lines entering
// at an edge, from a pool per reuse group. Flings and overscroll are the
// platform's: OverScroller, VelocityTracker, ViewConfiguration, EdgeEffect
// and the view's nested scrolling. After a frame is handed to the render
// thread, the time left before the next one binds the next cells ahead of
// the scroll. A steady fling allocates nothing.
@SuppressLint("ViewConstructor")
internal class VexListView(context: Context) :
    android.view.ViewGroup(context, null, android.R.attr.scrollViewStyle), VexView, NativeList {
    override var vexId = 0
    override val state = ViewState()
    override var calls: ListCalls = Backend.lists

    private val density = resources.displayMetrics.density
    private val model = ListModel(Math.round(ESTIMATE_DP * density).toInt())
    private val rows = Rows()
    private var pools = arrayOfNulls<ArrayList<VexListCell>>(4)
    private val spares = arrayOfNulls<VexListCell>(SPARES)
    private var spareCount = 0
    // Cells whose items a batch removed, fading out.
    private val leaving = ArrayList<VexListCell>()
    private var released = false

    private var style = ListStyleCase.AUTOMATIC
    private var columns = 1
    private val insets = DoubleArray(4)
    private var dismiss = KeyboardDismissCase.NEVER
    // The width of a cell in dp, and the start of the content and its
    // width in pixels, for the current view width.
    private var cellWidth = 0.0
    private var startDp = 0.0
    private var laidOut = false
    // Whether the shown cells' lines are out of date until the next layout,
    // which scrolling waits for, and whether it binds every cell afresh.
    private var stale = false
    private var reload = false
    // A line to show at the top once the list is laid out.
    private var pendingLine = -1
    private var batch = 0
    private val scrollArgs = IntArray(3)
    // The depth of the list's own work, while which layout requests of its
    // cells are its own and list work reaching it waits, kept as a kind,
    // a count of numbers and the numbers each.
    private var work = 0
    private var wantsLayout = false
    private var waiting = IntArray(0)
    private var waitingSize = 0

    private val scroller = OverScroller(context)
    private var velocity: VelocityTracker? = null
    private val slop: Int
    private val minFling: Int
    private val maxFling: Int
    private var dragging = false
    private var pointer = -1
    private var lastY = 0
    private var nestedOffset = 0
    private val nestedConsumed = IntArray(2)
    private val nestedWindow = IntArray(2)
    private val topEdge = EdgeEffect(context)
    private val bottomEdge = EdgeEffect(context)
    // The scroller's position last applied, the line an animated scroll
    // goes to or -1, and when that scroll started and how long it takes.
    private var stepY = 0
    private var target = -1
    // Where the target or the line a first layout goes to is placed, a
    // [Place] value.
    private var targetPlace = Place.TOP
    // The scrollSnap case, and whether the scroll under way is a fling aimed
    // at its snap point.
    var snap = ScrollSnapCase.NONE
        private set
    // Whether a drag scrolls the list.
    var scrolls = true
        private set
    private var aimed = false
    private val aimer = FlingAim(context)
    // The offset last reported, and the reports posted.
    private var reported = 0L
    private var reportPosted = false
    private val report = Choreographer.FrameCallback {
        reportPosted = false
        send(Event.SCROLL, Phase.CHANGED)
    }
    private var restPosted = false
    private val rest = Runnable {
        restPosted = false
        // A scroll begun since reports its own end.
        if (!dragging && scroller.isFinished) send(Event.SCROLL_END, 0)
    }
    private var smoothStart = 0L
    private var smoothMillis = 0
    private var stepPosted = false
    private val step = Runnable { stepFrame() }
    // The frame time, in ms, of the last frame that moved the content, and
    // the latest pointer place of a drag, which the next frame applies.
    private var movedAt = -1L
    private var held = false
    private var heldY = 0
    private var heldX = 0f
    private val catchUp: Runnable = Runnable {
        if (!held) return@Runnable
        if (holdFrame()) {
            postOnAnimation(catchUp)
            return@Runnable
        }
        held = false
        moveTo(heldY, heldX)
    }

    // The direction of the last scroll, 1 up or -1 down, which the prefetch
    // binds ahead of, the average bind time per reuse group and in all, and
    // the display's frame interval.
    private var direction = 0
    private var bindNanos = LongArray(8)
    private var allBindNanos = 0L
    private var periodNanos = 0L
    private var prefetchPosted = false
    private val prefetchTask = Runnable {
        prefetchPosted = false
        working { prefetch() }
    }

    private val cardPaint = Paint(Paint.ANTI_ALIAS_FLAG)
    private val separatorPaint = Paint()
    private var groupedBackground = 0

    init {
        val vc = ViewConfiguration.get(context)
        slop = vc.scaledTouchSlop
        minFling = vc.scaledMinimumFlingVelocity
        maxFling = vc.scaledMaximumFlingVelocity
        setWillNotDraw(false)
        isVerticalFadingEdgeEnabled = false
        isVerticalScrollBarEnabled = true
        isNestedScrollingEnabled = true
        restyle()
    }

    // The anchor layout over this list's rows.
    private inner class Rows : ListLayout<VexListCell>(model) {
        override fun obtain(pos: Int): VexListCell? = take(pos)

        override fun rebind(cell: VexListCell, pos: Int) {
            bindCell(cell, pos, cell.group)
        }

        override fun heightOf(cell: VexListCell): Int = cell.rowHeight

        override fun recycle(cell: VexListCell) = recycleCell(cell)

        override fun removed(cell: VexListCell) {
            if (!animates() || cell.parent !== this@VexListView) {
                recycleCell(cell)
                return
            }
            cell.item = -1
            leaving.add(cell)
            cell.animate().alpha(0f).setDuration(CHANGE_MILLIS).withEndAction(cell.leaveAction(this@VexListView))
        }

        override fun place(cell: VexListCell, pos: Int, top: Int, height: Int) = placeCell(cell, pos, top, height)

        override fun moveBy(cell: VexListCell, dy: Int) = cell.offsetTopAndBottom(dy)

        override fun moved(dy: Int) {
            for (i in 0 until leaving.size) leaving[i].offsetTopAndBottom(dy)
        }
    }

    // Shows [cell], bound to [pos], at [top] in its column.
    private fun placeCell(cell: VexListCell, pos: Int, top: Int, height: Int) {
        if (cell.item != pos) {
            cell.item = pos
            cell.line = model.lineOf(pos)
            cell.column = model.columnOf(pos)
        }
        if (cell.parent == null) addViewInLayout(cell, -1, cell.layoutParams ?: generateDefaultLayoutParams(), true)
        val left = columnLeft(cell.column)
        val right = columnRight(cell.column)
        cell.measure(MeasureSpec.makeMeasureSpec(right - left, MeasureSpec.EXACTLY), MeasureSpec.makeMeasureSpec(height, MeasureSpec.EXACTLY))
        cell.layout(left, top, right, top + height)
    }

    private fun animates() = laidOut && Backend.scrollAnimations && ValueAnimator.areAnimatorsEnabled()

    // The left and right edges of column [c], mirrored right to left.
    private fun columnLeft(c: Int): Int {
        val col = if (layoutDirection == LAYOUT_DIRECTION_RTL) columns - 1 - c else c
        return Math.round((startDp + col * cellWidth) * density).toInt()
    }

    private fun columnRight(c: Int): Int {
        val col = if (layoutDirection == LAYOUT_DIRECTION_RTL) columns - 1 - c else c
        return Math.round((startDp + (col + 1) * cellWidth) * density).toInt()
    }

    private fun cardMargin(): Double = if (style == ListStyleCase.INSET) CARD_MARGIN_DP else 0.0

    private fun verticalMargin(): Double =
        if (style == ListStyleCase.INSET || style == ListStyleCase.GROUPED) CARD_MARGIN_DP else 0.0

    // Returns a cell bound to [pos] at the current width: a spare bound
    // ahead, else one from the pool of its reuse group or a new one.
    private fun take(pos: Int): VexListCell? {
        for (k in 0 until spareCount) {
            val c = spares[k]!!
            if (c.item != pos) continue
            spareCount--
            spares[k] = spares[spareCount]
            spares[spareCount] = null
            if (c.boundWidth == Math.round(cellWidth * density).toInt()) return c
            recycleCell(c)
            break
        }
        val g = calls.cellType(vexId, model.sectionOf(pos), model.itemOf(pos))
        val c = pooled(g) ?: VexListCell(context)
        if (bindCell(c, pos, g)) return c
        if (c.vexId != 0) pool(c)
        return null
    }

    private fun pooled(group: Int): VexListCell? {
        if (group >= pools.size) return null
        val p = pools[group] ?: return null
        return if (p.isEmpty()) null else p.removeAt(p.size - 1)
    }

    // Binds [cell] to [pos] and measures its row; returns false when the
    // core bound no cell.
    private fun bindCell(cell: VexListCell, pos: Int, group: Int): Boolean {
        cell.owner = this
        val start = System.nanoTime()
        val h = working { calls.bind(vexId, cell, model.sectionOf(pos), model.itemOf(pos), cellWidth) }
        if (h < 0 || cell.vexId == 0) return false
        noteBind(group, System.nanoTime() - start)
        cell.bound = true
        cell.group = group
        cell.item = pos
        cell.line = model.lineOf(pos)
        cell.column = model.columnOf(pos)
        cell.rowHeight = Math.round(h * density).toInt()
        cell.boundWidth = Math.round(cellWidth * density).toInt()
        model.noteHeight(pos, cell.rowHeight, group)
        return true
    }

    private fun noteBind(group: Int, nanos: Long) {
        if (group >= bindNanos.size) bindNanos = bindNanos.copyOf(maxOf(group + 1, bindNanos.size * 2))
        bindNanos[group] = if (bindNanos[group] == 0L) nanos else (bindNanos[group] * 7 + nanos) / 8
        allBindNanos = if (allBindNanos == 0L) nanos else (allBindNanos * 7 + nanos) / 8
    }

    // Takes [cell] off screen, tells the core and keeps it for its group.
    private fun recycleCell(cell: VexListCell) {
        if (cell.dead) return
        if (cell.parent === this) removeViewInLayout(cell)
        cell.animate().cancel()
        cell.translationY = 0f
        cell.alpha = 1f
        cell.mark = 0
        cell.item = -1
        if (cell.bound) {
            cell.bound = false
            calls.unbind(vexId, cell)
        }
        pool(cell)
    }

    private fun pool(cell: VexListCell) {
        val g = cell.group
        if (g >= pools.size) pools = pools.copyOf(maxOf(g + 1, pools.size * 2))
        val p = pools[g] ?: ArrayList<VexListCell>().also { pools[g] = it }
        p.add(cell)
    }

    // Recycles [cell] once its removal animated.
    fun finishLeaving(cell: VexListCell) {
        if (!leaving.remove(cell)) return
        working { recycleCell(cell) }
    }

    private fun dropSpares() = working {
        while (spareCount > 0) {
            spareCount--
            val c = spares[spareCount]!!
            spares[spareCount] = null
            recycleCell(c)
        }
    }

    override fun requestLayout() {
        if (work > 0) return
        super.requestLayout()
    }

    // Runs [block] as one piece of the list's own work.
    private inline fun <T> working(block: () -> T): T {
        work++
        try {
            return block()
        } finally {
            work--
            if (work == 0) {
                if (waitingSize > 0) runWaiting()
                if (wantsLayout) {
                    wantsLayout = false
                    super.requestLayout()
                }
            }
        }
    }

    // Keeps list work that reached the list during its own, as when a bind
    // applies a buffer that updates it.
    private fun wait(op: Int, data: IntArray, at: Int, n: Int) {
        if (waitingSize + n + 2 > waiting.size) waiting = waiting.copyOf(maxOf(waitingSize + n + 2, waiting.size * 2))
        waiting[waitingSize++] = op
        waiting[waitingSize++] = n
        System.arraycopy(data, at, waiting, waitingSize, n)
        waitingSize += n
    }

    private fun runWaiting() {
        val w = waiting.copyOf(waitingSize)
        waitingSize = 0
        var i = 0
        while (i < w.size) {
            val n = w[i + 1]
            if (w[i] == WAIT_UPDATE) update(w, i + 2, n / 4) else scrollToItem(w[i + 2], w[i + 3], w[i + 4])
            i += 2 + n
        }
    }

    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
        setMeasuredDimension(MeasureSpec.getSize(widthMeasureSpec), MeasureSpec.getSize(heightMeasureSpec))
    }

    override fun onLayout(changed: Boolean, l: Int, t: Int, r: Int, b: Int) {
        if (TestHost.holdsLists) {
            TestHost.held.add(this)
            return
        }
        Backend.drainLists()
        if (released) return
        working { layOut(r - l, b - t) }
    }

    private fun layOut(w: Int, h: Int) {
        val width = cellWidth
        geometry(w, h)
        var how = Relayout.KEEP
        if (reload) {
            reload = false
            how = Relayout.RELOAD
        } else if (laidOut && width != cellWidth) {
            dropSpares()
            model.clearHeights()
            how = Relayout.REBIND
        }
        laidOut = true
        stale = false
        if (pendingLine >= 0) {
            val line = pendingLine
            pendingLine = -1
            rows.jumpTo(line, targetPlace, how)
        } else {
            rows.relayout(how)
        }
        restIfMoved()
    }

    // Takes the size [w] by [h] in pixels with the insets, the style's
    // margins and the columns.
    private fun geometry(w: Int, h: Int) {
        val v = verticalMargin()
        val m = cardMargin()
        rows.viewport = h
        rows.padTop = Math.round((insets[0] + v) * density).toInt()
        rows.padBottom = Math.round((insets[2] + v) * density).toInt()
        val start = if (layoutDirection == LAYOUT_DIRECTION_RTL) insets[3] else insets[1]
        startDp = start + m
        val content = w / density - insets[1] - insets[3] - 2 * m
        cellWidth = maxOf(0.0, content / columns)
    }

    // Lays out again after a change of geometry or heights, from the
    // anchor, once the list's own work is done.
    private fun relayoutLater() {
        if (!laidOut) return
        if (work > 0) wantsLayout = true else requestLayout()
    }

    override fun update(changes: IntArray, at: Int, count: Int) {
        if (released) return
        if (work > 0) {
            wait(WAIT_UPDATE, changes, at, 4 * count)
            return
        }
        working { changeRows(changes, at, count) }
    }

    private fun changeRows(changes: IntArray, at: Int, count: Int) {
        dropSpares()
        batch++
        for (i in 0 until rows.shown) {
            val c = rows.cell(i)
            c.mark = batch
            c.oldTop = c.top
        }
        val first = if (target >= 0) model.firstOfLine(target) else -1
        val map = model.apply(changes, at, count)
        rows.changed(map)
        // An animated scroll follows its item, and stops when it went.
        if (first >= 0) {
            val p = map?.get(first) ?: -1
            if (p >= 0) target = model.lineOf(p) else stopScroll()
        }
        restIfMoved()
        if (map == null || !animates()) return
        for (i in 0 until rows.shown) {
            val c = rows.cell(i)
            if (c.mark == batch) {
                val dy = c.oldTop - c.top
                if (dy != 0) {
                    c.translationY = dy.toFloat()
                    c.animate().translationY(0f).setDuration(CHANGE_MILLIS)
                }
            } else {
                c.alpha = 0f
                c.animate().alpha(1f).setDuration(CHANGE_MILLIS)
            }
        }
    }

    override fun scrollToItem(section: Int, item: Int, flags: Int) {
        if (released) return
        if (work > 0) {
            scrollArgs[0] = section
            scrollArgs[1] = item
            scrollArgs[2] = flags
            wait(WAIT_SCROLL, scrollArgs, 0, 3)
            return
        }
        working { goTo(section, item, flags) }
    }

    private fun goTo(section: Int, item: Int, flags: Int) {
        val pos = model.position(section, item)
        if (pos < 0) return
        val line = model.lineOf(pos)
        val place = flags and (Place.CENTER or Place.BOTTOM)
        stopScroll()
        if (!laidOut) {
            pendingLine = line
            targetPlace = place
            return
        }
        if (flags and 1 == 0 || !Backend.scrollAnimations) {
            jump(line, place)
            rested()
            return
        }
        var d = rows.distanceTo(line, place)
        val most = SCROLL_SCREENS.toLong() * maxOf(1, height)
        if (abs(d) > most) {
            // Lands short of the item, then animates the last stretch.
            jump(line, place)
            rows.scrollBy((if (d > 0) -most else most).toInt())
            d = rows.distanceTo(line, place)
        }
        target = line
        targetPlace = place
        smoothBy(d.toInt(), SCROLL_MILLIS)
    }

    private fun jump(line: Int, place: Int) {
        dropSpares()
        working { rows.jumpTo(line, place) }
        scrolled()
    }

    override fun rowHeight(cell: VexListCell, height: Double) {
        val h = Math.round(height * density).toInt()
        if (cell.item < 0 || h == cell.rowHeight) return
        cell.rowHeight = h
        model.noteHeight(cell.item, h, 0)
        rows.resized(cell, h)
        relayoutLater()
    }

    override fun setColumns(n: Int) {
        val c = maxOf(1, n)
        if (c == columns) return
        val first = if (rows.shown > 0) rows.itemAt(0) else -1
        columns = c
        model.setColumns(c)
        dropSpares()
        if (first >= 0) rows.anchorLine = model.lineOf(first)
        // The cells' width changes, so the next layout binds them again.
        stale = true
        relayoutLater()
    }

    override fun setListStyle(style: Int) {
        if (style == this.style) return
        this.style = style
        restyle()
        relayoutLater()
    }

    override fun setInsets(top: Double, leading: Double, bottom: Double, trailing: Double) {
        insets[0] = top
        insets[1] = leading
        insets[2] = bottom
        insets[3] = trailing
        relayoutLater()
    }

    override fun showIndicators(on: Boolean) {
        isVerticalScrollBarEnabled = on
    }

    override fun setKeyboardDismiss(mode: Int) {
        dismiss = mode
    }

    override fun setSnap(mode: Int) {
        snap = mode
    }

    override fun setScrollEnabled(on: Boolean) {
        scrolls = on
        if (!on) endDrag()
    }

    override fun restyle() {
        cardPaint.color = Backend.semantic(SemanticColor.GROUPED_SURFACE)
        separatorPaint.color = Backend.semantic(SemanticColor.SEPARATOR)
        groupedBackground = Backend.semantic(SemanticColor.GROUPED_BACKGROUND)
        invalidate()
    }

    override fun cells(out: ArrayList<VexListCell>) {
        for (i in 0 until rows.shown) out.add(rows.cell(i))
        for (k in 0 until spareCount) out.add(spares[k]!!)
        out.addAll(leaving)
        for (p in pools) if (p != null) out.addAll(p)
    }

    override fun dropCell(cell: VexListCell) {
        cell.dead = true
        leaving.remove(cell)
        for (p in pools) p?.remove(cell)
        for (k in 0 until spareCount) {
            if (spares[k] !== cell) continue
            spareCount--
            spares[k] = spares[spareCount]
            spares[spareCount] = null
            break
        }
        if (rows.indexOfCell(cell) >= 0) {
            reload = true
            stale = true
            relayoutLater()
        }
    }

    override fun release() {
        released = true
        stopScroll()
        removeCallbacks(prefetchTask)
        prefetchPosted = false
        removeCallbacks(rest)
        if (reportPosted) Choreographer.getInstance().removeFrameCallback(report)
        for (c in leaving) c.animate().cancel()
    }

    // Scrolling.

    // Scrolls by [dy] pixels, up for a positive one; returns the distance
    // scrolled.
    private fun scroll(dy: Int): Int {
        if (dy == 0 || !laidOut || stale) return 0
        val d = if (dy > 0) 1 else -1
        if (d != direction) {
            dropSpares()
            direction = d
        }
        val done = working { rows.scrollBy(dy) }
        if (done != 0) scrolled()
        schedulePrefetch()
        return done
    }

    // Reports a change of the content's place: scroll bars, and screen
    // readers.
    private fun scrolled() {
        // Without posting an invalidation for the next frame, which this
        // frame's invalidation covers: posted, it draws a second frame on
        // the next vsync tick, putting every later frame a buffer behind.
        awakenScrollBars(ViewConfiguration.getScrollDefaultDelay(), false)
        onScrollChanged(0, 0, 0, 0)
        movedAt = AnimationUtils.currentAnimationTimeMillis()
        watchLatch()
        invalidate()
        if (!reportPosted && Events.live(this, Event.SCROLL)) {
            reportPosted = true
            Choreographer.getInstance().postFrameCallback(report)
        }
    }

    // Reports, once the list's own work is done, that it came to rest.
    private fun rested() {
        if (restPosted || released || !Backend.wants(vexId, Event.SCROLL_END)) return
        restPosted = true
        if (TestHost.running) TestHost.resting.add(this) else post(rest)
    }

    // Makes the report of [rested] now, for tests.
    fun reportRest() = rest.run()

    // Reports an offset that changed with no scroll, as when rows went.
    private fun restIfMoved() {
        if (!dragging && scroller.isFinished && rows.offset() != reported) rested()
    }

    private fun send(kind: Int, phase: Int) {
        if (released || !Events.live(this, kind)) return
        reported = rows.offset()
        Backend.apply(Native.event(vexId, kind, phase, 0, 0.0, 0.0, 0.0, offsetY, 0.0, 0, 0, 0, System.nanoTime(), -1))
    }

    // The offset from the content's place at rest, in dp.
    val offsetY: Double get() = rows.offset() / density.toDouble()

    // Scrolls to [y] as a user's drag does: the move, then the rest.
    fun drag(y: Double) {
        stopScroll()
        val d = Math.round(y * density) - rows.offset()
        if (scroll(d.toInt()) != 0) send(Event.SCROLL, Phase.CHANGED)
        send(Event.SCROLL_END, 0)
    }

    // Whether this frame should draw nothing: it shares a refresh with the
    // last moved frame, or a buffer waits in the queue to be drained.
    private fun holdFrame(): Boolean {
        if (sameRefresh()) return true
        if (!drain) return false
        drain = false
        drainedAt = movedAt
        // Counts as a moved frame for [sameRefresh], so the whole refresh
        // goes without a frame.
        movedAt = AnimationUtils.currentAnimationTimeMillis()
        return true
    }

    // Whether this frame shares its display refresh with the last frame
    // that moved the content. Some displays send an extra vsync tick 1-4
    // ms after another when they change rate; drawing on both queues a
    // second buffer for one refresh, and every later frame of the scroll
    // then shows a refresh late.
    private fun sameRefresh(): Boolean {
        if (movedAt < 0) return false
        val gap = AnimationUtils.currentAnimationTimeMillis() - movedAt
        return gap in 0 until nearRefresh
    }

    // A frame shown a refresh late leaves a buffer queued behind it, and
    // drawing every vsync keeps it there, so every later frame shows a
    // refresh late too. Each moved frame asks when the compositor took
    // its buffer; one taken over half a refresh past its deadline makes
    // the next vsync draw nothing, which empties the queue.
    private fun watchLatch() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.UPSIDE_DOWN_CAKE) return
        val root = rootSurfaceControl ?: return
        postVsync()
        val at = movedAt
        val t = SurfaceControl.Transaction()
        t.addTransactionCompletedListener(context.mainExecutor) { stats ->
            val deadline = deadlineOf(at)
            if (deadline != 0L && at > drainedAt) {
                val late = stats.latchTimeNanos - deadline
                if (late > interval / 2) drain = true
            }
        }
        if (!root.applyTransactionOnDraw(t)) t.close()
    }

    // A buffer waits in the queue, and the move that saw it.
    private var drain = false
    private var drainedAt = -1L
    // The deadlines of the last frames, in ns, by frame time in ms.
    private val deadlineAt = LongArray(8)
    private val deadlines = LongArray(8)
    private var deadlineNext = 0
    // The time between refreshes, in ns.
    private var interval = Long.MAX_VALUE
    private var vsyncPosted = false
    private val vsync by lazy {
        Choreographer.VsyncCallback { data ->
            vsyncPosted = false
            val ms = data.frameTimeNanos / 1_000_000
            deadlineAt[deadlineNext] = ms
            deadlines[deadlineNext] = data.preferredFrameTimeline.deadlineNanos
            deadlineNext = (deadlineNext + 1) % deadlines.size
            val lines = data.frameTimelines
            if (lines.size > 1) {
                interval = lines[1].expectedPresentationTimeNanos - lines[0].expectedPresentationTimeNanos
            }
            if (ms - movedAt < 100) postVsync()
        }
    }

    private fun postVsync() {
        if (vsyncPosted || Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return
        vsyncPosted = true
        Choreographer.getInstance().postVsyncCallback(vsync)
    }

    private fun deadlineOf(ms: Long): Long {
        for (k in deadlines.indices) if (deadlineAt[k] == ms) return deadlines[k]
        return 0
    }

    // Three quarters of the shortest refresh interval of the display, in ms.
    private val nearRefresh: Long by lazy {
        val hz = display?.supportedModes?.maxOfOrNull { it.refreshRate } ?: 60f
        maxOf(1L, (750f / hz).toLong())
    }

    private fun postStep() {
        if (stepPosted) return
        stepPosted = true
        // Through the view, so the window counts the scroll as an
        // animation and gives its frames an animation's deadline.
        postOnAnimation(step)
    }

    private fun stopScroll() {
        if (!scroller.isFinished) scroller.abortAnimation()
        target = -1
        aimed = false
        if (stepPosted) removeCallbacks(step)
        stepPosted = false
    }

    private fun fling(v: Int) {
        if (snap != ScrollSnapCase.NONE) {
            snapFling(v)
            return
        }
        stopScroll()
        stepY = 0
        scroller.fling(0, 0, 0, v, 0, 0, Int.MIN_VALUE / 2, Int.MAX_VALUE / 2)
        postStep()
    }

    // Flings content released at [v] so it decelerates onto the page or the
    // line it snaps to, as a free fling would.
    private fun snapFling(v: Int) {
        stopScroll()
        val current = rows.offset()
        val fast = Math.round(SNAP_FLING_DP * density).toInt()
        val d: Long
        if (snap == ScrollSnapCase.PAGING) {
            val most = rows.range() - height
            d = Snap.page(current, v, fast, height, most) - current
        } else {
            val place = when (snap) {
                ScrollSnapCase.CENTER -> Place.CENTER
                ScrollSnapCase.END -> Place.BOTTOM
                else -> Place.TOP
            }
            val direction = if (v > fast) 1 else if (v < -fast) -1 else 0
            val line = rows.snapLine(current, current + aimer.distance(v), direction, place)
            if (line < 0) {
                rested()
                return
            }
            target = line
            targetPlace = place
            d = rows.distanceTo(line, place)
        }
        if (d == 0L) {
            finishTarget()
            return
        }
        aimed = true
        stepY = 0
        scroller.fling(0, 0, 0, aimer.velocity(d.coerceIn(Int.MIN_VALUE / 2L, Int.MAX_VALUE / 2L).toInt()), 0, 0, Int.MIN_VALUE / 2, Int.MAX_VALUE / 2)
        postStep()
    }

    private fun smoothBy(dy: Int, millis: Int) {
        if (dy == 0) {
            finishTarget()
            return
        }
        stepY = 0
        smoothStart = AnimationUtils.currentAnimationTimeMillis()
        smoothMillis = millis
        scroller.startScroll(0, 0, 0, dy, millis)
        postStep()
    }

    // One frame of a fling or an animated scroll.
    private fun stepFrame() {
        stepPosted = false
        if (released) return
        if (!scroller.computeScrollOffset()) {
            finishTarget()
            return
        }
        // The distance carries to the frame after the pending layout.
        if (stale || holdFrame()) {
            postStep()
            return
        }
        val y = scroller.currY
        val dy = y - stepY
        stepY = y
        // The window picks the display's rate and the frames' deadlines
        // from the content's speed.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.VANILLA_ICE_CREAM) setFrameContentVelocity(abs(scroller.currVelocity))
        if (dy != 0) {
            val done = scroll(dy)
            if (done != dy) {
                if (target < 0 && overScrollMode != OVER_SCROLL_NEVER) {
                    val v = scroller.currVelocity.toInt()
                    (if (dy < 0) topEdge else bottomEdge).onAbsorb(v)
                    postInvalidateOnAnimation()
                }
                scroller.abortAnimation()
                finishTarget()
                return
            }
        }
        if (target >= 0) retarget()
        postStep()
    }

    // Aims an animated scroll at its item's exact place once it is shown.
    private fun retarget() {
        if (firstOfLine(target) < 0) return
        val exact = rows.distanceTo(target, targetPlace).toInt()
        val left = scroller.finalY - scroller.currY
        if (abs(exact - left) <= 1) return
        if (aimed) {
            // The line's own height differs from its estimate: aims again
            // from here.
            stepY = 0
            scroller.fling(0, 0, 0, aimer.velocity(exact), 0, 0, Int.MIN_VALUE / 2, Int.MAX_VALUE / 2)
            return
        }
        val passed = (AnimationUtils.currentAnimationTimeMillis() - smoothStart).toInt()
        val rest = maxOf(1, smoothMillis - passed)
        smoothStart = AnimationUtils.currentAnimationTimeMillis()
        smoothMillis = rest
        stepY = 0
        scroller.startScroll(0, 0, 0, exact, rest)
    }

    private fun firstOfLine(line: Int): Int {
        for (i in 0 until rows.shown) if (rows.lineAt(i) == line) return i
        return -1
    }

    // Ends a scroll: brings an animated one's item exactly to its place when
    // it ended short of it, and reports where the list rests.
    private fun finishTarget() {
        val line = target
        target = -1
        aimed = false
        if (line >= 0) {
            if (firstOfLine(line) >= 0) scroll(rows.distanceTo(line, targetPlace).toInt()) else jump(line, targetPlace)
        }
        rested()
    }

    private fun smoothScrollPage(direction: Int): Boolean {
        if (!rows.canScroll(direction)) return false
        stopScroll()
        val page = maxOf(1, height - rows.padTop - rows.padBottom)
        smoothBy(direction * page, SCROLL_MILLIS)
        return true
    }

    override fun canScrollVertically(direction: Int): Boolean = rows.canScroll(direction)

    override fun computeVerticalScrollRange(): Int = rows.range().coerceIn(0, Int.MAX_VALUE.toLong()).toInt()

    override fun computeVerticalScrollOffset(): Int = rows.offset().coerceIn(0, Int.MAX_VALUE.toLong()).toInt()

    override fun computeVerticalScrollExtent(): Int = height

    private fun tracker(): VelocityTracker = velocity ?: VelocityTracker.obtain().also { velocity = it }

    // Tracks [e] where it would be without the nested scrolling's moves of
    // this view.
    private fun track(e: MotionEvent) {
        e.offsetLocation(0f, nestedOffset.toFloat())
        tracker().addMovement(e)
        e.offsetLocation(0f, -nestedOffset.toFloat())
    }

    private fun beginDrag() {
        dragging = true
        parent?.requestDisallowInterceptTouchEvent(true)
        if (dismiss != KeyboardDismissCase.NEVER) {
            val focused = rootView.findFocus()
            if (focused is VexField) VexField.blur(focused)
        }
    }

    private fun down(e: MotionEvent) {
        requestUnbufferedDispatch(e)
        pointer = e.getPointerId(0)
        lastY = e.y.toInt()
        nestedOffset = 0
        tracker().clear()
        // A touch on a moving list catches it.
        val moving = !scroller.isFinished
        stopScroll()
        if (moving) {
            beginDrag()
            // Draws the caught place on the next vsync, keeping the frames'
            // cadence while the finger takes over.
            invalidate()
        }
        startNestedScroll(SCROLL_AXIS_VERTICAL)
    }

    private fun endDrag() {
        val wasDragging = dragging
        dragging = false
        held = false
        pointer = -1
        stopNestedScroll()
        topEdge.onRelease()
        bottomEdge.onRelease()
        if (!topEdge.isFinished || !bottomEdge.isFinished) postInvalidateOnAnimation()
        // A fling reports its own end; a snapping list settles first.
        if (wasDragging && scroller.isFinished) {
            if (snap != ScrollSnapCase.NONE) snapFling(0) else rested()
        }
    }

    private fun secondaryUp(e: MotionEvent) {
        val i = e.actionIndex
        if (e.getPointerId(i) != pointer) return
        val other = if (i == 0) 1 else 0
        pointer = e.getPointerId(other)
        lastY = e.getY(other).toInt()
        tracker().clear()
    }

    override fun onInterceptTouchEvent(e: MotionEvent): Boolean {
        if (!scrolls) return false
        when (e.actionMasked) {
            MotionEvent.ACTION_DOWN -> {
                down(e)
                track(e)
            }
            MotionEvent.ACTION_MOVE -> {
                if (dragging) return true
                val i = e.findPointerIndex(pointer)
                if (i < 0) return false
                val y = e.getY(i).toInt()
                if (abs(y - lastY) > slop && (nestedScrollAxes and SCROLL_AXIS_VERTICAL) == 0) {
                    beginDrag()
                    lastY = y
                    track(e)
                }
            }
            MotionEvent.ACTION_POINTER_UP -> secondaryUp(e)
            MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> endDrag()
        }
        return dragging
    }

    @SuppressLint("ClickableViewAccessibility")
    override fun onTouchEvent(e: MotionEvent): Boolean {
        if (!scrolls) return false
        val action = e.actionMasked
        if (action == MotionEvent.ACTION_DOWN) down(e)
        track(e)
        when (action) {
            MotionEvent.ACTION_MOVE -> {
                val i = e.findPointerIndex(pointer)
                if (i < 0 || stale) return true
                val y = e.getY(i).toInt()
                if (!dragging) {
                    moveTo(y, e.getX(i))
                    return true
                }
                // Moves arrive as the finger makes them; the next frame
                // draws the latest.
                if (!held) postOnAnimation(catchUp)
                held = true
                heldY = y
                heldX = e.getX(i)
            }
            MotionEvent.ACTION_UP -> {
                if (held) {
                    held = false
                    moveTo(heldY, heldX)
                }
                if (dragging) {
                    val t = tracker()
                    t.computeCurrentVelocity(1000, maxFling.toFloat())
                    val v = -t.getYVelocity(pointer).toInt()
                    if (abs(v) > minFling && !dispatchNestedPreFling(0f, v.toFloat())) {
                        val can = rows.canScroll(if (v > 0) 1 else -1)
                        dispatchNestedFling(0f, v.toFloat(), can)
                        if (can) fling(v)
                    }
                }
                endDrag()
            }
            MotionEvent.ACTION_CANCEL -> endDrag()
            MotionEvent.ACTION_POINTER_DOWN -> {
                val i = e.actionIndex
                pointer = e.getPointerId(i)
                lastY = e.getY(i).toInt()
            }
            MotionEvent.ACTION_POINTER_UP -> secondaryUp(e)
        }
        return true
    }

    // Moves the content with a pointer now at [y], [x].
    private fun moveTo(y: Int, x: Float) {
        var dy = lastY - y
        if (!dragging && abs(dy) > slop) {
            beginDrag()
            dy += if (dy > 0) -slop else slop
        }
        if (!dragging) return
        nestedConsumed[1] = 0
        nestedWindow[1] = 0
        if (dispatchNestedPreScroll(0, dy, nestedConsumed, nestedWindow)) {
            dy -= nestedConsumed[1]
            nestedOffset += nestedWindow[1]
        }
        lastY = y - nestedWindow[1]
        dy -= releaseEdges(dy, x)
        val done = scroll(dy)
        nestedWindow[1] = 0
        dispatchNestedScroll(0, done, 0, dy - done, nestedWindow)
        lastY -= nestedWindow[1]
        nestedOffset += nestedWindow[1]
        val left = dy - done
        if (left != 0 && overScrollMode != OVER_SCROLL_NEVER) pull(left, x)
    }

    // Stretches or glows the edge a drag pulls past by [dy] pixels at [x].
    private fun pull(dy: Int, x: Float) {
        val h = maxOf(1, height).toFloat()
        val at = x / maxOf(1, width)
        if (dy < 0) topEdge.onPull(-dy / h, at) else bottomEdge.onPull(dy / h, 1 - at)
        postInvalidateOnAnimation()
    }

    // Takes back as much of [dy] as releases a stretched edge; returns the
    // pixels it took.
    private fun releaseEdges(dy: Int, x: Float): Int {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S || dy == 0) return 0
        val h = maxOf(1, height).toFloat()
        val at = x / maxOf(1, width)
        var taken = 0f
        if (topEdge.distance != 0f && dy > 0) {
            taken = -topEdge.onPullDistance(-dy / h, at)
            if (topEdge.distance == 0f) topEdge.onRelease()
        } else if (bottomEdge.distance != 0f && dy < 0) {
            taken = bottomEdge.onPullDistance(dy / h, 1 - at)
            if (bottomEdge.distance == 0f) bottomEdge.onRelease()
        }
        val px = Math.round(taken * h)
        if (px != 0) invalidate()
        return px
    }

    // Shows the scroll bar for a moment.
    fun flashScrollBar() {
        awakenScrollBars()
    }

    override fun draw(canvas: Canvas) {
        super.draw(canvas)
        val w = width
        val h = height
        if (!topEdge.isFinished) {
            topEdge.setSize(w, h)
            if (topEdge.draw(canvas)) postInvalidateOnAnimation()
        }
        if (!bottomEdge.isFinished) {
            val saved = canvas.save()
            canvas.translate(-w.toFloat(), h.toFloat())
            canvas.rotate(180f, w.toFloat(), 0f)
            bottomEdge.setSize(w, h)
            if (bottomEdge.draw(canvas)) postInvalidateOnAnimation()
            canvas.restoreToCount(saved)
        }
    }

    // Draws the cards of inset and grouped lists under the cells and the
    // separators between rows over them.
    override fun dispatchDraw(canvas: Canvas) {
        val carded = style == ListStyleCase.INSET || style == ListStyleCase.GROUPED
        if (carded && rows.shown > 0) {
            if (state.colorOrNull(ColorSlot.BACKGROUND) == null) canvas.drawColor(groupedBackground)
            val left = Math.round(startDp * density).toFloat()
            val right = left + Math.round(cellWidth * columns * density)
            val r = if (style == ListStyleCase.INSET) (CARD_RADIUS_DP * density).toFloat() else 0f
            var i = 0
            while (i < rows.shown) {
                val s = model.sectionOfLine(rows.lineAt(i))
                val start = i
                var bottom = Int.MIN_VALUE
                while (i < rows.shown && model.sectionOfLine(rows.lineAt(i)) == s) {
                    bottom = maxOf(bottom, rows.topAt(i) + rows.heightAt(i))
                    i++
                }
                val top = if (model.startsSection(rows.lineAt(start))) rows.topAt(start).toFloat() else -2 * r - 1
                val end = if (model.endsSection(rows.lineAt(i - 1))) bottom.toFloat() else height + 2 * r + 1
                canvas.drawRoundRect(left, top, right, end, r, r, cardPaint)
            }
        }
        super.dispatchDraw(canvas)
        if (columns == 1 && rows.shown > 1) {
            val inset = Math.round(SEPARATOR_INSET_DP * density)
            val rtl = layoutDirection == LAYOUT_DIRECTION_RTL
            val left = columnLeft(0) + if (rtl) 0 else inset
            val right = columnRight(0) - if (rtl) inset else 0
            for (i in 0 until rows.shown - 1) {
                if (model.endsSection(rows.lineAt(i))) continue
                val y = (rows.topAt(i) + rows.heightAt(i)).toFloat()
                canvas.drawRect(left.toFloat(), y - 1, right.toFloat(), y, separatorPaint)
            }
        }
    }

    // Idle-time prefetch.

    private fun schedulePrefetch() {
        if (prefetchPosted || released) return
        prefetchPosted = true
        // Runs after this frame's traversal has handed it to the render
        // thread.
        post(prefetchTask)
    }

    // Binds the next cells in the scroll's direction while the frame's
    // idle time before the next vsync's deadline allows, at most two.
    private fun prefetch() {
        if (released || !laidOut || stale || rows.shown == 0 || direction == 0 || cellWidth <= 0 || Backend.listsBusy) return
        if (periodNanos == 0L) {
            val hz = display?.refreshRate ?: 60f
            periodNanos = (1e9 / (if (hz > 0f) hz else 60f)).toLong()
        }
        val deadline = drawingTime * 1_000_000L + periodNanos * 3 / 4
        // Spares the scroll passed by are of no use.
        var k = 0
        while (k < spareCount) {
            val c = spares[k]!!
            if (c.line < rows.firstLine - 1 || c.line > rows.lastLine + 2) {
                spareCount--
                spares[k] = spares[spareCount]
                spares[spareCount] = null
                recycleCell(c)
            } else {
                k++
            }
        }
        var binds = 0
        while (binds < PREFETCH_PER_FRAME && spareCount < SPARES) {
            val pos = nextAhead()
            if (pos < 0) return
            if (System.nanoTime() + allBindNanos > deadline) return
            val g = calls.cellType(vexId, model.sectionOf(pos), model.itemOf(pos))
            val cost = if (g in 1 until bindNanos.size && bindNanos[g] > 0) bindNanos[g] else allBindNanos
            if (System.nanoTime() + cost > deadline) return
            val c = pooled(g) ?: VexListCell(context)
            if (!bindCell(c, pos, g)) {
                if (c.vexId != 0) pool(c)
                return
            }
            val w = columnRight(c.column) - columnLeft(c.column)
            c.measure(MeasureSpec.makeMeasureSpec(w, MeasureSpec.EXACTLY), MeasureSpec.makeMeasureSpec(c.rowHeight, MeasureSpec.EXACTLY))
            c.layout(0, 0, w, c.rowHeight)
            spares[spareCount++] = c
            binds++
        }
    }

    // Returns the next item past the shown lines in the scroll's direction
    // that isn't bound yet, within two lines, or -1.
    private fun nextAhead(): Int {
        for (ahead in 1..2) {
            val line = if (direction > 0) rows.lastLine + ahead else rows.firstLine - ahead
            if (line < 0 || line >= model.lines) return -1
            val first = model.firstOfLine(line)
            val n = model.itemsOnLine(line)
            for (j in 0 until n) {
                val p = if (direction > 0) first + j else first + n - 1 - j
                if (!spared(p)) return p
            }
        }
        return -1
    }

    private fun spared(pos: Int): Boolean {
        for (k in 0 until spareCount) if (spares[k]!!.item == pos) return true
        return false
    }

    override fun onAttachedToWindow() {
        super.onAttachedToWindow()
        periodNanos = 0L
    }

    override fun onDetachedFromWindow() {
        stopScroll()
        removeCallbacks(prefetchTask)
        prefetchPosted = false
        super.onDetachedFromWindow()
    }

    // Accessibility.

    override fun getAccessibilityClassName(): CharSequence =
        if (columns > 1) "android.widget.GridView" else "android.widget.ListView"

    override fun onInitializeAccessibilityNodeInfo(info: AccessibilityNodeInfo) {
        super.onInitializeAccessibilityNodeInfo(info)
        @Suppress("DEPRECATION")
        info.collectionInfo = AccessibilityNodeInfo.CollectionInfo.obtain(model.lines, columns, false)
        val back = rows.canScroll(-1)
        val forward = rows.canScroll(1)
        info.isScrollable = back || forward
        if (back) {
            info.addAction(AccessibilityNodeInfo.AccessibilityAction.ACTION_SCROLL_BACKWARD)
            info.addAction(AccessibilityNodeInfo.AccessibilityAction.ACTION_SCROLL_UP)
        }
        if (forward) {
            info.addAction(AccessibilityNodeInfo.AccessibilityAction.ACTION_SCROLL_FORWARD)
            info.addAction(AccessibilityNodeInfo.AccessibilityAction.ACTION_SCROLL_DOWN)
        }
        if (model.count > 0) info.addAction(AccessibilityNodeInfo.AccessibilityAction.ACTION_SCROLL_TO_POSITION)
    }

    override fun onInitializeAccessibilityEvent(event: AccessibilityEvent) {
        super.onInitializeAccessibilityEvent(event)
        event.isScrollable = rows.canScroll(-1) || rows.canScroll(1)
        event.itemCount = model.count
        if (rows.shown > 0) {
            event.fromIndex = rows.itemAt(0)
            event.toIndex = rows.itemAt(rows.shown - 1)
        }
    }

    override fun performAccessibilityAction(action: Int, arguments: Bundle?): Boolean {
        when (action) {
            AccessibilityNodeInfo.ACTION_SCROLL_FORWARD, android.R.id.accessibilityActionScrollDown -> return smoothScrollPage(1)
            AccessibilityNodeInfo.ACTION_SCROLL_BACKWARD, android.R.id.accessibilityActionScrollUp -> return smoothScrollPage(-1)
            android.R.id.accessibilityActionScrollToPosition -> {
                val row = arguments?.getInt(AccessibilityNodeInfo.ACTION_ARGUMENT_ROW_INT, -1) ?: -1
                if (row < 0 || row >= model.lines) return false
                stopScroll()
                jump(row, Place.TOP)
                rested()
                return true
            }
        }
        return super.performAccessibilityAction(action, arguments)
    }

    override fun generateDefaultLayoutParams(): LayoutParams = Frame(0, 0, 0, 0)

    override fun checkLayoutParams(p: LayoutParams?): Boolean = p is Frame

    override fun shouldDelayChildPressedState(): Boolean = true
}
