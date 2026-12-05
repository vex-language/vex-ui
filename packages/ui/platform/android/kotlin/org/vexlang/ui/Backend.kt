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
    // buffer, one after another.
    fun apply(length: Int) {
        if (length <= 0) return
        val b = Native.patch
        var pos = 0
        applying = true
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
                pos += size
            }
        } finally {
            applying = false
        }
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

    private fun byteArray(b: ByteBuffer, at: Int): ByteArray {
        val n = b.getInt(at + 16)
        val out = ByteArray(n)
        for (k in 0 until n) out[k] = b.get(at + 20 + k)
        return out
    }

    private fun applyRecord(b: ByteBuffer, at: Int) {
        val op = b.getShort(at).toInt() and 0xffff
        val id = b.getInt(at + 8)
        when (op) {
            Op.CREATE -> create(b, at, id, b.getInt(at + 12))
            Op.DESTROY -> {
                val v = live(b, at, id)
                (v.parent as? ViewGroup)?.removeView(v)
                forget(v)
            }
            Op.INSERT, Op.MOVE -> place(b, at, op, id, b.getInt(at + 12), b.getInt(at + 16))
            Op.SET -> set(b, at, id)
            Op.FRAME -> frame(live(b, at, id), b.getDouble(at + 16), b.getDouble(at + 24), b.getDouble(at + 32), b.getDouble(at + 40))
            Op.EVENT -> event(b, at, id)
            Op.INTERN -> interned[b.getInt(at + 12)] = string(b, at)
            Op.COMMAND -> command(b, at, id, b.getInt(at + 12))
            else -> unknown(b, at, "unknown op")
        }
    }

    private fun command(b: ByteBuffer, at: Int, id: Int, command: Int) {
        if (command != Command.OPEN_URL) {
            if (command == Command.FOCUS || command == Command.BLUR || command == Command.SCROLL_TO) {
                live(b, at, id)
                return
            }
            return unknown(b, at, "unknown command")
        }
        val value = b.get(at + 2).toInt() and 0xff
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
            Kind.IMAGE -> VexImage(c).also {
                it.scaleType = android.widget.ImageView.ScaleType.FIT_CENTER
                it.isClickable = false
            }
            Kind.DEBUG_BADGE -> VexBadge(c)
            Kind.SHAPE -> VexShape(c).also { it.paint.fill = semantic(SemanticColor.LABEL) }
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
        if (kind == Kind.PLATFORM) fail(b, at, "platform views need a factory, and none is registered")
        var k = kind
        val v = make(kind) ?: run {
            if (kind in 1..Kind.TEXT_EDITOR) fail(b, at, "native kind $kind isn't on Android yet")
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

    private fun forget(v: View) {
        if (v is VexContainer) {
            for (c in 0 until v.childCount) forget(v.getChildAt(c))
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

    private fun place(b: ByteBuffer, at: Int, op: Int, id: Int, parentId: Int, anchor: Int) {
        val child = live(b, at, id)
        val parent = live(b, at, parentId) as? VexContainer ?: fail(b, at, "the parent's kind takes no children")
        val kind = kindOf(parentId)
        if (kind != Kind.CONTAINER && kind != Kind.SCROLL) fail(b, at, "the parent's kind takes no children")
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
        if (prop < 64) (v as VexView).state.props = v.state.props or (1L shl prop)
    }

    // Returns whether a value of kind [value] fits the property [prop]; a
    // dynamic colour is taken wherever a colour is.
    fun fits(prop: Int, value: Int): Boolean =
        propValues[prop] == value || (propValues[prop] == Value.COLOR && value == Value.DYNAMIC_COLOR)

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
                    v.text = string(b, at)
                    buttonLabel(v)
                }
                else -> return false
            }
            Prop.HIDDEN -> {
                v.visibility = if (b.getLong(at + 16) != 0L) View.INVISIBLE else View.VISIBLE
                if (state.shadow != null) (v.parent as? View)?.invalidate()
            }
            Prop.ENABLED -> {
                v.isEnabled = b.getLong(at + 16) != 0L
                if (v is VexButton) buttonBackground(v)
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
                val res = drawableId(v.context, v.asset)
                if (res != 0) v.setImageResource(res) else v.setImageDrawable(null)
            } else return false
            Prop.URL -> if (v is VexImage) v.url = string(b, at) else return false
            Prop.CORNER_RADIUS -> setCornerRadius(v, b.getDouble(at + 16))
            Prop.CLIP_OUTLINE -> setClipShape(v, b.getInt(at + 16))
            Prop.ALPHA -> {
                state.alpha = b.getDouble(at + 16)
                if (v is VexButton) v.opacity = state.alpha.toFloat() else v.alpha = state.alpha.toFloat()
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
            Prop.BUTTON_STYLE, Prop.ROLE, Prop.BUTTON_RADIUS -> {
                if (v !is VexButton) return false
                when (prop) {
                    Prop.BUTTON_STYLE -> v.look = b.getInt(at + 16)
                    Prop.ROLE -> v.role = b.getInt(at + 16)
                    else -> v.radius = b.getDouble(at + 16)
                }
                buttonBackground(v)
            }
            Prop.FONT_SIZE, Prop.FONT_WEIGHT, Prop.FONT_DESIGN, Prop.ITALIC, Prop.FONT_FAMILY -> {
                if (v !is VexFont || v !is TextView) return false
                when (prop) {
                    Prop.FONT_SIZE -> v.fontSize = b.getDouble(at + 16)
                    Prop.FONT_WEIGHT -> v.fontWeight = b.getLong(at + 16).toInt()
                    Prop.FONT_DESIGN -> v.fontDesign = b.getLong(at + 16).toInt()
                    Prop.ITALIC -> v.italic = b.getLong(at + 16) != 0L
                    else -> v.family = string(b, at)
                }
                if (v is VexText) v.refresh() else styleText(v)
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
        val c = state.color(slot).resolve()
        when (slot) {
            ColorSlot.BACKGROUND -> setBackground(v, c)
            ColorSlot.COLOR -> {
                if (v !is TextView) return v is VexImage
                setTextColor(v, c)
            }
            ColorSlot.BORDER -> setBorder(v, c, state.borderWidth)
            ColorSlot.SHADOW -> updateShadow(v)
            ColorSlot.TINT -> {
                setTint(v, c)
                if (v is VexText && v.spans != null) v.refresh()
            }
            ColorSlot.FILL -> (v as VexShape).paint.fill = c
            ColorSlot.STROKE -> (v as VexShape).paint.stroke = c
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
            if (v is VexButton) buttonBackground(v)
            if (v is VexText) v.setLinkTextColor(state.tint ?: semantic(SemanticColor.ACCENT))
            if (v is VexShape && state.colorOrNull(ColorSlot.FILL) == null) v.paint.fill = semantic(SemanticColor.LABEL)
            if (v is VexText && state.colorOrNull(ColorSlot.COLOR) == null) v.setTextColor(semantic(SemanticColor.LABEL))
            for (slot in 0 until ColorSlot.COUNT) {
                if (state.colorOrNull(slot)?.varies == true) applyColor(v, slot)
            }
            if (v is VexText && v.spans != null) v.refresh()
        }
    }

    // Returns the views' themed context.
    fun context(): Context = context!!

    fun release() {
        for (i in ids.indices) {
            val v = views[i] ?: continue
            (v.parent as? ViewGroup)?.removeView(v)
        }
        views = arrayOfNulls(64)
        ids = IntArray(64)
        kinds = IntArray(64)
        events = IntArray(64)
        interned.clear()
        root = null
        if (framePosted) Choreographer.getInstance().removeFrameCallback(frameCallback)
        framePosted = false
        handler.removeCallbacks(collectIdle)
        periodNanos = 0L
        Measure.release()
    }
}
