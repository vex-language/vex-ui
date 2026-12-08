package org.vexlang.ui

import android.os.SystemClock
import android.view.MotionEvent
import android.view.View
import android.view.inputmethod.BaseInputConnection
import android.view.inputmethod.EditorInfo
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

    // Whether tests run in place of the app.
    var running = false
        private set
    // Whether lists must not bind now: the core runs on the tests' thread,
    // which can take a list's calls only while it waits in [scroll] or
    // [readBack].
    var holdsLists = false
        private set
    // The lists whose layout waits for that, and those to report at rest.
    val held = ArrayList<VexListView>()
    val resting = ArrayList<VexListView>()

    // Runs the tests of the library in [activity], whose [root] is laid
    // out, with [args] as their command line.
    fun start(activity: VexActivity, root: VexRootView, args: Array<String>) {
        this.activity = activity
        this.root = root
        running = true
        holdsLists = true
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
        held.clear()
        resting.clear()
        Backend.attachRoot(a, r)
        // Tests read the views back at once, so scrolls land at once, and
        // no keyboard comes up over the window.
        Backend.keyboards = false
        Backend.scrollAnimations = false
        Navigation.transitions = false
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

    // Taps the clear button, for [button] 1, or the reveal button, for 2,
    // of the live field [id], when it shows.
    fun fieldButton(id: Int, button: Int): Boolean {
        val f = Backend.view(id) as? VexField ?: return false
        if (id == 0 || !f.shows(button)) return false
        f.press(button)
        return true
    }

    // Marks [text] at the end of the live input [id] as composed text, in
    // place of the text marked before, through its input connection as an
    // input method does; or commits the marked text when [commit].
    fun compose(id: Int, text: String, commit: Boolean): Boolean {
        val f = Backend.view(id) as? VexField ?: return false
        if (id == 0) return false
        val open = BaseInputConnection.getComposingSpanStart(f.text) >= 0
        if (commit && !open) return false
        if (!f.isFocused) f.requestFocus()
        val ic = f.onCreateInputConnection(EditorInfo()) ?: return false
        if (commit) {
            ic.finishComposingText()
            return true
        }
        if (!open) {
            VexField.preparing = true
            f.setSelection(f.text.length)
            VexField.preparing = false
        }
        ic.setComposingText(text, 1)
        return true
    }

    // Scrolls the live scroll view or list [id] to [x], [y] as a user's drag
    // does.
    fun scroll(id: Int, x: Double, y: Double): Boolean {
        val s = Backend.view(id)
        if (s !is VexScroll && s !is VexListView) return false
        settle()
        if (s is VexScroll) {
            s.drag(x, y)
        } else {
            withLists { (s as VexListView).drag(y) }
        }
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
        settle()
        return Dump.tree(root!!, activity!!.safeArea()).toByteArray(Charsets.UTF_8)
    }

    // Returns the ARGB colour the window draws at [x], [y] dp.
    fun pixel(x: Double, y: Double): Int {
        settle()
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

    // Lets lists bind while [block] runs.
    private inline fun withLists(block: () -> Unit) {
        holdsLists = false
        try {
            block()
        } finally {
            holdsLists = true
        }
    }

    // Lays out now what the frame ops asked for and runs the lists' work, as
    // the next frame would; a layout can make lists ask for another.
    private fun settle() = withLists {
        val r = root!!
        for (l in held) l.requestLayout()
        held.clear()
        Backend.drainLists()
        var turns = 0
        while (r.isLayoutRequested && turns++ < 10) {
            r.measure(
                View.MeasureSpec.makeMeasureSpec(r.width, View.MeasureSpec.EXACTLY),
                View.MeasureSpec.makeMeasureSpec(r.height, View.MeasureSpec.EXACTLY),
            )
            r.layout(r.left, r.top, r.right, r.bottom)
            Backend.drainLists()
        }
        for (l in resting) l.reportRest()
        resting.clear()
    }

    // Returns the URLs the app asked to open since the last attach, one per
    // line, as UTF-8.
    fun openedUrls(): ByteArray = opened.joinToString("\n").toByteArray(Charsets.UTF_8)
}
