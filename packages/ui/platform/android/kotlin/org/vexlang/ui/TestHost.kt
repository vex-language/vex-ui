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
        // The last test's focused view reports nothing as it goes, and the
        // root takes the focus now rather than once the views are gone.
        (r.findFocus() as? VexView)?.vexId = 0
        r.requestFocus()
        r.removeAllViews()
        Backend.attachRoot(a, r)
        // Tests read the views back at once, so scrolls land at once, and
        // no keyboard comes up over the window.
        Backend.keyboards = false
        Backend.scrollAnimations = false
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

    // Replaces the text of the live input [id] with [text], the cursor at
    // its end, as one edit by the user; focusing it first, as a tap does,
    // is reported too.
    fun enterText(id: Int, text: String): Boolean {
        val f = Backend.view(id) as? VexField ?: return false
        if (id == 0 || !Backend.wants(id, Event.TEXT_CHANGE)) return false
        if (!f.isFocused) f.requestFocus()
        VexField.preparing = true
        try {
            f.setText(text)
            f.setSelection(f.text.length)
        } finally {
            VexField.preparing = false
        }
        f.edited()
        return true
    }

    // Changes the live control [id] to [value] as the user does, in
    // [phase] or 0 for a discrete change.
    fun changeValue(id: Int, value: Double, phase: Int): Boolean {
        val v = Backend.view(id) ?: return false
        if (id == 0 || !Backend.wants(id, Event.VALUE_CHANGE)) return false
        when (v) {
            is VexToggle -> v.flip(value != 0.0)
            is VexStepper -> v.change(value)
            is VexPicker -> {
                if (value.toInt() !in v.options.indices) return false
                v.choose(value.toInt())
            }
            is VexDatePicker -> v.pick(value)
            is VexSlider -> {
                if (phase != Phase.BEGAN) v.show(value)
                v.send(if (phase == Phase.BEGAN || phase == Phase.ENDED || phase == Phase.CANCELLED || phase == Phase.CHANGED) phase else 0)
            }
            else -> return false
        }
        return true
    }

    // Gives the live input [id] the focus as a user's tap does.
    fun focus(id: Int): Boolean {
        val f = Backend.view(id) as? VexField ?: return false
        if (id == 0) return false
        f.requestFocus()
        return true
    }

    // Presses the return key of the live field [id].
    fun submit(id: Int): Boolean {
        val f = Backend.view(id) as? VexField ?: return false
        if (id == 0 || f.multiLine) return false
        f.submitted()
        return true
    }

    // Scrolls the live scroll view [id] to [x], [y] as a user's drag does.
    fun scroll(id: Int, x: Double, y: Double): Boolean {
        val s = Backend.view(id) as? VexScroll ?: return false
        layOut()
        s.drag(x, y)
        return true
    }

    // Chooses entry [index] of the menu of the live view [id] as a user's
    // choice does.
    fun chooseMenu(id: Int, index: Int): Boolean {
        val v = Backend.view(id) ?: return false
        if (id == 0 || !Backend.wants(id, Event.MENU_SELECT)) return false
        val menu = (v as VexView).state.menu ?: return false
        if (!menuChoosable(menu, index)) return false
        Events.menu(v, index)
        return true
    }

    // Returns the views read back, as UTF-8.
    fun readBack(): ByteArray {
        layOut()
        return Dump.tree(root!!, activity!!.safeArea()).toByteArray(Charsets.UTF_8)
    }

    // Returns the ARGB colour the window draws at [x], [y] dp.
    fun pixel(x: Double, y: Double): Int {
        layOut()
        val r = root!!
        val d = r.resources.displayMetrics.density
        val px = (x * d).toInt().coerceIn(0, r.width - 1)
        val py = (y * d).toInt().coerceIn(0, r.height - 1)
        val bitmap = android.graphics.Bitmap.createBitmap(1, 1, android.graphics.Bitmap.Config.ARGB_8888)
        val canvas = android.graphics.Canvas(bitmap)
        canvas.translate(-px.toFloat(), -py.toFloat())
        r.draw(canvas)
        return bitmap.getPixel(0, 0)
    }

    // Lays out now what the frame ops asked for, as the next frame would.
    private fun layOut() {
        val r = root!!
        if (!r.isLayoutRequested) return
        r.measure(
            View.MeasureSpec.makeMeasureSpec(r.width, View.MeasureSpec.EXACTLY),
            View.MeasureSpec.makeMeasureSpec(r.height, View.MeasureSpec.EXACTLY),
        )
        r.layout(r.left, r.top, r.right, r.bottom)
    }

    // Returns the URLs the app asked to open since the last attach, one per
    // line, as UTF-8.
    fun openedUrls(): ByteArray = opened.joinToString("\n").toByteArray(Charsets.UTF_8)
}
