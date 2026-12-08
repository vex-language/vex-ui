package org.vexlang.ui

import android.annotation.SuppressLint
import android.content.Context
import android.view.Choreographer
import android.view.MotionEvent
import android.view.ViewGroup
import android.widget.FrameLayout
import android.widget.HorizontalScrollView
import android.widget.OverScroller
import android.widget.ScrollView
import kotlin.math.abs

// The content of a scroll view: the views Vex places in it, at the size
// the core gives the content.
internal class VexContent(context: Context, val owner: VexScroll) : VexContainer(context) {
    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
        super.onMeasure(
            MeasureSpec.makeMeasureSpec(px(this, owner.contentWidth), MeasureSpec.EXACTLY),
            MeasureSpec.makeMeasureSpec(px(this, owner.contentHeight), MeasureSpec.EXACTLY),
        )
    }
}

// The platform's vertical scroll view, which tells its owner when it moves.
@SuppressLint("ViewConstructor")
internal class VexVScroll(context: Context, val owner: VexScroll) : ScrollView(context) {
    override fun onScrollChanged(l: Int, t: Int, oldl: Int, oldt: Int) {
        super.onScrollChanged(l, t, oldl, oldt)
        owner.scrolled()
    }

    // A fling aimed at where the owner snaps.
    override fun onInterceptTouchEvent(e: MotionEvent): Boolean = owner.scrolls && super.onInterceptTouchEvent(e)

    @SuppressLint("ClickableViewAccessibility")
    override fun onTouchEvent(e: MotionEvent): Boolean = owner.scrolls && super.onTouchEvent(e)

    override fun fling(velocityY: Int) {
        owner.flung = true
        super.fling(owner.aim(true, velocityY))
    }

    // Flings at [velocityY] as it is, already aimed.
    fun flingAimed(velocityY: Int) = super.fling(velocityY)

    // Shows the scroll bar for a moment.
    fun flashScrollBar() {
        awakenScrollBars()
    }
}

// The platform's horizontal scroll view, which tells its owner when it
// moves.
@SuppressLint("ViewConstructor")
internal class VexHScroll(context: Context, val owner: VexScroll) : HorizontalScrollView(context) {
    override fun onScrollChanged(l: Int, t: Int, oldl: Int, oldt: Int) {
        super.onScrollChanged(l, t, oldl, oldt)
        owner.scrolled()
    }

    // A fling aimed at where the owner snaps.
    override fun onInterceptTouchEvent(e: MotionEvent): Boolean = owner.scrolls && super.onInterceptTouchEvent(e)

    @SuppressLint("ClickableViewAccessibility")
    override fun onTouchEvent(e: MotionEvent): Boolean = owner.scrolls && super.onTouchEvent(e)

    override fun fling(velocityX: Int) {
        owner.flung = true
        super.fling(owner.aim(false, velocityX))
    }

    // Flings at [velocityX] as it is, already aimed.
    fun flingAimed(velocityX: Int) = super.fling(velocityX)
}

// A scroll view: the platform's scroll views for its axes, a vertical one
// holding a horizontal one for both, around the content. The platform
// scrolls and flings with no Vex work; the offset is reported at most once
// a frame while the app reads it, and where the content comes to rest.
internal class VexScroll(context: Context) : ViewGroup(context), VexView {
    override var vexId = 0
    override val state = ViewState()
    val content = VexContent(context, this)
    // The content size, in dp.
    var contentWidth = 0.0
    var contentHeight = 0.0
    // The insets around the content, in dp: top, leading, bottom, trailing.
    val insets = DoubleArray(4)
    // The scrollAxes and keyboardDismiss cases, and whether indicators show.
    var axes = -1
    var dismiss = KeyboardDismissCase.NEVER
    var indicators = true
    // Whether a drag scrolls it; scroll commands still do.
    var scrolls = true
    // The scrollSnap case, and the snapOffsets in dp and their count.
    var snap = ScrollSnapCase.NONE
    var snapOffsets = DoubleArray(0)
    // Whether the scroll view flung on the touch that just ended.
    var flung = false
    private val aimer = FlingAim(context)
    private var snapPixels = LongArray(0)
    private var vertical: VexVScroll? = null
    private var horizontal: VexHScroll? = null
    // The offset last shown or reported, in dp, which keeps the exact value
    // asked for while the pixels show it.
    private var shownX = 0.0
    private var shownY = 0.0
    // A scroll asked for before the content was laid out at its size.
    private var pendingX = Double.NaN
    private var pendingY = 0.0
    private var pendingAnimated = false
    // Whether a finger is down, whether the content moved since it last came
    // to rest, and whether this drag hid the keyboard.
    private var dragging = false
    private var moving = false
    private var dismissed = false
    // Set while the backend moves the content, which reports no scroll.
    private var quiet = false
    private var posted = false
    private var checkX = -1
    private var checkY = -1
    private val frame = Choreographer.FrameCallback {
        posted = false
        tick()
    }

    init {
        scrollAxes(ScrollAxesCase.VERTICAL)
    }

    // Builds the platform's scroll views for [a], keeping the offset.
    fun scrollAxes(a: Int) {
        if (a == axes) return
        axes = a
        (content.parent as? ViewGroup)?.removeView(content)
        removeAllViews()
        vertical = null
        horizontal = null
        val wrap = FrameLayout.LayoutParams(FrameLayout.LayoutParams.WRAP_CONTENT, FrameLayout.LayoutParams.WRAP_CONTENT)
        if (a != ScrollAxesCase.HORIZONTAL) {
            val v = VexVScroll(context, this)
            vertical = v
            addView(v)
        }
        if (a != ScrollAxesCase.VERTICAL) {
            val h = VexHScroll(context, this)
            horizontal = h
            val v = vertical
            if (v != null) {
                v.addView(h, FrameLayout.LayoutParams(FrameLayout.LayoutParams.MATCH_PARENT, FrameLayout.LayoutParams.WRAP_CONTENT))
            } else {
                addView(h)
            }
        }
        (horizontal ?: vertical)!!.addView(content, wrap)
        for (s in arrayOf<ViewGroup?>(vertical, horizontal)) {
            if (s == null) continue
            s.clipToPadding = false
            s.overScrollMode = OVER_SCROLL_IF_CONTENT_SCROLLS
        }
        showIndicators(indicators)
        applyInsets()
        requestLayout()
    }

    fun showIndicators(on: Boolean) {
        indicators = on
        vertical?.isVerticalScrollBarEnabled = on
        horizontal?.isHorizontalScrollBarEnabled = on
    }

    // Pads the scroll views by the insets, keeping the offset within the new
    // range.
    fun applyInsets() {
        val t = px(this, insets[0])
        val l = px(this, insets[1])
        val b = px(this, insets[2])
        val r = px(this, insets[3])
        val v = vertical
        val h = horizontal
        if (v != null && h != null) {
            v.setPaddingRelative(0, t, 0, b)
            h.setPaddingRelative(l, 0, r, 0)
        } else {
            (v ?: h)!!.setPaddingRelative(l, t, r, b)
        }
        requestLayout()
    }

    // The offset in pixels.
    private fun pixelX() = horizontal?.scrollX ?: 0
    private fun pixelY() = vertical?.scrollY ?: 0

    private fun dpOf(px: Int) = px / resources.displayMetrics.density.toDouble()

    // The offset of the content from its place at rest, in dp.
    // The platform may land a pixel off the offset asked for.
    val offsetX: Double get() = if (abs(pixelX() - px(this, shownX)) <= 1) shownX else dpOf(pixelX())
    val offsetY: Double get() = if (abs(pixelY() - px(this, shownY)) <= 1) shownY else dpOf(pixelY())

    private fun most(content: Double, viewport: Int, before: Double, after: Double): Double =
        maxOf(0.0, content - (dpOf(viewport) - before - after))

    // Scrolls to [x], [y], kept within the range; animated when asked and
    // the backend animates scrolls. The content's new size takes effect at
    // its next layout, so a scroll asked for before it waits for it.
    fun scrollTo(x: Double, y: Double, animated: Boolean, now: Boolean = false) {
        if (!now && (isLayoutRequested || content.isLayoutRequested || width == 0)) {
            pendingX = x
            pendingY = y
            pendingAnimated = animated
            requestLayout()
            return
        }
        pendingX = Double.NaN
        // Horizontal offsets count from the physical left in both directions.
        val tx = if (horizontal == null) 0.0 else x.coerceIn(0.0, most(contentWidth, width, insets[1], insets[3]))
        val ty = if (vertical == null) 0.0 else y.coerceIn(0.0, most(contentHeight, height, insets[0], insets[2]))
        if (animated && Backend.scrollAnimations) {
            horizontal?.smoothScrollTo(px(this, tx), 0)
            vertical?.smoothScrollTo(0, px(this, ty))
            return
        }
        shownX = tx
        shownY = ty
        horizontal?.scrollTo(px(this, tx), 0)
        vertical?.scrollTo(0, px(this, ty))
    }

    // Called by the scroll views when the content moved.
    fun scrolled() {
        if (quiet || Backend.applying) {
            shownX = offsetX
            shownY = offsetY
            return
        }
        moving = true
        if (dragging && !dismissed && dismiss != KeyboardDismissCase.NEVER) {
            dismissed = true
            val focused = rootView.findFocus()
            if (focused is VexField) VexField.blur(focused)
        }
        post()
    }

    // Stops reporting, for a view that goes.
    fun stop() {
        if (posted) Choreographer.getInstance().removeFrameCallback(frame)
        posted = false
        moving = false
    }

    private fun post() {
        if (posted) return
        posted = true
        Choreographer.getInstance().postFrameCallback(frame)
    }

    // Once a frame while the content moves: reports the offset, and its
    // place at rest once it stops with no finger down.
    private fun tick() {
        flush()
        if (dragging || !moving) return
        val x = pixelX()
        val y = pixelY()
        if (x == checkX && y == checkY) {
            end()
        } else {
            checkX = x
            checkY = y
            post()
        }
    }

    // Reports the offset when it changed since it was last reported, or
    // with [force] the offset shown.
    fun flush(force: Boolean = false) {
        if (!force) {
            if (abs(pixelX() - px(this, shownX)) <= 1 && abs(pixelY() - px(this, shownY)) <= 1) return
            shownX = dpOf(pixelX())
            shownY = dpOf(pixelY())
        }
        send(Event.SCROLL, Phase.CHANGED)
    }

    // Reports that the content came to rest.
    fun end() {
        moving = false
        checkX = -1
        checkY = -1
        flush()
        send(Event.SCROLL_END, 0)
    }

    // Reports a scroll as a user's drag to [x], [y] does: the move, then the
    // rest.
    fun drag(x: Double, y: Double) {
        val fromX = pixelX()
        val fromY = pixelY()
        scrollTo(x, y, animated = false, now = true)
        if (pixelX() != fromX || pixelY() != fromY) flush(force = true)
        end()
    }

    private fun send(kind: Int, phase: Int) {
        if (!Events.live(this, kind)) return
        Backend.apply(Native.event(vexId, kind, phase, 0, 0.0, 0.0, offsetX, offsetY, 0.0, 0, 0, 0, System.nanoTime(), -1))
    }

    // Sets the snapOffsets from their encoding: 32-bit counts of 1/256 dp.
    fun setSnapOffsets(bytes: ByteArray?) {
        val n = (bytes?.size ?: 0) / 4
        snapOffsets = DoubleArray(n) { k ->
            val b = bytes!!
            val raw = (b[4 * k].toInt() and 0xff) or ((b[4 * k + 1].toInt() and 0xff) shl 8) or
                ((b[4 * k + 2].toInt() and 0xff) shl 16) or (b[4 * k + 3].toInt() shl 24)
            raw / 256.0
        }
    }

    // Whether drags along the vertical axis, else the horizontal, snap.
    private fun snapsAlong(vertical: Boolean): Boolean = when {
        snap == ScrollSnapCase.PAGING -> true
        snap >= ScrollSnapCase.START -> snapOffsets.isNotEmpty() && vertical == (axes != ScrollAxesCase.HORIZONTAL)
        else -> false
    }

    // Returns the offset in pixels along the vertical axis, else the
    // horizontal, at which content released at [velocity] rests.
    private fun snapTarget(vertical: Boolean, velocity: Int): Int {
        val from = (if (vertical) pixelY() else pixelX()).toLong()
        val viewport = if (vertical) height else width
        val before = if (vertical) insets[0] else insets[1]
        val after = if (vertical) insets[2] else insets[3]
        val most = px(this, most(if (vertical) contentHeight else contentWidth, viewport, before, after)).toLong()
        val fling = px(this, SNAP_FLING_DP)
        if (snap == ScrollSnapCase.PAGING) return Snap.page(from, velocity, fling, viewport, most).toInt()
        if (snapPixels.size < snapOffsets.size) snapPixels = LongArray(snapOffsets.size)
        for (k in snapOffsets.indices) snapPixels[k] = px(this, snapOffsets[k]).toLong()
        val natural = from + aimer.distance(velocity)
        return Snap.pick(snapPixels, snapOffsets.size, from, natural, velocity, fling).toInt()
    }

    // Returns the velocity of a fling along the vertical axis, else the
    // horizontal, that rests where a release at [velocity] snaps to.
    fun aim(vertical: Boolean, velocity: Int): Int {
        if (!snapsAlong(vertical)) return velocity
        val from = if (vertical) pixelY() else pixelX()
        return aimer.velocity(snapTarget(vertical, velocity) - from)
    }

    // Moves content released with no fling to where it snaps.
    private fun settle() {
        val v = vertical
        val h = horizontal
        if (v != null && snapsAlong(true)) v.flingAimed(aimer.velocity(snapTarget(true, 0) - pixelY()))
        if (h != null && snapsAlong(false)) h.flingAimed(aimer.velocity(snapTarget(false, 0) - pixelX()))
    }

    override fun dispatchTouchEvent(e: MotionEvent): Boolean {
        when (e.actionMasked) {
            MotionEvent.ACTION_DOWN -> {
                dragging = true
                dismissed = false
            }
            MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                dragging = false
                flung = false
                val handled = super.dispatchTouchEvent(e)
                if (!flung && moving && snap != ScrollSnapCase.NONE) settle()
                if (moving) post()
                return handled
            }
        }
        return super.dispatchTouchEvent(e)
    }

    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
        val w = MeasureSpec.getSize(widthMeasureSpec)
        val h = MeasureSpec.getSize(heightMeasureSpec)
        setMeasuredDimension(w, h)
        getChildAt(0)?.measure(
            MeasureSpec.makeMeasureSpec(w, MeasureSpec.EXACTLY),
            MeasureSpec.makeMeasureSpec(h, MeasureSpec.EXACTLY),
        )
    }

    override fun onLayout(changed: Boolean, l: Int, t: Int, r: Int, b: Int) {
        // The platform keeps the offset within the new range as it lays out,
        // which is no scroll of the user's.
        quiet = true
        getChildAt(0)?.layout(0, 0, r - l, b - t)
        if (!pendingX.isNaN()) {
            scrollTo(pendingX, pendingY, pendingAnimated, now = true)
        }
        quiet = false
    }
}

// Works out flings with the platform's own scroll physics: how far one
// goes, and the velocity of one that goes a given distance, so a snapping
// view decelerates onto its snap point as a free fling would.
internal class FlingAim(context: Context) {
    private val scroller = OverScroller(context)

    // Returns how far, in pixels, a fling at [velocity] goes.
    fun distance(velocity: Int): Int {
        if (velocity == 0) return 0
        scroller.fling(0, 0, 0, velocity, 0, 0, Int.MIN_VALUE / 2, Int.MAX_VALUE / 2)
        val d = scroller.finalY
        scroller.abortAnimation()
        return d
    }

    // Returns the velocity of a fling that goes [distance] pixels, within a
    // pixel.
    fun velocity(distance: Int): Int {
        if (distance == 0) return 0
        val want = abs(distance)
        var hi = 1000
        while (abs(distance(hi)) < want && hi < 1 shl 24) hi *= 2
        var lo = 0
        while (hi - lo > 1) {
            val mid = (lo + hi) / 2
            if (abs(distance(mid)) < want) lo = mid else hi = mid
        }
        return if (distance > 0) hi else -hi
    }
}
