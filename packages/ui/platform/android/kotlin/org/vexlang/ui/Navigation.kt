package org.vexlang.ui

import android.animation.Animator
import android.animation.AnimatorListenerAdapter
import android.animation.ValueAnimator
import android.content.Context
import android.graphics.Canvas
import android.graphics.ColorFilter
import android.graphics.Paint
import android.graphics.Path
import android.graphics.PixelFormat
import android.graphics.drawable.Drawable
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup
import android.view.animation.PathInterpolator
import android.widget.Toolbar

// The stacks of screens on the window, the platform's back routed to the
// one in front, and what a screen's geometry is worked out from.
internal object Navigation {
    // The height of a screen's top app bar, in dp, as measure_screen
    // answers it in jni/backend.c.
    const val BAR = 64.0
    // How long a push or pop transition runs, in milliseconds.
    const val DURATION = 300L
    // How far a screen slides in a transition, in dp.
    const val SLIDE = 30.0

    // The live stacks.
    val stacks = ArrayList<VexStack>()
    // Whether stack changes animate; the test host turns them off.
    var transitions = true
    // Told whether system back can pop a screen each time that changes.
    var onCanGoBack: ((Boolean) -> Unit)? = null
    var canGoBack = false
        private set

    // The window's size, safe area (top, left, bottom, right) and keyboard
    // overlap, in dp, as the environment last reported them.
    var windowWidth = 0.0
    var windowHeight = 0.0
    val safe = DoubleArray(4)
    var keyboard = 0.0

    // Works out again whether system back can pop a screen: whether a
    // stack on screen shows a screen above its bottom one.
    fun update() {
        var can = false
        for (s in stacks) {
            if (s.model.canPop && s.isShown) {
                can = true
                break
            }
        }
        if (can == canGoBack) return
        canGoBack = can
        onCanGoBack?.invoke(can)
    }

    // Returns the stack in front that can pop: the last in tree order on
    // screen, outside covered screens.
    fun front(): VexStack? {
        val root = Backend.view(0) ?: return null
        return find(root)
    }

    private fun find(v: View): VexStack? {
        if (v.visibility != View.VISIBLE) return null
        if (v is VexStack) {
            val inner = v.model.top?.let { find(it.content) }
            return inner ?: if (v.model.canPop) v else null
        }
        val host = Backend.hostOf(v) ?: return null
        var found: VexStack? = null
        for (i in 0 until host.childCount) find(host.getChildAt(i))?.let { found = it }
        return found
    }

    // Pops the top screen of the stack in front as system back does;
    // returns false when no stack can pop.
    fun back(): Boolean {
        val s = front() ?: return false
        return s.popTo(s.model.depth - 1)
    }

    // Goes back with a gesture on the stack in front: reveals the screen
    // below its top one, then pops when [completes]; returns false when no
    // stack can pop.
    fun swipeBack(completes: Boolean): Boolean {
        val s = front() ?: return false
        val below = s.model.depth - 1
        send(s, Event.REVEAL, below)
        if (completes) s.popTo(below)
        return true
    }

    // Sends the event [kind] with [value] for [stack] and applies what the
    // core commits for it.
    fun send(stack: VexStack, kind: Int, value: Int) {
        if (Backend.applying) return
        val id = stack.vexId
        if (id == 0 || Backend.view(id) !== stack) return
        Backend.apply(Native.event(id, kind, 0, 0, 0.0, 0.0, 0.0, 0.0, value.toDouble(), 0, 0, 0, System.nanoTime(), -1))
    }

    fun release() {
        for (s in ArrayList(stacks)) s.release()
        stacks.clear()
        transitions = true
        update()
    }
}

// A stack of screens: a [VexScreen] for each entry, bottom first, the top
// one shown and the covered ones kept, invisible, with their state. The
// core's changes take effect once per buffer, in one transition.
internal class VexStack(context: Context) : ViewGroup(context), VexView {
    override var vexId = 0
    override val state = ViewState()
    val model = StackModel<VexScreen>()
    // The frame the core gave the stack, in dp.
    var dpX = 0.0
    var dpY = 0.0
    var dpWidth = -1.0
    var dpHeight = -1.0
    private var animator: ValueAnimator? = null

    init {
        Navigation.stacks.add(this)
    }

    // Takes [s] as an entry before [anchor], or last; it shows from the
    // next commit.
    fun insert(s: VexScreen, anchor: VexScreen?) {
        s.visibility = INVISIBLE
        addView(s, if (anchor == null) childCount else indexOfChild(anchor))
        model.insert(s, anchor)
    }

    // Moves the entry [s] before [anchor], or last.
    fun move(s: VexScreen, anchor: VexScreen?) {
        removeView(s)
        addView(s, if (anchor == null) childCount else indexOfChild(anchor))
        model.move(s, anchor)
    }

    // Takes the destroyed [s] out of the entries; its view goes once no
    // transition shows it.
    fun remove(s: VexScreen) = model.remove(s)

    // Makes the screen shown match the entries, after the buffer that
    // changed them.
    fun commit() = run(model.commit(animations()))

    // Pops the screens above depth [left] as the platform does and tells
    // the core; returns false when there is nothing to pop.
    fun popTo(left: Int): Boolean {
        if (Backend.applying) return false
        val plan = model.pop(left, animations()) ?: return false
        run(plan)
        Navigation.update()
        Navigation.send(this, Event.POP, left)
        return true
    }

    // Pops [s] by its up button when it is the top screen.
    fun up(s: VexScreen) {
        if (s === model.top && !model.animating) popTo(model.depth - 1)
    }

    private fun animations(): Boolean =
        Navigation.transitions && isAttachedToWindow && width > 0 && ValueAnimator.areAnimatorsEnabled()

    private fun run(plan: StackModel.Plan<VexScreen>) {
        if (plan.cancel) stop()
        for (s in plan.drop) removeView(s)
        if (plan.animate) start(plan.from!!, plan.to!!, plan.forward)
        refresh()
    }

    // Shows the top screen, and the two a transition moves, and hides the
    // rest from sight and from assistive technologies.
    private fun refresh() {
        val top = model.top
        for (i in 0 until childCount) {
            val s = getChildAt(i) as VexScreen
            s.visibility = if (s === top || model.moving.contains(s)) VISIBLE else INVISIBLE
            s.importantForAccessibility = if (s === top) IMPORTANT_FOR_ACCESSIBILITY_AUTO else IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS
            s.showUp(model.entries.indexOf(s) > 0)
        }
        SystemBars.update()
    }

    // Slides [to] in and [from] out, each fading, forward for a push and
    // backward for a pop.
    private fun start(from: VexScreen, to: VexScreen, forward: Boolean) {
        val rtl = layoutDirection == LAYOUT_DIRECTION_RTL
        val dist = (Navigation.SLIDE * resources.displayMetrics.density).toFloat() *
            (if (forward) 1f else -1f) * (if (rtl) -1f else 1f)
        from.setLayerType(LAYER_TYPE_HARDWARE, null)
        to.setLayerType(LAYER_TYPE_HARDWARE, null)
        val a = ValueAnimator.ofFloat(0f, 1f)
        a.duration = Navigation.DURATION
        a.interpolator = PathInterpolator(0.4f, 0f, 0.2f, 1f)
        val step = { p: Float ->
            from.translationX = -dist * p
            from.alpha = 1f - (p / FADE_OUT).coerceAtMost(1f)
            to.translationX = dist * (1f - p)
            to.alpha = ((p - FADE_OUT) / (1f - FADE_OUT)).coerceAtLeast(0f)
        }
        step(0f)
        a.addUpdateListener { step(it.animatedValue as Float) }
        a.addListener(object : AnimatorListenerAdapter() {
            override fun onAnimationEnd(x: Animator) {
                if (animator !== x) return
                animator = null
                reset()
                for (s in model.transitionEnded()) removeView(s)
                refresh()
                Navigation.update()
            }
        })
        animator = a
        a.start()
    }

    // Stops the running transition where it is; the plan that stops it
    // drops what it held.
    private fun stop() {
        val a = animator ?: return
        animator = null
        a.cancel()
        reset()
    }

    private fun reset() {
        for (i in 0 until childCount) {
            val s = getChildAt(i)
            s.translationX = 0f
            s.alpha = 1f
            if (s.layerType != LAYER_TYPE_NONE) s.setLayerType(LAYER_TYPE_NONE, null)
        }
    }

    // Forgets every screen, as the stack goes.
    fun release() {
        stop()
        model.clear()
        Navigation.stacks.remove(this)
    }

    // Returns the stack's size and how far the window's safe area, the
    // keyboard included, reaches into it on each physical edge, in dp:
    // width, height, top, left, bottom, right.
    fun container(widthPx: Int, heightPx: Int): DoubleArray {
        val d = resources.displayMetrics.density.toDouble()
        val w = if (dpWidth >= 0) dpWidth else widthPx / d
        val h = if (dpHeight >= 0) dpHeight else heightPx / d
        var x = dpX
        var y = dpY
        var p = parent as? View
        while (p != null && p !is VexRootView) {
            val f = p.layoutParams as? Frame
            if (f != null) {
                x += f.x / d
                y += f.y / d
            } else {
                x += p.left / d
                y += p.top / d
            }
            p = p.parent as? View
        }
        val s = Navigation.safe
        val bottom = maxOf(s[2], Navigation.keyboard)
        return doubleArrayOf(
            w,
            h,
            maxOf(s[0] - y, 0.0),
            maxOf(s[1] - x, 0.0),
            maxOf(y + h - (Navigation.windowHeight - bottom), 0.0),
            maxOf(x + w - (Navigation.windowWidth - s[3]), 0.0),
        )
    }

    override fun onInterceptTouchEvent(e: MotionEvent): Boolean = model.animating

    override fun onTouchEvent(e: MotionEvent): Boolean = model.animating

    // Reports each screen's geometry before any is laid out, and lays out
    // the frame that follows a change at once, as the window does on a
    // resize, so no frame of the old layout shows.
    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
        val w = MeasureSpec.getSize(widthMeasureSpec)
        val h = MeasureSpec.getSize(heightMeasureSpec)
        setMeasuredDimension(w, h)
        place(w, h)
        var reported = false
        if (!Backend.applying) {
            for (s in model.entries.toTypedArray()) reported = s.report() or reported
        }
        if (reported) {
            Backend.apply(Native.frame(System.nanoTime()))
            // The frame may have changed the stack's frame and its screens.
            place(w, h)
        }
        val ws = MeasureSpec.makeMeasureSpec(w, MeasureSpec.EXACTLY)
        val hs = MeasureSpec.makeMeasureSpec(h, MeasureSpec.EXACTLY)
        for (i in 0 until childCount) getChildAt(i).measure(ws, hs)
    }

    // Gives every screen the stack's container at [w] by [h] pixels.
    private fun place(w: Int, h: Int) {
        val c = container(w, h)
        for (i in 0 until childCount) (getChildAt(i) as VexScreen).container = c
    }

    override fun onLayout(changed: Boolean, l: Int, t: Int, r: Int, b: Int) {
        for (i in 0 until childCount) getChildAt(i).layout(0, 0, r - l, b - t)
    }

    private companion object {
        // The part of a transition over which the outgoing screen fades out
        // before the incoming one fades in.
        const val FADE_OUT = 0.35f
    }
}

// A screen of a stack: its top app bar, unless hidden, over the container
// of its content, which fills the screen and lays out inside the safe area
// the screen reports.
internal class VexScreen(context: Context) : ViewGroup(context), VexView {
    override var vexId = 0
    override val state = ViewState()
    val content = VexContainer(context)
    val toolbar = Toolbar(context)
    var title = ""
    var titleDisplay = 0
    var barHidden = false
        set(value) {
            field = value
            toolbar.visibility = if (value) GONE else VISIBLE
            requestLayout()
        }
    // The statusBarStyle, statusBarAnimation and navBarStyle cases set, and
    // whether the status bar is hidden; the bars follow them while this is
    // the visible screen.
    var statusStyle = BarStyle.APP
        set(value) {
            field = value
            SystemBars.update()
        }
    var statusHidden = false
        set(value) {
            field = value
            SystemBars.update()
        }
    var statusAnimation = 0
    var navStyle = BarStyle.APP
        set(value) {
            field = value
            SystemBars.update()
        }
    private var up = false
    // The container its stack lays it out in, from [VexStack.container].
    var container = DoubleArray(6)
    // The geometry last reported, and whether the bar was hidden then.
    private var reported: DoubleArray? = null
    private var reportedHidden = false

    init {
        addView(content)
        addView(toolbar)
        toolbar.navigationContentDescription = "Navigate up"
        toolbar.setNavigationOnClickListener { (parent as? VexStack)?.up(this) }
        restyle()
    }

    // Shows the title in the bar and names the screen as a pane, which
    // screen readers announce when it appears.
    fun showTitle(t: String) {
        title = t
        toolbar.title = t
        accessibilityPaneTitle = t.ifEmpty { null }
    }

    // Shows the up button when [on], as a screen above the bottom one does.
    fun showUp(on: Boolean) {
        if (on == up) return
        up = on
        toolbar.navigationIcon = if (on) upIcon() else null
    }

    // Applies the colours of the views' theme again.
    fun restyle() {
        val bg = Backend.semantic(SemanticColor.BACKGROUND)
        setBackgroundColor(bg)
        toolbar.setBackgroundColor(bg)
        toolbar.setTitleTextColor(Backend.semantic(SemanticColor.LABEL))
        if (up) toolbar.navigationIcon = upIcon()
    }

    private fun upIcon(): Drawable {
        val a = context.obtainStyledAttributes(intArrayOf(android.R.attr.homeAsUpIndicator))
        val icon = try {
            a.getDrawable(0)
        } finally {
            a.recycle()
        }
        val d = (icon ?: UpArrow(resources.displayMetrics.density)).mutate()
        d.setTint(Backend.semantic(SemanticColor.LABEL))
        d.isAutoMirrored = true
        return d
    }

    // Reports the screen's geometry when it differs from the last report,
    // or from what the core measured for a first one; returns whether it
    // reported. The geometry is the container's, with the bar, unless
    // hidden, below the container's top inset.
    fun report(): Boolean {
        if (vexId == 0 || Backend.view(vexId) !== this) return false
        val g = container.copyOf()
        if (!barHidden) g[2] += Navigation.BAR
        val was = reported
        if (was != null && was.contentEquals(g) && reportedHidden == barHidden) return false
        val fresh = was == null || was[0] != g[0] || was[1] != g[1] || reportedHidden != barHidden
        reported = g
        reportedHidden = barHidden
        return Native.screenChanged(vexId, fresh, barHidden, g[0], g[1], g[2], g[3], g[4], g[5])
    }

    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
        val w = MeasureSpec.getSize(widthMeasureSpec)
        val h = MeasureSpec.getSize(heightMeasureSpec)
        setMeasuredDimension(w, h)
        content.measure(MeasureSpec.makeMeasureSpec(w, MeasureSpec.EXACTLY), MeasureSpec.makeMeasureSpec(h, MeasureSpec.EXACTLY))
        if (toolbar.visibility == GONE) return
        val d = resources.displayMetrics.density
        val top = Math.round(container[2] * d).toInt()
        val bar = Math.round(Navigation.BAR * d).toInt()
        // The bar's buttons are at most 56 dp tall and its title centred:
        // even padding centres both in the 64 dp bar.
        val button = Math.round(56 * d)
        val pad = (bar - button) / 2
        toolbar.setPadding(Math.round(container[3] * d).toInt(), top + pad, Math.round(container[5] * d).toInt(), bar - button - pad)
        toolbar.measure(MeasureSpec.makeMeasureSpec(w, MeasureSpec.EXACTLY), MeasureSpec.makeMeasureSpec(top + bar, MeasureSpec.EXACTLY))
    }

    override fun onLayout(changed: Boolean, l: Int, t: Int, r: Int, b: Int) {
        content.layout(0, 0, r - l, b - t)
        if (toolbar.visibility != GONE) toolbar.layout(0, 0, r - l, toolbar.measuredHeight)
    }
}

// An arrow pointing back, drawn in the tint, for a theme with no up icon.
private class UpArrow(density: Float) : Drawable() {
    private val side = Math.round(24 * density)
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.STROKE
        strokeWidth = 2 * density
        strokeCap = Paint.Cap.ROUND
        strokeJoin = Paint.Join.ROUND
    }
    private val path = Path()

    override fun getIntrinsicWidth() = side

    override fun getIntrinsicHeight() = side

    override fun isAutoMirrored() = true

    override fun setTint(tintColor: Int) {
        paint.color = tintColor
        invalidateSelf()
    }

    override fun draw(canvas: Canvas) {
        val b = bounds
        val u = b.width() / 24f
        path.reset()
        path.moveTo(b.left + 20 * u, b.top + 12 * u)
        path.lineTo(b.left + 4 * u, b.top + 12 * u)
        path.moveTo(b.left + 11 * u, b.top + 5 * u)
        path.lineTo(b.left + 4 * u, b.top + 12 * u)
        path.lineTo(b.left + 11 * u, b.top + 19 * u)
        val mirrored = layoutDirection == View.LAYOUT_DIRECTION_RTL
        if (mirrored) {
            canvas.save()
            canvas.scale(-1f, 1f, b.exactCenterX(), b.exactCenterY())
        }
        canvas.drawPath(path, paint)
        if (mirrored) canvas.restore()
    }

    override fun setAlpha(alpha: Int) {
        paint.alpha = alpha
    }

    override fun setColorFilter(colorFilter: ColorFilter?) {
        paint.colorFilter = colorFilter
    }

    @Deprecated("Deprecated in Java")
    override fun getOpacity() = PixelFormat.TRANSLUCENT
}
