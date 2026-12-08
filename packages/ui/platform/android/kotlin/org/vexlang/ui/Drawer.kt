package org.vexlang.ui

import android.animation.ValueAnimator
import android.content.Context
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.view.MotionEvent
import android.view.VelocityTracker
import android.view.View
import android.view.ViewConfiguration
import android.view.animation.DecelerateInterpolator
import kotlin.math.abs

// The drawers on the window, system back routed to the one in front.
internal object Drawers {
    // The live drawers attached to the window.
    val drawers = ArrayList<VexDrawer>()

    // Returns whether a drawer on screen is open, so system back closes it.
    fun anyOpen(): Boolean = drawers.any { it.presented && it.isShown }

    // Returns the drawer in front: the last in tree order on screen,
    // looking into an open drawer's panel and a closed one's content.
    fun front(): VexDrawer? {
        val root = Backend.view(0) ?: return null
        return find(root)
    }

    private fun find(v: View): VexDrawer? {
        if (v.visibility != View.VISIBLE) return null
        if (v is VexDrawer) {
            val part = if (v.presented) v.panel else v.content
            return part?.let { find(it) } ?: v
        }
        if (v is VexStack) return v.model.top?.let { find(it.content) }
        val host = Backend.hostOf(v) ?: return null
        var found: VexDrawer? = null
        for (i in 0 until host.childCount) find(host.getChildAt(i))?.let { found = it }
        return found
    }

    // Closes the drawer in front when it is open, as system back does,
    // telling the core; returns false when there is none open.
    fun closeFront(): Boolean {
        val d = front() ?: return false
        if (!d.presented) return false
        d.userSet(false)
        return true
    }

    // Swipes the drawer in front open or closed, telling the core; returns
    // false when there is none or it already is.
    fun swipe(open: Boolean): Boolean {
        val d = front() ?: return false
        if (d.presented == open) return false
        d.userSet(open)
        return true
    }
}

// A drawer: its content, then its panel, which it slides in from its edge
// over a dimmed scrim, since the platform has no drawer outside AndroidX. A
// swipe from the edge opens it; a swipe back, a tap on the scrim or system
// back closes it. The panel moves by its translation, leaving the frame the
// core gave it untouched.
internal class VexDrawer(context: Context) : VexContainer(context) {
    // Whether the panel is open, or opening.
    var presented = false
        private set
    // Whether the panel slides in from the right edge.
    var edgeRight = false
        set(value) {
            field = value
            show(progress)
        }
    // The panel's title, announced when it opens.
    var label: String? = null
        set(value) {
            field = value
            panel?.accessibilityPaneTitle = value
        }

    // How far open the panel is drawn, from 0 to 1.
    private var progress = 0f
    private var animator: ValueAnimator? = null
    private val scrim = Paint().apply { color = Color.BLACK }
    private val density = resources.displayMetrics.density
    private val slop = ViewConfiguration.get(context).scaledTouchSlop
    private val minFling = ViewConfiguration.get(context).scaledMinimumFlingVelocity
    private var velocity: VelocityTracker? = null
    // Where the current gesture went down, whether it may drag the panel,
    // whether it does, and how far open the panel was when it started.
    private var downX = 0f
    private var downY = 0f
    private var tracking = false
    private var dragging = false
    private var dragFrom = 0f

    val content: View? get() = if (childCount > 0) getChildAt(0) else null
    val panel: View? get() = if (childCount > 1) getChildAt(1) else null

    override fun onAttachedToWindow() {
        super.onAttachedToWindow()
        Drawers.drawers.add(this)
    }

    override fun onDetachedFromWindow() {
        Drawers.drawers.remove(this)
        animator?.cancel()
        Navigation.update()
        super.onDetachedFromWindow()
    }

    override fun onViewAdded(child: View) {
        super.onViewAdded(child)
        if (child === panel) {
            child.accessibilityPaneTitle = label
            show(progress)
        }
    }

    override fun onLayout(changed: Boolean, l: Int, t: Int, r: Int, b: Int) {
        super.onLayout(changed, l, t, r, b)
        show(progress)
    }

    // Opens or closes the panel as the core asks, sliding it unless
    // transitions are off.
    fun setPresented(open: Boolean) {
        if (presented == open) return
        presented = open
        slide(open)
    }

    // Opens or closes the panel as the user did, and tells the core.
    fun userSet(open: Boolean) {
        presented = open
        slide(open)
        sendValue(this, if (open) 1.0 else 0.0, 0)
    }

    // Draws the panel [p] of the way open.
    private fun show(p: Float) {
        progress = p
        val panel = panel ?: return
        val shift = (1 - p) * panel.width
        panel.translationX = if (edgeRight) shift else -shift
        panel.visibility = if (p > 0f) View.VISIBLE else View.INVISIBLE
        invalidate()
    }

    // Slides the panel to [open] from where it is drawn, then lets
    // assistive technologies read only what shows.
    private fun slide(open: Boolean) {
        animator?.cancel()
        val target = if (open) 1f else 0f
        follow()
        if (!Navigation.transitions || !isAttachedToWindow) {
            show(target)
            return
        }
        animator = ValueAnimator.ofFloat(progress, target).apply {
            duration = (SLIDE_MILLIS * maxOf(abs(target - progress), 0.3f)).toLong()
            interpolator = DecelerateInterpolator()
            addUpdateListener { show(it.animatedValue as Float) }
            start()
        }
    }

    // Hides the content from assistive technologies while the panel is
    // open; the panel's pane title is announced as it shows.
    private fun follow() {
        content?.importantForAccessibility =
            if (presented) View.IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS else View.IMPORTANT_FOR_ACCESSIBILITY_AUTO
        Navigation.update()
    }

    // Draws the scrim over the content just before the panel.
    override fun drawChild(canvas: Canvas, child: View, drawingTime: Long): Boolean {
        if (child === panel && progress > 0f) {
            scrim.alpha = (SCRIM_ALPHA * progress * 255).toInt()
            canvas.drawRect(0f, 0f, width.toFloat(), height.toFloat(), scrim)
        }
        return super.drawChild(canvas, child, drawingTime)
    }

    // Returns whether [x] is on the panel as it is drawn.
    private fun onPanel(x: Float): Boolean {
        val p = panel ?: return false
        val left = p.left + p.translationX
        return x >= left && x < left + p.width
    }

    override fun onInterceptTouchEvent(e: MotionEvent): Boolean {
        when (e.actionMasked) {
            MotionEvent.ACTION_DOWN -> {
                downX = e.x
                downY = e.y
                dragging = false
                val strip = EDGE_DP * density
                tracking = if (presented) true else if (edgeRight) e.x >= width - strip else e.x <= strip
                // A touch on the scrim is the drawer's.
                if (presented && !onPanel(e.x)) return true
            }
            MotionEvent.ACTION_MOVE -> if (tracking && startsDrag(e)) return true
        }
        return false
    }

    // Returns whether the move [e] starts a horizontal drag that moves the
    // panel the way it can go.
    private fun startsDrag(e: MotionEvent): Boolean {
        val dx = e.x - downX
        val dy = e.y - downY
        if (abs(dx) < slop || abs(dx) < abs(dy)) return false
        val opening = if (edgeRight) dx < 0 else dx > 0
        if (opening == presented) return false
        dragging = true
        dragFrom = progress
        animator?.cancel()
        velocity = VelocityTracker.obtain()
        downX = e.x
        return true
    }

    override fun onTouchEvent(e: MotionEvent): Boolean {
        if (!tracking) return false
        velocity?.addMovement(e)
        val w = (panel?.width ?: 0).toFloat()
        when (e.actionMasked) {
            MotionEvent.ACTION_DOWN -> return true
            MotionEvent.ACTION_MOVE -> {
                if (!dragging && !startsDrag(e)) return true
                if (w > 0f) {
                    val dx = e.x - downX
                    show((dragFrom + (if (edgeRight) -dx else dx) / w).coerceIn(0f, 1f))
                }
            }
            MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                val wasDragging = dragging
                dragging = false
                tracking = false
                val v = velocity
                velocity = null
                if (wasDragging) {
                    v?.computeCurrentVelocity(1000)
                    val vx = (v?.xVelocity ?: 0f) * (if (edgeRight) -1 else 1)
                    v?.recycle()
                    val open = e.actionMasked == MotionEvent.ACTION_UP &&
                        (if (abs(vx) > minFling) vx > 0 else progress > 0.5f)
                    if (open != presented) userSet(open) else slide(open)
                } else if (presented && e.actionMasked == MotionEvent.ACTION_UP && !onPanel(e.x)) {
                    userSet(false)
                }
            }
        }
        return true
    }

    companion object {
        // How long the panel takes to slide all the way, in milliseconds.
        const val SLIDE_MILLIS = 250L
        // The width of the strip along the edge a swipe opens from, in dp.
        const val EDGE_DP = 20f
        // The opacity of the scrim while the panel is open.
        const val SCRIM_ALPHA = 0.4f
    }
}
