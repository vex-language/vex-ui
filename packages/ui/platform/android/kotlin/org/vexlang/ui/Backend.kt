package org.vexlang.ui

import android.content.Context
import android.content.Intent
import android.content.res.Configuration
import android.graphics.Color
import android.net.Uri
import android.os.Build
import android.text.TextUtils
import android.view.Choreographer
import android.view.View
import android.view.ViewGroup
import android.widget.TextView
import java.nio.ByteBuffer

// The time an idle collection leaves before the next vsync, for the input
// and animation work that starts the next frame.
private const val IDLE_MARGIN_NANOS = 1_000_000L

// The flag bits of set records naming a platform view's property, a
// creation property among them, and of event records naming its event.
private const val SET_NAMED = 1
private const val SET_CREATION = 2
private const val EVENT_NAMED = 2

// The kinds of queued list work.
private const val LIST_UPDATE = 1
private const val LIST_SCROLL = 2

// The Android backend: the id table, and the patch records the native half
// checked, applied to Android views.
internal object Backend {
    private var root: VexRootView? = null
    private var context: Context? = null
    private var views = arrayOfNulls<View>(64)
    private var ids = IntArray(64)
    private var kinds = IntArray(64)
    // The event kinds switched on for each view, one bit each.
    private var events = IntArray(64)
    private val interned = HashMap<Int, String>()
    private var framePosted = false
    // Bytes of a string payload, reused while it fits.
    private var bytes = ByteArray(256)
    var debug = false
    // Whether the views show dark mode.
    var night = false
        private set
    // Opens the URLs links and openUrl commands ask for; the test host
    // records them instead.
    var openUrl: ((String) -> Unit)? = null

    // Whether a patch buffer is being applied, when listeners send nothing.
    var applying = false
        private set
    // Whether focus shows the keyboard and scrolls asked to animate do;
    // the test host turns both off.
    var keyboards = true
    var scrollAnimations = true
    // The focus changes of the buffer being applied, made once its views
    // are in place.
    private val focusChanges = ArrayList<View>()
    private val focusOn = ArrayList<Boolean>()

    // The list work of the buffers being applied, which runs once no buffer
    // is, and the cell a bind in progress makes known to the core.
    private val listQueue = ListQueue<NativeList>()
    private var pendingCell: VexListCell? = null
    private val listCells = ArrayList<VexListCell>()
    private val drainTask = Runnable { drainLists() }
    private val runList: (NativeList, Int, IntArray, Int, Int) -> Unit = { list, op, data, at, n ->
        if (op == LIST_UPDATE) {
            list.update(data, at, n / 4)
        } else {
            list.scrollToItem(data[at], data[at + 1], data[at + 2])
        }
    }

    // The stacks whose screens changed in the buffer being applied, made
    // visible once it ends.
    private val changedStacks = ArrayList<VexStack>()

    // Whether lists must not bind now, as a buffer is being applied.
    val listsBusy: Boolean get() = listQueue.busy || TestHost.holdsLists

    // Runs the queued list work, unless a buffer is being applied.
    fun drainLists() {
        if (listQueue.pending && !TestHost.holdsLists) listQueue.drain(runList)
    }

    // The calls lists make into the core.
    val lists = object : ListCalls {
        override fun cellType(list: Int, section: Int, item: Int): Int {
            guard("vxui_list_cell_type")
            val group = Native.listCellType(list, section, item)
            applyListCall()
            return group
        }

        override fun bind(list: Int, cell: VexListCell, section: Int, item: Int, width: Double): Double {
            guard("vxui_list_bind")
            val outer = pendingCell
            pendingCell = if (cell.vexId == 0) cell else null
            val h: Double
            try {
                h = Native.listBind(list, cell.vexId, section, item, width)
                applyListCall()
            } finally {
                pendingCell = outer
            }
            return if (cell.vexId == 0) -1.0 else h
        }

        override fun unbind(list: Int, cell: VexListCell) {
            guard("vxui_list_unbind")
            if (cell.vexId == 0) return
            Native.listUnbind(list, cell.vexId)
            applyListCall()
        }
    }

    // Applies what the list call that just returned committed.
    private fun applyListCall() {
        val n = Native.scratch.getInt(0)
        if (n > 0) apply(n)
    }

    // Stops a list call made while a buffer is being applied, which the
    // core's re-entry guard would stop in debug builds anyway.
    private fun guard(call: String) {
        if (listQueue.busy) throw IllegalStateException("vxui android: $call called while a patch buffer is applied")
    }

    private val frameCallback = Choreographer.FrameCallback { nanos ->
        framePosted = false
        apply(Native.frame(nanos))
        frameNanos = nanos
        // Runs after this frame's traversal, which follows the callbacks.
        handler.post(collectIdle)
    }

    // When the latest frame's vsync was, on System.nanoTime's clock.
    private var frameNanos = 0L
    // The vsync period of the display's fastest mode, so a deadline taken
    // from it holds at any rate the display switches to.
    private var periodNanos = 0L
    private val handler = android.os.Handler(android.os.Looper.getMainLooper())

    // Moves the collector's pause between frames: after a frame's views are
    // laid out and handed to the render thread, until shortly before the
    // next vsync, unless another frame is already pending.
    private val collectIdle = Runnable {
        if (framePosted || root == null) return@Runnable
        if (periodNanos == 0L) {
            val hz = root?.display?.supportedModes?.maxOfOrNull { it.refreshRate } ?: 0f
            periodNanos = if (hz > 0f) (1e9 / hz).toLong() else 16_666_667L
        }
        Native.collectIdle(frameNanos + periodNanos - IDLE_MARGIN_NANOS)
    }

    // Makes [r], the root view of [activity], id 0, with the views' theme.
    fun attachRoot(activity: Context, r: VexRootView) {
        context = themed(activity)
        root = r
    }

    private fun themed(base: Context): Context {
        night = base.resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK == Configuration.UI_MODE_NIGHT_YES
        return android.view.ContextThemeWrapper(base, android.R.style.Theme_DeviceDefault_DayNight)
    }

    fun requestFrame() {
        if (framePosted || root == null) return
        framePosted = true
        Choreographer.getInstance().postFrameCallback(frameCallback)
    }

    // Applies the [length] bytes of patch buffers at the start of the patch
    // buffer, one after another, after the call into the core that made
    // them returned; then runs the list work they queued.
    fun apply(length: Int) {
        decode(length)
        drainLists()
    }

    // Applies patch buffers the core hands over from inside one of its
    // calls; the list work they queue waits for the call to return.
    fun applyInCore(length: Int) {
        decode(length)
        if (listQueue.pending) handler.post(drainTask)
    }

    private fun decode(length: Int) {
        if (length <= 0) return
        val b = Native.patch
        var pos = 0
        val was = applying
        applying = true
        listQueue.enter()
        try {
            while (pos < length) {
                val size = b.getInt(pos + 4)
                val count = b.getInt(pos + 8)
                var at = pos + 16
                repeat(count) {
                    val recordSize = b.getInt(at + 4)
                    applyRecord(b, at)
                    at += recordSize
                }
                makePlatforms()
                pos += size
                commitStacks()
            }
            // Still applying, so the focus moves report no events.
            for (i in focusChanges.indices) {
                val v = focusChanges[i]
                if (focusOn[i]) {
                    if (v is VexField) VexField.focus(v)
                } else if (v === root) {
                    v.findFocus()?.let { VexField.blur(it) }
                } else {
                    VexField.blur(v)
                }
            }
        } finally {
            focusChanges.clear()
            focusOn.clear()
            changedStacks.clear()
            applying = was
            listQueue.leave()
        }
        Navigation.update()
    }

    // Makes each stack the buffer changed show its new top screen, in one
    // transition.
    private fun commitStacks() {
        if (changedStacks.isEmpty()) return
        for (s in changedStacks) if (view(s.vexId) === s) s.commit()
        changedStacks.clear()
    }

    private fun stackChanged(s: VexStack) {
        if (!changedStacks.contains(s)) changedStacks.add(s)
    }

    private fun fail(b: ByteBuffer, at: Int, message: String): Nothing {
        val op = b.getShort(at).toInt() and 0xffff
        throw IllegalStateException("vxui android: op $op ${b.getInt(at + 8).toUInt()} ${b.getInt(at + 12).toUInt()}: $message")
    }

    private fun unknown(b: ByteBuffer, at: Int, what: String) {
        if (debug) fail(b, at, what)
    }

    private fun index(id: Int) = id and 0xffffff

    // Returns the live view of [id], or null; id 0 is the root.
    fun view(id: Int): View? {
        if (id == 0) return root
        val i = index(id)
        return if (i < ids.size && ids[i] == id) views[i] else null
    }

    // Returns the native kind of the live view [id], or 0.
    fun kindOf(id: Int): Int {
        if (id == 0) return if (root != null) Kind.CONTAINER else 0
        val i = index(id)
        return if (i < ids.size && ids[i] == id) kinds[i] else 0
    }

    // Returns the event kinds switched on for [id], one bit each.
    fun eventsOf(id: Int): Int {
        val i = index(id)
        return if (i < ids.size && ids[i] == id) events[i] else 0
    }

    private fun live(b: ByteBuffer, at: Int, id: Int): View = view(id) ?: fail(b, at, "the view isn't live")

    private fun grow(i: Int) {
        if (i < ids.size) return
        var n = ids.size
        while (n <= i) n *= 2
        views = views.copyOf(n)
        ids = ids.copyOf(n)
        kinds = kinds.copyOf(n)
        events = events.copyOf(n)
    }

    // Returns whether the event [kind] is switched on for [id].
    fun wants(id: Int, kind: Int): Boolean {
        val i = index(id)
        return i < ids.size && ids[i] == id && events[i] and (1 shl kind) != 0
    }

    private fun string(b: ByteBuffer, at: Int): String {
        val n = b.getInt(at + 16)
        if (n > bytes.size) bytes = ByteArray(maxOf(n, bytes.size * 2))
        for (k in 0 until n) bytes[k] = b.get(at + 20 + k)
        return String(bytes, 0, n, Charsets.UTF_8)
    }

    // Returns the strings payload of the record at [at]: a count and a byte
    // count, then each string's UTF-8 bytes and a NUL.
    private fun strings(b: ByteBuffer, at: Int): Array<String> {
        val count = b.getInt(at + 16)
        val size = b.getInt(at + 20)
        val raw = ByteArray(size)
        for (k in 0 until size) raw[k] = b.get(at + 24 + k)
        var pos = 0
        return Array(count) {
            var end = pos
            while (end < size && raw[end] != 0.toByte()) end++
            val s = String(raw, pos, end - pos, Charsets.UTF_8)
            pos = end + 1
            s
        }
    }

    private fun byteArray(b: ByteBuffer, at: Int): ByteArray {
        val n = b.getInt(at + 16)
        val out = ByteArray(n)
        for (k in 0 until n) out[k] = b.get(at + 20 + k)
        return out
    }

    // The platform views created in the buffer being applied whose
    // factories haven't made their views yet, waiting for their creation
    // properties.
    private val pendingPlatforms = ArrayList<VexPlatform>()

    private fun makePlatforms() {
        if (pendingPlatforms.isEmpty()) return
        val made = pendingPlatforms.toTypedArray()
        pendingPlatforms.clear()
        for (p in made) p.make()
    }

    // Returns the number the core interned [name] as, or 0.
    fun internNumber(name: String): Int {
        for ((n, s) in interned) if (s == name) return n
        return 0
    }

    private fun named(b: ByteBuffer, at: Int): String = interned[b.getInt(at + 12)] ?: fail(b, at, "name used before it was interned")

    private fun platform(b: ByteBuffer, at: Int, id: Int): VexPlatform = live(b, at, id) as? VexPlatform ?: fail(b, at, "the record needs a platform view")

    private fun applyRecord(b: ByteBuffer, at: Int) {
        val op = b.getShort(at).toInt() and 0xffff
        val id = b.getInt(at + 8)
        val flags = b.get(at + 3).toInt() and 0xff
        // A platform view is made once its creation properties are in.
        if (op != Op.SET || flags and SET_CREATION == 0) makePlatforms()
        when (op) {
            Op.CREATE -> create(b, at, id, b.getInt(at + 12))
            Op.DESTROY -> {
                val v = live(b, at, id)
                val stack = v.parent as? VexStack
                if (v is VexListCell) {
                    v.owner?.dropCell(v)
                    (v.parent as? ViewGroup)?.removeViewInLayout(v)
                } else if (v is VexScreen && stack != null) {
                    // The view goes once no transition shows it.
                    stack.remove(v)
                    stackChanged(stack)
                } else {
                    (v.parent as? ViewGroup)?.removeView(v)
                }
                forget(v)
            }
            Op.INSERT, Op.MOVE -> place(b, at, op, id, b.getInt(at + 12), b.getInt(at + 16))
            Op.SET -> if (flags and SET_NAMED != 0) {
                val p = platform(b, at, id)
                val value = PlatformValues.read(b, b.get(at + 2).toInt() and 0xff, at + 16)
                if (flags and SET_CREATION != 0) p.creation[named(b, at)] = value else p.set(named(b, at), value)
            } else {
                set(b, at, id)
            }
            Op.SET_ITEM -> {
                val p = platform(b, at, id)
                val n = b.getInt(at + 16)
                val raw = ByteArray(n)
                for (k in 0 until n) raw[k] = b.get(at + 20 + k)
                val head = (4 + n + 1 + 7) and 7.inv()
                p.setItem(named(b, at), String(raw, Charsets.UTF_8), PlatformValues.read(b, b.get(at + 2).toInt() and 0xff, at + 16 + head))
            }
            Op.REMOVE_ITEM -> platform(b, at, id).removeItem(named(b, at), string(b, at))
            Op.FRAME -> frame(live(b, at, id), b.getDouble(at + 16), b.getDouble(at + 24), b.getDouble(at + 32), b.getDouble(at + 40))
            Op.EVENT -> if (flags and EVENT_NAMED != 0) {
                val p = platform(b, at, id)
                if (flags and 1 != 0) p.listening.add(named(b, at)) else p.listening.remove(named(b, at))
            } else {
                event(b, at, id)
            }
            Op.INTERN -> interned[b.getInt(at + 12)] = string(b, at)
            Op.COMMAND -> command(b, at, id, b.getInt(at + 12))
            else -> unknown(b, at, "unknown op")
        }
    }

    private fun command(b: ByteBuffer, at: Int, id: Int, command: Int) {
        val value = b.get(at + 2).toInt() and 0xff
        if (command == Command.LIST_UPDATE || command == Command.SCROLL_TO_ITEM) {
            val list = live(b, at, id) as? NativeList ?: fail(b, at, "the command needs a list")
            if (command == Command.LIST_UPDATE) {
                if (value != Value.BYTES) fail(b, at, "listUpdate needs bytes")
                val count = if (b.getInt(at + 16) >= 4) b.getInt(at + 20) else 0
                if (count < 0 || 4 + 16L * count > b.getInt(at + 16)) fail(b, at, "the listUpdate payload is short")
                val start = listQueue.add(list, LIST_UPDATE, 4 * count)
                for (k in 0 until 4 * count) listQueue.put(start + k, b.getInt(at + 24 + 4 * k))
            } else {
                if (value != Value.VECTOR) fail(b, at, "scrollToItem needs a vector")
                val start = listQueue.add(list, LIST_SCROLL, 3)
                listQueue.put(start, b.getDouble(at + 16).toInt())
                listQueue.put(start + 1, b.getDouble(at + 24).toInt())
                listQueue.put(start + 2, b.get(at + 3).toInt())
            }
            return
        }
        if (command == Command.SCROLL_TO) {
            val s = live(b, at, id) as? VexScroll
            if (s == null || value != Value.VECTOR) fail(b, at, "scrollTo needs a scroll view and a vector")
            s.scrollTo(b.getDouble(at + 16), b.getDouble(at + 24), b.get(at + 3).toInt() and 1 != 0)
            return
        }
        if (command == Command.FOCUS || command == Command.BLUR) {
            val v = if (id == 0) root!! else live(b, at, id)
            if (id != 0 && v !is VexField) return
            if (command == Command.FOCUS && id == 0) fail(b, at, "focus needs a text input")
            focusChanges.add(v)
            focusOn.add(command == Command.FOCUS)
            return
        }
        if (command == Command.SKIP_ANIMATION) {
            val s = live(b, at, id) as? VexStack ?: fail(b, at, "skipAnimation needs a stack")
            s.model.skip = true
            stackChanged(s)
            return
        }
        if (command != Command.OPEN_URL) return unknown(b, at, "unknown command")
        if (id != 0 || value != Value.STRING) fail(b, at, "openUrl needs the window and a string")
        val url = string(b, at)
        val open = openUrl
        if (open != null) {
            open(url)
            return
        }
        try {
            context?.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url)).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        } catch (_: android.content.ActivityNotFoundException) {
        }
    }

    private fun make(kind: Int): View? {
        val c = context!!
        return when (kind) {
            Kind.CONTAINER -> VexContainer(c)
            Kind.LABEL -> VexText(c).also {
                labelDefaults(it)
                it.setTextColor(semantic(SemanticColor.LABEL))
            }
            Kind.BUTTON -> VexButton(c).also { buttonDefaults(it) }
            Kind.IMAGE -> VexImage(c).also { it.isClickable = false }
            Kind.DEBUG_BADGE -> VexBadge(c)
            Kind.SHAPE -> VexShape(c).also { it.paint.fill = semantic(SemanticColor.LABEL) }
            Kind.TEXT_FIELD -> VexField(c, multiLine = false)
            Kind.TEXT_EDITOR -> VexField(c, multiLine = true)
            Kind.SCROLL -> VexScroll(c)
            Kind.LIST -> VexListView(c)
            Kind.LIST_CELL -> pendingCell?.also { pendingCell = null } ?: VexListCell(c)
            Kind.NAV_STACK -> VexStack(c)
            Kind.SCREEN -> VexScreen(c)
            Kind.TOGGLE -> VexToggle(c)
            Kind.SLIDER -> VexSlider(c)
            Kind.STEPPER -> VexStepper(c)
            Kind.PROGRESS -> VexProgress(c)
            Kind.PICKER -> VexPicker(c)
            Kind.DATE_PICKER -> VexDatePicker(c)
            Kind.MENU_BUTTON -> VexButton(c).also { m ->
                buttonDefaults(m)
                m.look = ButtonStyleCase.PLAIN
                m.setOnClickListener { v -> (v as VexView).state.menu?.let { openMenu(v, it) } }
            }
            else -> null
        }
    }

    // Returns a new view of [kind] with its defaults, off the id table, for
    // measuring, or null for a kind this backend can't make.
    fun sizing(kind: Int): View? = make(kind)?.also {
        it.layoutParams = ViewGroup.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT)
    }

    private fun create(b: ByteBuffer, at: Int, id: Int, kind: Int) {
        val i = index(id)
        grow(i)
        if (ids[i] != 0) fail(b, at, "the id is live")
        var k = kind
        val v = (if (kind == Kind.PLATFORM) platformView(b, at) else make(kind)) ?: run {
            unknown(b, at, "unknown native kind")
            k = Kind.CONTAINER
            VexContainer(context!!)
        }
        (v as VexView).vexId = id
        v.layoutParams = Frame(0, 0, 0, 0)
        views[i] = v
        ids[i] = id
        kinds[i] = k
        events[i] = 0
    }

    // Returns the container of a new platform view, made by the factory the
    // record names once its creation properties are in.
    private fun platformView(b: ByteBuffer, at: Int): View {
        val kind = string(b, at)
        val p = VexPlatform(context!!, kind)
        if (p.factory == null && debug) fail(b, at, "no platform view factory is registered for \"$kind\"")
        pendingPlatforms.add(p)
        return p
    }

    private fun forget(v: View) {
        if (v is VexPlatform) {
            pendingPlatforms.remove(v)
            v.destroy()
        }
        val host = hostOf(v)
        if (host != null) {
            for (c in 0 until host.childCount) forget(host.getChildAt(c))
        }
        if (v is VexStack) {
            for (c in 0 until v.childCount) forget(v.getChildAt(c))
            v.release()
            changedStacks.remove(v)
        }
        if (v is VexScroll) v.stop()
        if (v is NativeList) {
            listQueue.forget(v)
            v.release()
            listCells.clear()
            v.cells(listCells)
            val cells = listCells.toTypedArray()
            listCells.clear()
            for (c in cells) forget(c)
        }
        val id = (v as? VexView)?.vexId ?: return
        val i = index(id)
        if (i < ids.size && ids[i] == id) {
            views[i] = null
            ids[i] = 0
            kinds[i] = 0
            events[i] = 0
        }
    }

    // Returns the view that holds the children of [v]: a container itself,
    // a scroll view's content, or null for a kind that takes none.
    fun hostOf(v: View): VexContainer? = when (v) {
        is VexScroll -> v.content
        is VexScreen -> v.content
        is VexContentButton -> v
        is VexContainer -> v
        else -> null
    }

    private fun place(b: ByteBuffer, at: Int, op: Int, id: Int, parentId: Int, anchor: Int) {
        val child = live(b, at, id)
        val stack = live(b, at, parentId) as? VexStack
        if (stack != null) {
            val screen = child as? VexScreen ?: fail(b, at, "a stack takes only screens")
            val a = if (anchor == 0) null else live(b, at, anchor) as? VexScreen
            if (anchor != 0 && a?.parent !== stack) fail(b, at, "the anchor isn't a child of the parent")
            if (op == Op.INSERT) {
                if (child.parent != null) fail(b, at, "the view already has a parent")
                stack.insert(screen, a)
            } else {
                if (child.parent !== stack) fail(b, at, "the view isn't a child of the parent")
                stack.move(screen, a)
            }
            stackChanged(stack)
            return
        }
        val parent = hostOf(live(b, at, parentId)) ?: fail(b, at, "the parent's kind takes no children")
        val kind = kindOf(parentId)
        if (kind != Kind.CONTAINER && kind != Kind.SCROLL && kind != Kind.BUTTON && kind != Kind.LIST_CELL && kind != Kind.SCREEN) {
            fail(b, at, "the parent's kind takes no children")
        }
        if (op == Op.INSERT && child.parent != null) fail(b, at, "the view already has a parent")
        if (op == Op.MOVE) {
            if (child.parent !== parent) fail(b, at, "the view isn't a child of the parent")
            parent.removeView(child)
        }
        if (anchor == 0) {
            parent.addView(child)
            return
        }
        val a = live(b, at, anchor)
        if (a.parent !== parent) fail(b, at, "the anchor isn't a child of the parent")
        parent.addView(child, parent.indexOfChild(a))
    }

    private fun frame(v: View, x: Double, y: Double, w: Double, h: Double) {
        if (v is VexStack) {
            v.dpX = x
            v.dpY = y
            v.dpWidth = w
            v.dpHeight = h
        }
        val d = v.resources.displayMetrics.density
        val left = Math.round(x * d).toInt()
        val top = Math.round(y * d).toInt()
        val right = Math.round((x + w) * d).toInt()
        val bottom = Math.round((y + h) * d).toInt()
        val f = v.layoutParams as Frame
        if (f.x == left && f.y == top && f.width == right - left && f.height == bottom - top) return
        f.x = left
        f.y = top
        f.width = right - left
        f.height = bottom - top
        v.requestLayout()
        val s = (v as VexView).state
        if (s.anchorX != 0.5 || s.anchorY != 0.5) placePivot(v)
    }

    private fun set(b: ByteBuffer, at: Int, id: Int) {
        val v = live(b, at, id)
        val kind = kindOf(id)
        val prop = b.getInt(at + 12)
        val value = b.get(at + 2).toInt() and 0xff
        if (prop <= 0 || prop >= propKinds.size || propValues[prop] == 0) return unknown(b, at, "unknown property")
        if (propKinds[prop] and (1 shl kind) == 0) fail(b, at, "the view's kind doesn't take the property")
        if (!fits(prop, value)) fail(b, at, "the value is of another kind than the property's")
        if (!setProperty(v, prop, b, at) && debug) fail(b, at, "property $prop isn't on Android yet")
        (v as VexView).state.mark(prop)
    }

    // Returns whether a value of kind [value] fits the property [prop]; a
    // dynamic colour or a gradient is taken wherever a colour is.
    fun fits(prop: Int, value: Int): Boolean =
        propValues[prop] == value || (propValues[prop] == Value.COLOR && (value == Value.DYNAMIC_COLOR || value == Value.GRADIENT))

    // Applies the set record at [at] of property [prop] to [v]; returns
    // false when this backend doesn't apply the property yet.
    fun setProperty(v: View, prop: Int, b: ByteBuffer, at: Int): Boolean {
        val state = (v as VexView).state
        val slot = ColorSlot.of(prop)
        if (slot >= 0) {
            state.color(slot).read(b, at + 16, b.get(at + 2).toInt() and 0xff)
            return applyColor(v, slot)
        }
        when (prop) {
            Prop.TEXT -> when (v) {
                is VexText -> {
                    v.plain = string(b, at)
                    v.refresh()
                }
                is VexButton -> {
                    v.title = string(b, at)
                    buttonIcon(v)
                }
                is VexField -> v.show(string(b, at))
                is VexToggle -> {
                    v.title = string(b, at)
                    v.restyle()
                }
                is VexStepper -> {
                    v.title = string(b, at)
                    v.restyle()
                }
                is VexProgress -> v.title = string(b, at)
                is VexPicker -> {
                    v.title = string(b, at)
                    v.restyle()
                }
                is VexDatePicker -> {
                    v.title = string(b, at)
                    v.restyle()
                }
                else -> return false
            }
            Prop.PLACEHOLDER -> {
                val f = v as VexField
                f.placeholder = string(b, at)
                f.refresh()
            }
            Prop.TEXT_SERIAL -> (v as VexField).textSerial = b.getLong(at + 16)
            Prop.SELECTION -> (v as VexField).select(b.getLong(at + 16), b.getLong(at + 24))
            Prop.KEYBOARD_TYPE, Prop.SUBMIT_LABEL, Prop.CAPITALIZATION, Prop.AUTOCORRECTION, Prop.SECURE, Prop.CONTENT_TYPE -> {
                val f = v as VexField
                when (prop) {
                    Prop.KEYBOARD_TYPE -> f.keyboard = b.getInt(at + 16)
                    Prop.SUBMIT_LABEL -> f.submit = b.getInt(at + 16)
                    Prop.CAPITALIZATION -> f.capitalization = b.getInt(at + 16)
                    Prop.AUTOCORRECTION -> f.correction = b.getLong(at + 16) != 0L
                    Prop.SECURE -> f.secure = b.getLong(at + 16) != 0L
                    else -> f.contentType = string(b, at)
                }
                f.inputs()
            }
            Prop.FIELD_STYLE -> {
                val f = v as VexField
                f.look = b.getInt(at + 16)
                f.refresh()
            }
            Prop.CONTENT_SIZE -> {
                val s = v as VexScroll
                s.contentWidth = b.getDouble(at + 16)
                s.contentHeight = b.getDouble(at + 24)
                s.content.requestLayout()
            }
            Prop.CONTENT_INSET -> if (v is NativeList) {
                v.setInsets(b.getDouble(at + 16), b.getDouble(at + 24), b.getDouble(at + 32), b.getDouble(at + 40))
            } else {
                val s = v as VexScroll
                for (k in 0 until 4) s.insets[k] = b.getDouble(at + 16 + 8 * k)
                s.applyInsets()
            }
            Prop.SCROLL_AXES -> (v as VexScroll).scrollAxes(b.getInt(at + 16))
            Prop.SHOWS_INDICATORS -> if (v is NativeList) {
                v.showIndicators(b.getLong(at + 16) != 0L)
            } else {
                (v as VexScroll).showIndicators(b.getLong(at + 16) != 0L)
            }
            Prop.SCROLL_ENABLED -> if (v is NativeList) v.setScrollEnabled(b.getLong(at + 16) != 0L) else (v as VexScroll).scrolls = b.getLong(at + 16) != 0L
            Prop.KEYBOARD_DISMISS -> if (v is NativeList) v.setKeyboardDismiss(b.getInt(at + 16)) else (v as VexScroll).dismiss = b.getInt(at + 16)
            Prop.LIST_STYLE -> (v as NativeList).setListStyle(b.getInt(at + 16))
            Prop.COLUMNS -> (v as NativeList).setColumns(b.getLong(at + 16).toInt())
            Prop.SCROLL_SNAP -> if (v is NativeList) v.setSnap(b.getInt(at + 16)) else (v as VexScroll).snap = b.getInt(at + 16)
            Prop.SNAP_OFFSETS -> (v as VexScroll).setSnapOffsets(if (b.getInt(at + 16) > 0) byteArray(b, at) else null)
            Prop.ROW_HEIGHT -> {
                val cell = v as VexListCell
                cell.owner?.rowHeight(cell, b.getDouble(at + 16))
            }
            Prop.TITLE -> (v as VexScreen).showTitle(string(b, at))
            Prop.TITLE_DISPLAY -> (v as VexScreen).titleDisplay = b.getInt(at + 16)
            Prop.BAR_HIDDEN -> (v as VexScreen).barHidden = b.getLong(at + 16) != 0L
            Prop.ICON, Prop.ICON_ONLY, Prop.FLUSH -> {
                val bt = v as? VexButton ?: return false
                when (prop) {
                    Prop.ICON -> bt.icon = string(b, at)
                    Prop.ICON_ONLY -> bt.iconOnly = b.getLong(at + 16) != 0L
                    else -> bt.flush = b.getLong(at + 16) != 0L
                }
                buttonIcon(bt)
                buttonBackground(bt)
            }
            Prop.CONTENT -> {
                if (b.getLong(at + 16) == 0L) return true
                // Sent before the button's other properties and its
                // insertion, so the button holding views takes its place.
                if (v !is VexButton || v.parent != null) fail(b, at, "content is set only on a button just created")
                val held = VexContentButton(v.context)
                held.vexId = v.vexId
                held.layoutParams = v.layoutParams
                held.state.mark(Prop.CONTENT)
                held.restyle()
                views[index(v.vexId)] = held
            }
            Prop.SYMBOL -> {
                val i = v as VexImage
                i.symbol = string(b, at)
                if (i.symbol.isEmpty()) i.setImageDrawable(null) else i.refreshSymbol()
            }
            Prop.IS_ON -> (v as VexToggle).let {
                it.isOn = b.getLong(at + 16) != 0L
                it.restyle()
            }
            Prop.TOGGLE_STYLE -> (v as VexToggle).let {
                it.look = b.getInt(at + 16)
                it.restyle()
            }
            Prop.VALUE, Prop.MIN_VALUE, Prop.MAX_VALUE, Prop.STEP -> {
                val x = b.getDouble(at + 16)
                when (v) {
                    is VexSlider -> when (prop) {
                        Prop.VALUE -> v.show(x)
                        Prop.MIN_VALUE -> { v.low = x; v.range() }
                        Prop.MAX_VALUE -> { v.high = x; v.range() }
                        else -> { v.stride = x; v.range() }
                    }
                    is VexStepper -> {
                        when (prop) {
                            Prop.VALUE -> v.value = x
                            Prop.MIN_VALUE -> v.low = x
                            Prop.MAX_VALUE -> v.high = x
                            else -> v.stride = x
                        }
                        v.refresh()
                    }
                    else -> return false
                }
            }
            Prop.PROGRESS -> (v as VexProgress).let {
                it.progress = b.getDouble(at + 16)
                it.restyle()
            }
            Prop.PROGRESS_STYLE -> (v as VexProgress).let {
                it.look = b.getInt(at + 16)
                it.restyle()
            }
            Prop.OPTIONS -> (v as VexPicker).let {
                it.options = strings(b, at)
                it.restyle()
            }
            Prop.SELECTED_INDEX -> (v as VexPicker).let {
                it.chosen = b.getLong(at + 16).toInt()
                it.restyle()
            }
            Prop.PICKER_STYLE -> (v as VexPicker).let {
                it.look = b.getInt(at + 16)
                it.restyle()
            }
            Prop.SHOWS_TITLE -> (v as VexPicker).let {
                it.showsTitle = b.getLong(at + 16) != 0L
                it.restyle()
            }
            Prop.DATE, Prop.MIN_DATE, Prop.MAX_DATE, Prop.DATE_COMPONENTS, Prop.DATE_PICKER_STYLE -> {
                val d = v as VexDatePicker
                when (prop) {
                    Prop.DATE -> d.date = b.getDouble(at + 16)
                    Prop.MIN_DATE -> d.minDate = b.getDouble(at + 16)
                    Prop.MAX_DATE -> d.maxDate = b.getDouble(at + 16)
                    Prop.DATE_COMPONENTS -> d.components = b.getInt(at + 16)
                    else -> d.look = b.getInt(at + 16)
                }
                d.restyle()
            }
            Prop.MENU -> setMenu(v, kindOf(v.vexId), if (b.getInt(at + 16) > 0) byteArray(b, at) else null)
            Prop.HIDDEN -> {
                v.visibility = if (b.getLong(at + 16) != 0L) View.INVISIBLE else View.VISIBLE
                if (state.shadow != null) (v.parent as? View)?.invalidate()
            }
            Prop.ENABLED -> {
                v.isEnabled = b.getLong(at + 16) != 0L
                restyleButton(v)
                if (v is VexStyled) v.restyle()
            }
            Prop.TEST_ID -> {
                val had = state.testId != null
                state.testId = TestId.resourceName(string(b, at))
                // Only a delegate this backend set is replaced.
                if (state.testId != null) v.accessibilityDelegate = TestIdDelegate else if (had) v.accessibilityDelegate = null
            }
            Prop.ACCESSIBILITY_LABEL -> {
                val label = string(b, at).ifEmpty { null }
                if (v is VexButton) {
                    v.label = label
                    buttonLabel(v)
                } else {
                    v.contentDescription = label
                    // A container with a label is read as one element, its label.
                    if (v is VexContainer) v.isScreenReaderFocusable = label != null
                }
            }
            Prop.ASSET -> if (v is VexImage) {
                v.asset = string(b, at)
                v.showAsset(v.asset)
            } else return false
            Prop.URL -> if (v is VexImage) v.takeUrl(string(b, at)) else return false
            Prop.FILE -> (v as VexImage).takeFile(string(b, at))
            Prop.LOAD_TRANSITION -> (v as VexImage).loadTransition = b.getInt(at + 16)
            Prop.IMAGE_DATA -> (v as VexImage).takeData(if (b.getInt(at + 16) > 0) byteArray(b, at) else null)
            Prop.CONTENT_MODE -> (v as VexImage).let {
                it.mode = b.getInt(at + 16)
                it.redecode()
            }
            Prop.RESIZABLE -> (v as VexImage).let {
                it.resizable = b.getLong(at + 16) != 0L
                it.redecode()
            }
            Prop.IMAGE_ALIGNMENT -> (v as VexImage).let {
                it.alignment = b.getInt(at + 16)
                it.relayout()
            }
            Prop.TILE -> (v as VexImage).let {
                it.tile = b.getInt(at + 16)
                it.redecode()
            }
            Prop.CAP_INSETS -> (v as VexImage).let {
                for (k in 0 until 4) it.caps[k] = b.getDouble(at + 16 + 8 * k)
                it.redecode()
            }
            Prop.BLEND_MODE -> (v as VexImage).let {
                it.blendMode = b.getInt(at + 16)
                it.refreshTint()
            }
            Prop.INTERPOLATION -> (v as VexImage).let {
                it.interpolation = b.getInt(at + 16)
                it.relayout()
            }
            Prop.FLIPS_FOR_RIGHT_TO_LEFT -> (v as VexImage).let {
                it.flips = b.getLong(at + 16) != 0L
                it.relayout()
            }
            Prop.ANIMATION -> (v as VexImage).let {
                it.animation = b.getInt(at + 16)
                it.refreshAnimation()
            }
            Prop.IMAGE_SCALE -> (v as VexImage).let {
                it.imageScale = b.getDouble(at + 16)
                it.redecode()
            }
            Prop.TEMPLATE -> (v as VexImage).let {
                it.templated = b.getLong(at + 16) != 0L
                it.refreshTint()
            }
            Prop.CORNER_RADIUS -> setCornerRadius(v, b.getDouble(at + 16))
            Prop.CLIP_OUTLINE -> setClipShape(v, b.getInt(at + 16))
            Prop.ALPHA -> {
                state.alpha = b.getDouble(at + 16)
                when (v) {
                    is VexButton -> v.opacity = state.alpha.toFloat()
                    is VexContentButton -> v.opacity = state.alpha.toFloat()
                    else -> v.alpha = state.alpha.toFloat()
                }
                if (state.shadow != null) (v.parent as? View)?.invalidate()
            }
            Prop.BORDER_WIDTH -> {
                state.borderWidth = b.getDouble(at + 16)
                setBorder(v, state.colorOrNull(ColorSlot.BORDER)?.resolve() ?: 0, state.borderWidth)
            }
            Prop.SHADOW_RADIUS -> {
                state.shadowRadius = b.getDouble(at + 16)
                updateShadow(v)
            }
            Prop.SHADOW_OFFSET -> {
                state.shadowX = b.getDouble(at + 16)
                state.shadowY = b.getDouble(at + 24)
            }
            Prop.SCALE, Prop.ROTATION, Prop.TILT, Prop.PERSPECTIVE, Prop.ANCHOR -> {
                when (prop) {
                    Prop.SCALE -> {
                        state.scaleX = b.getDouble(at + 16)
                        state.scaleY = b.getDouble(at + 24)
                    }
                    Prop.ROTATION -> state.rotation = b.getDouble(at + 16)
                    Prop.TILT -> {
                        state.tiltX = b.getDouble(at + 16)
                        state.tiltY = b.getDouble(at + 24)
                    }
                    Prop.PERSPECTIVE -> state.perspective = b.getDouble(at + 16)
                    else -> {
                        state.anchorX = b.getDouble(at + 16)
                        state.anchorY = b.getDouble(at + 24)
                    }
                }
                applyTransform(v)
            }
            Prop.BUTTON_STYLE, Prop.ROLE, Prop.BUTTON_RADIUS -> {
                val bt = buttonOf(v) ?: return false
                when (prop) {
                    Prop.BUTTON_STYLE -> bt.look = b.getInt(at + 16)
                    Prop.ROLE -> bt.role = b.getInt(at + 16)
                    else -> bt.radius = b.getDouble(at + 16)
                }
                restyleButton(v)
            }
            Prop.FONT_SIZE, Prop.FONT_WEIGHT, Prop.FONT_DESIGN, Prop.ITALIC, Prop.FONT_FAMILY -> {
                if (v !is VexFont) return false
                when (prop) {
                    Prop.FONT_SIZE -> v.fontSize = b.getDouble(at + 16)
                    Prop.FONT_WEIGHT -> v.fontWeight = b.getLong(at + 16).toInt()
                    Prop.FONT_DESIGN -> v.fontDesign = b.getLong(at + 16).toInt()
                    Prop.ITALIC -> v.italic = b.getLong(at + 16) != 0L
                    else -> v.family = string(b, at)
                }
                when (v) {
                    is VexText -> v.refresh()
                    is VexButton -> {
                        styleText(v)
                        buttonIcon(v)
                        buttonBackground(v)
                    }
                    is TextView -> styleText(v)
                    is VexStyled -> v.restyle()
                    is VexImage -> v.refreshSymbol()
                }
            }
            Prop.LINE_LIMIT -> {
                val n = b.getLong(at + 16)
                (v as TextView).maxLines = if (n > 0) n.toInt() else Int.MAX_VALUE
            }
            Prop.TEXT_ALIGNMENT -> {
                val t = v as VexText
                t.alignment = b.getInt(at + 16)
                t.textAlignment = when (t.alignment) {
                    TextAlignmentCase.CENTER -> View.TEXT_ALIGNMENT_CENTER
                    TextAlignmentCase.TRAILING -> View.TEXT_ALIGNMENT_VIEW_END
                    else -> View.TEXT_ALIGNMENT_VIEW_START
                }
            }
            Prop.TRUNCATION -> {
                val t = v as VexText
                t.truncation = b.getInt(at + 16)
                t.ellipsize = when (t.truncation) {
                    TruncationCase.HEAD -> TextUtils.TruncateAt.START
                    TruncationCase.MIDDLE -> TextUtils.TruncateAt.MIDDLE
                    else -> TextUtils.TruncateAt.END
                }
            }
            Prop.SELECTABLE -> {
                val t = v as VexText
                val clickable = t.isClickable
                t.setTextIsSelectable(b.getLong(at + 16) != 0L)
                // Selection makes a label clickable; only a tap handler does here.
                t.isClickable = clickable
                t.isLongClickable = t.isTextSelectable
            }
            Prop.SPANS -> {
                val t = v as VexText
                t.spans = if (b.getInt(at + 16) > 0) byteArray(b, at) else null
                t.refresh()
            }
            Prop.OUTLINE, Prop.OUTLINE_RADIUS, Prop.STROKE_WIDTH -> {
                val s = v as? VexShape ?: return false
                when (prop) {
                    Prop.OUTLINE -> s.outline = b.getInt(at + 16)
                    Prop.OUTLINE_RADIUS -> s.outlineRadius = b.getDouble(at + 16)
                    else -> {
                        state.borderWidth = b.getDouble(at + 16)
                        s.paint.strokeWidth = (state.borderWidth * s.resources.displayMetrics.density).toFloat()
                    }
                }
                s.redraw()
            }
            else -> return false
        }
        return true
    }

    // Applies the colour in [slot] of [v]'s state to the view; returns false
    // when the view doesn't take it on this backend.
    private fun applyColor(v: View, slot: Int): Boolean {
        val state = (v as VexView).state
        val src = state.color(slot)
        val c = src.resolve()
        val density = v.resources.displayMetrics.density
        when (slot) {
            ColorSlot.BACKGROUND -> {
                setBackground(v, c)
                if (buttonOf(v) == null && v !is VexShape && (src.gradient != null || v.background is VexPaint)) {
                    paintOf(v).setGradient(src.gradient, density)
                }
            }
            ColorSlot.COLOR -> when (v) {
                is VexText -> {
                    setTextColor(v, if (src.gradient != null) Color.BLACK else c)
                    v.setGradient(src.gradient)
                }
                is TextView -> setTextColor(v, c)
                is VexImage -> v.refreshSymbol()
                is VexStyled -> v.restyle()
                else -> return false
            }
            ColorSlot.BORDER -> setBorder(v, c, state.borderWidth)
            ColorSlot.SHADOW -> updateShadow(v)
            ColorSlot.TINT -> {
                setTint(v, c)
                if (v is VexText && v.spans != null) v.refresh()
            }
            ColorSlot.FILL -> (v as VexShape).paint.let {
                it.fill = c
                it.setGradient(src.gradient, density)
            }
            ColorSlot.STROKE -> (v as VexShape).paint.stroke = c
            ColorSlot.BLEND -> (v as VexImage).refreshTint()
        }
        return true
    }

    private fun event(b: ByteBuffer, at: Int, id: Int) {
        val v = live(b, at, id)
        val kind = b.getInt(at + 12)
        if (kind <= 0 || kind >= eventKinds.size) return unknown(b, at, "unknown event kind")
        if (id == 0) return
        val viewKind = kindOf(id)
        if (eventKinds[kind] and (1 shl viewKind) == 0) fail(b, at, "the view's kind doesn't send the event")
        val on = b.get(at + 3).toInt() and 1 != 0
        val i = index(id)
        events[i] = if (on) events[i] or (1 shl kind) else events[i] and (1 shl kind).inv()
        Events.switch(v, viewKind, kind, on)
    }

    // Returns the colour the semantic colour [s] stands for in the views'
    // theme. Surfaces and fills are the label colour laid over the
    // background at a low opacity, and the separator the label colour at a
    // fixed one, since the platform's themes have no such colours.
    fun semantic(s: Int): Int {
        val c = context!!
        return when (s) {
            SemanticColor.LABEL -> attr(c, android.R.attr.textColorPrimary)
            SemanticColor.SECONDARY_LABEL -> attr(c, android.R.attr.textColorSecondary)
            SemanticColor.TERTIARY_LABEL -> attr(c, android.R.attr.textColorTertiary)
            SemanticColor.BACKGROUND -> attr(c, android.R.attr.colorBackground)
            SemanticColor.GROUPED_BACKGROUND -> tone(c, 4)
            SemanticColor.SURFACE, SemanticColor.GROUPED_SURFACE -> tone(c, if (night) 10 else 6)
            SemanticColor.FILL -> tone(c, if (night) 18 else 12)
            SemanticColor.SEPARATOR -> (attr(c, android.R.attr.textColorPrimary) and 0xffffff) or (0x1F shl 24)
            SemanticColor.ACCENT -> if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                c.getColor(if (night) android.R.color.system_accent1_200 else android.R.color.system_accent1_600)
            } else {
                attr(c, android.R.attr.colorAccent)
            }
            SemanticColor.ON_ACCENT -> if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S && night) {
                c.getColor(android.R.color.system_accent1_800)
            } else {
                Color.WHITE
            }
            SemanticColor.ERROR -> attr(c, android.R.attr.colorError)
            SemanticColor.SUCCESS -> if (night) 0xFF81C784.toInt() else 0xFF2E7D32.toInt()
            SemanticColor.WARNING -> if (night) 0xFFFFB74D.toInt() else 0xFFE65100.toInt()
            else -> Color.TRANSPARENT
        }
    }

    // The colours of theme attributes, read once per appearance: a styled
    // attribute lookup is costly and colours are resolved often.
    private val attrs = HashMap<Int, Int>()

    // Returns the colour of the theme attribute [a] of [c], the default
    // colour of a state list, or magenta when the theme has none.
    private fun attr(c: Context, a: Int): Int = attrs.getOrPut(a) {
        val t = c.obtainStyledAttributes(intArrayOf(a))
        try {
            t.getColor(0, Color.MAGENTA)
        } finally {
            t.recycle()
        }
    }

    // Returns the label colour laid over the background at [percent].
    private fun tone(c: Context, percent: Int): Int {
        val bg = attr(c, android.R.attr.colorBackground)
        val fg = attr(c, android.R.attr.textColorPrimary)
        fun mix(shift: Int): Int {
            val f = (fg shr shift) and 0xff
            val g = (bg shr shift) and 0xff
            return (g + (f - g) * percent / 100) shl shift
        }
        return (0xff shl 24) or mix(16) or mix(8) or mix(0)
    }

    // Applies the colours that follow light and dark again for the
    // configuration of [base], after the appearance switched.
    fun configurationChanged(base: Context) {
        context = themed(base)
        attrs.clear()
        Precomputed.clear()
        for (i in ids.indices) {
            val v = views[i] ?: continue
            val state = (v as VexView).state
            restyleButton(v)
            if (v is VexText) v.setLinkTextColor(state.tint ?: semantic(SemanticColor.ACCENT))
            if (v is VexShape && state.colorOrNull(ColorSlot.FILL) == null) v.paint.fill = semantic(SemanticColor.LABEL)
            if (v is VexText && state.colorOrNull(ColorSlot.COLOR) == null) v.setTextColor(semantic(SemanticColor.LABEL))
            for (slot in 0 until ColorSlot.COUNT) {
                if (state.colorOrNull(slot)?.varies == true) applyColor(v, slot)
            }
            if (v is VexText && v.spans != null) v.refresh()
            if (v is NativeList) v.restyle()
            if (v is VexScreen) v.restyle()
        }
    }

    // Returns the views' themed context.
    fun context(): Context = context!!

    fun release() {
        // Views that go report nothing, such as a focused field's blur.
        applying = true
        for (i in ids.indices) {
            val v = views[i] ?: continue
            if (v is VexScroll) v.stop()
            if (v is NativeList) v.release()
            if (v is VexPlatform) v.destroy()
            (v.parent as? ViewGroup)?.removeView(v)
        }
        pendingPlatforms.clear()
        applying = false
        Navigation.release()
        changedStacks.clear()
        views = arrayOfNulls(64)
        ids = IntArray(64)
        kinds = IntArray(64)
        events = IntArray(64)
        interned.clear()
        root = null
        keyboards = true
        scrollAnimations = true
        if (framePosted) Choreographer.getInstance().removeFrameCallback(frameCallback)
        framePosted = false
        handler.removeCallbacks(collectIdle)
        periodNanos = 0L
        Measure.release()
    }
}
