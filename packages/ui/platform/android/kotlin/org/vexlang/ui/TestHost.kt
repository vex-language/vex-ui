package org.vexlang.ui

import android.os.SystemClock
import android.view.MotionEvent
import android.view.View
import android.widget.TextView

// The Kotlin half of the test host, which runs view tests in place of the
// app when the library is a test library. The tests run on a thread of
// their own; the native half calls these on the main thread.
internal object TestHost {
    private var activity: VexActivity? = null
    private var root: VexRootView? = null
    private val opened = ArrayList<String>()
    // The keyboard's overlap a test reported, in dp.
    var keyboard = 0.0

    // Runs the tests of the library in [activity], whose [root] is laid
    // out, with [args] as their command line.
    fun start(activity: VexActivity, root: VexRootView, args: Array<String>) {
        this.activity = activity
        this.root = root
        Native.runTests(args)
    }

    // Empties the window and attaches the backend to its root; writes the
    // window's environment into the scratch buffer for the native half.
    fun attach() {
        val a = activity!!
        val r = root!!
        r.removeAllViews()
        Backend.attachRoot(a, r)
        opened.clear()
        Backend.openUrl = { opened.add(it) }
        keyboard = 0.0
        a.writeEnvironment()
    }

    // Writes the window's environment with a keyboard overlapping it by
    // [height] dp into the scratch buffer.
    fun environment(height: Double) {
        keyboard = height
        activity!!.writeEnvironment()
    }

    // Taps the live view [id] as Android delivers a click.
    fun tap(id: Int): Boolean {
        val v = Backend.view(id) ?: return false
        if (id == 0 || !v.hasOnClickListeners()) return false
        Events.aim(v)
        return v.performClick()
    }

    // Taps the link span [index] of the live label [id] with a touch going
    // down and up at the middle of its text.
    fun tapLink(id: Int, index: Int): Boolean {
        val v = Backend.view(id) as? TextView ?: return false
        val (x, y) = linkCentre(v, index) ?: return false
        if (linkAt(v, x, y)?.index != index) return false
        val now = SystemClock.uptimeMillis()
        val down = MotionEvent.obtain(now, now, MotionEvent.ACTION_DOWN, x, y, 0)
        val up = MotionEvent.obtain(now, now + 50, MotionEvent.ACTION_UP, x, y, 0)
        try {
            v.dispatchTouchEvent(down)
            v.dispatchTouchEvent(up)
        } finally {
            down.recycle()
            up.recycle()
        }
        return true
    }

    // Returns the views read back, as UTF-8.
    fun readBack(): ByteArray {
        val a = activity!!
        val r = root!!
        // Lays out now what the frame ops asked for, as the next frame would.
        if (r.isLayoutRequested) {
            r.measure(
                View.MeasureSpec.makeMeasureSpec(r.width, View.MeasureSpec.EXACTLY),
                View.MeasureSpec.makeMeasureSpec(r.height, View.MeasureSpec.EXACTLY),
            )
            r.layout(r.left, r.top, r.right, r.bottom)
        }
        return Dump.tree(r, a.safeArea()).toByteArray(Charsets.UTF_8)
    }

    // Returns the URLs the app asked to open since the last attach, one per
    // line, as UTF-8.
    fun openedUrls(): ByteArray = opened.joinToString("\n").toByteArray(Charsets.UTF_8)
}
