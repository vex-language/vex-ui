package org.vexlang.ui

import android.annotation.SuppressLint
import android.content.Context
import android.content.res.ColorStateList
import android.graphics.Color
import android.graphics.Outline
import android.graphics.Typeface
import android.graphics.drawable.ColorDrawable
import android.graphics.drawable.Drawable
import android.graphics.drawable.GradientDrawable
import android.graphics.drawable.LayerDrawable
import android.graphics.drawable.RippleDrawable
import android.os.Build
import android.text.TextUtils
import android.util.TypedValue
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup
import android.view.ViewOutlineProvider
import android.widget.Button
import android.widget.ImageView
import android.widget.TextView

// A backend view, which holds its full native id.
internal interface VexView {
    var vexId: Int
}

// The frame of a backend view inside its native parent, in pixels.
internal class Frame(var x: Int, var y: Int, width: Int, height: Int) : ViewGroup.LayoutParams(width, height)

// A view that holds children at the frames Vex gives them and decides
// nothing about their layout.
internal open class VexContainer(context: Context) : ViewGroup(context), VexView {
    override var vexId = 0

    init {
        clipChildren = false
        clipToPadding = false
    }

    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
        setMeasuredDimension(MeasureSpec.getSize(widthMeasureSpec), MeasureSpec.getSize(heightMeasureSpec))
        for (i in 0 until childCount) {
            val child = getChildAt(i)
            val f = child.layoutParams as Frame
            child.measure(
                MeasureSpec.makeMeasureSpec(f.width, MeasureSpec.EXACTLY),
                MeasureSpec.makeMeasureSpec(f.height, MeasureSpec.EXACTLY),
            )
        }
    }

    override fun onLayout(changed: Boolean, l: Int, t: Int, r: Int, b: Int) {
        for (i in 0 until childCount) {
            val child = getChildAt(i)
            val f = child.layoutParams as Frame
            child.layout(f.x, f.y, f.x + f.width, f.y + f.height)
        }
    }

    override fun generateDefaultLayoutParams(): LayoutParams = Frame(0, 0, 0, 0)

    override fun generateLayoutParams(p: LayoutParams): LayoutParams = Frame(0, 0, p.width.coerceAtLeast(0), p.height.coerceAtLeast(0))

    override fun checkLayoutParams(p: LayoutParams?): Boolean = p is Frame

    override fun shouldDelayChildPressedState(): Boolean = false

    // The button taking the current gesture through its grown touch area.
    private var target: View? = null

    // Gives a gesture that goes down outside every child but within the
    // grown touch area of a button to that button, at the nearest point of
    // its frame.
    override fun dispatchTouchEvent(e: MotionEvent): Boolean {
        if (e.actionMasked == MotionEvent.ACTION_DOWN) target = touchTarget(e.x, e.y)
        val t = target ?: return super.dispatchTouchEvent(e)
        if (e.actionMasked == MotionEvent.ACTION_UP || e.actionMasked == MotionEvent.ACTION_CANCEL) target = null
        val moved = MotionEvent.obtain(e)
        moved.setLocation(
            (e.x - t.left).coerceIn(0f, t.width - 1f),
            (e.y - t.top).coerceIn(0f, t.height - 1f),
        )
        val handled = t.dispatchTouchEvent(moved)
        moved.recycle()
        return handled
    }

    // Returns the button whose touch area, grown evenly to 48 dp a side
    // within this view's bounds, holds ([x], [y]), or null when a child's
    // frame holds it, as the later sibling on top takes the touch first.
    private fun touchTarget(x: Float, y: Float): View? {
        val min = 48 * resources.displayMetrics.density
        for (i in childCount - 1 downTo 0) {
            val c = getChildAt(i)
            if (c.visibility != VISIBLE) continue
            if (x >= c.left && x < c.right && y >= c.top && y < c.bottom) return null
            if (c !is VexButton || !c.isEnabled) continue
            val dx = maxOf(0f, (min - c.width) / 2)
            val dy = maxOf(0f, (min - c.height) / 2)
            if (x >= c.left - dx && x < c.right + dx && y >= c.top - dy && y < c.bottom + dy) return c
        }
        return null
    }
}

// The view of id 0, which fills the window, system bars included, and
// tells the host when its size changes.
internal class VexRootView(context: Context) : VexContainer(context) {
    // Called with the new size in pixels before the children are measured.
    var onResize: ((Int, Int) -> Unit)? = null
    private var lastWidth = -1
    private var lastHeight = -1

    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
        val w = MeasureSpec.getSize(widthMeasureSpec)
        val h = MeasureSpec.getSize(heightMeasureSpec)
        if (w != lastWidth || h != lastHeight) {
            lastWidth = w
            lastHeight = h
            onResize?.invoke(w, h)
        }
        super.onMeasure(widthMeasureSpec, heightMeasureSpec)
    }
}

// A backend view that draws text in a font of its own.
internal interface VexFont {
    var fontSize: Double
    var fontWeight: Int
    var fontDesign: Int
}

// A label.
internal class VexText(context: Context) : TextView(context), VexView, VexFont {
    override var vexId = 0
    override var fontSize = 16.0
    override var fontWeight = 400
    override var fontDesign = 0
}

// A button, its look drawn by the backend from its style, tint and shape,
// its title centred in its frame.
internal class VexButton(context: Context) : Button(context, null, 0, 0), VexView, VexFont {
    override var vexId = 0
    override var fontSize = 16.0
    override var fontWeight = 400
    override var fontDesign = 0
    // The buttonStyle case.
    var look = ButtonStyleCase.AUTOMATIC
    // The role case.
    var role = RoleCase.NORMAL
    // The colours set on the button, or null for the look's own.
    var titleColor: Int? = null
    var tint: Int? = null
    // The colour set as the button's background, drawn under its look.
    var fill: Int? = null
    // The corner radius of the looks that draw a shape, in dp; NaN for the
    // platform's capsule.
    var radius = Double.NaN
    // The label set for assistive technologies, or null for the title.
    var label: String? = null

    init {
        isClickable = true
        isFocusable = true
        gravity = Gravity.CENTER
    }

    // Sizes a ripple drawn on the parent to reach the parent's farthest
    // corner, so it fills the parent's shape.
    override fun onLayout(changed: Boolean, left: Int, top: Int, right: Int, bottom: Int) {
        super.onLayout(changed, left, top, right, bottom)
        val ripple = background as? RippleDrawable ?: return
        val p = parent as? View
        if (!projects(this) || p == null) return
        val cx = left + (right - left) / 2.0
        val cy = top + (bottom - top) / 2.0
        val dx = maxOf(cx, p.width - cx)
        val dy = maxOf(cy, p.height - cy)
        ripple.radius = kotlin.math.ceil(kotlin.math.hypot(dx, dy)).toInt()
    }
}

// An image, scaled to fit its frame.
internal class VexImage(context: Context) : ImageView(context), VexView {
    override var vexId = 0
    var url = ""
}

// The outline a view is clipped to: a clipOutline case and the radius of
// its rounded rectangle, in pixels.
internal class VexOutline(var shape: Int, var radius: Float) : ViewOutlineProvider() {
    override fun getOutline(view: View, outline: Outline) {
        if (shape == ClipOutlineCase.NONE) return BACKGROUND.getOutline(view, outline)
        outlineOf(shape, radius, view.width, view.height, outline)
    }
}

// Sets [outline] to the clipOutline case [shape] in a [w] by [h] frame, a
// rounded rectangle's radius kept to half the shorter side.
private fun outlineOf(shape: Int, radius: Float, w: Int, h: Int, outline: Outline) {
    val half = minOf(w, h) / 2f
    when (shape) {
        ClipOutlineCase.ROUNDED_RECTANGLE -> outline.setRoundRect(0, 0, w, h, minOf(radius, half))
        ClipOutlineCase.CAPSULE -> outline.setRoundRect(0, 0, w, h, half)
        ClipOutlineCase.CIRCLE -> {
            val d = minOf(w, h)
            val l = (w - d) / 2
            val t = (h - d) / 2
            outline.setOval(l, t, l + d, t + d)
        }
        else -> outline.setRect(0, 0, w, h)
    }
}

// Returns the clipOutline case [v] is clipped to.
internal fun clipShape(v: View): Int = (v.outlineProvider as? VexOutline)?.shape ?: ClipOutlineCase.NONE

// Returns the outline provider of [v] that holds its clip, made on first use.
private fun clipOf(v: View): VexOutline =
    v.outlineProvider as? VexOutline ?: VexOutline(ClipOutlineCase.NONE, 0f).also { v.outlineProvider = it }

// Clips [v] to the clipOutline case [shape], or stops clipping it for none.
internal fun setClipShape(v: View, shape: Int) {
    clipOf(v).shape = shape
    v.invalidateOutline()
    v.clipToOutline = shape != ClipOutlineCase.NONE
    if (v is VexButton) buttonBackground(v)
}

// Sets the radius of the rounded rectangle [v] is clipped to by
// clipOutline to [radius] dp.
internal fun setCornerRadius(v: View, radius: Double) {
    clipOf(v).radius = (radius * v.resources.displayMetrics.density).toFloat()
    v.invalidateOutline()
    if (v is VexButton) buttonBackground(v)
}

// Sets the background of [v] to [color]; a button draws it under its look.
internal fun setBackground(v: View, color: Int) {
    if (v is VexButton) {
        v.fill = color
        buttonBackground(v)
    } else {
        v.setBackgroundColor(color)
    }
}

// Sets the text colour of [v] to [color].
internal fun setTextColor(v: View, color: Int) {
    if (v !is TextView) return
    if (v is VexButton) {
        v.titleColor = color
        buttonBackground(v)
    } else {
        v.setTextColor(color)
    }
}

// Returns [color] with its alpha scaled by [percent].
private fun fade(color: Int, percent: Int): Int = (color and 0xffffff) or (((color ushr 24) * percent / 100) shl 24)

// Returns a state list of [color] when enabled and at 38% when disabled.
private fun dimmed(color: Int): ColorStateList =
    ColorStateList(arrayOf(intArrayOf(-android.R.attr.state_enabled), intArrayOf()), intArrayOf(fade(color, 38), color))

// Returns whether the look [look] draws a shape.
private fun shaped(look: Int): Boolean =
    look == ButtonStyleCase.AUTOMATIC || look == ButtonStyleCase.TINTED ||
        look == ButtonStyleCase.FILLED || look == ButtonStyleCase.OUTLINED

// Returns a drawable of the button's shape: its clip outline when it has
// one, else for the looks with a shape a rounded rectangle of its radius or
// a capsule, else its frame.
private fun shapeOf(v: VexButton): GradientDrawable {
    val g = GradientDrawable()
    val density = v.resources.displayMetrics.density
    when (clipShape(v)) {
        ClipOutlineCase.NONE -> if (shaped(v.look) || v.look == ButtonStyleCase.TEXT) {
            // A radius past half the shorter side draws a capsule.
            g.cornerRadius = if (v.radius.isNaN()) 10000f else (v.radius * density).toFloat()
        }
        ClipOutlineCase.CIRCLE -> g.shape = GradientDrawable.OVAL
        ClipOutlineCase.CAPSULE -> g.cornerRadius = 10000f
        ClipOutlineCase.ROUNDED_RECTANGLE -> g.cornerRadius = (v.outlineProvider as VexOutline).radius
    }
    return g
}

// Returns whether the ripple of [v] is drawn on its nearest ancestor with
// a background, so it follows that ancestor's shape: a plain button with
// no background or clip shape of its own, such as one inside a shaped
// background.
private fun projects(v: VexButton): Boolean =
    v.look == ButtonStyleCase.PLAIN && v.fill == null && clipShape(v) == ClipOutlineCase.NONE

// Draws the button's look: its background colour, the look's shape in the
// tint, the title colour, and a ripple bounded by the shape for its pressed
// and focused states.
internal fun buttonBackground(v: VexButton) {
    val density = v.resources.displayMetrics.density
    val accent = v.tint ?: Backend.semantic(if (v.role == RoleCase.DESTRUCTIVE) SemanticColor.ERROR else SemanticColor.ACCENT)
    val look = v.look
    val ink = v.titleColor ?: when (look) {
        ButtonStyleCase.PLAIN -> Backend.semantic(SemanticColor.LABEL)
        ButtonStyleCase.AUTOMATIC, ButtonStyleCase.FILLED -> Backend.semantic(SemanticColor.ON_ACCENT)
        else -> accent
    }
    v.setTextColor(dimmed(ink))
    val enabled = v.isEnabled
    val layers = ArrayList<Drawable>(2)
    v.fill?.let { layers.add(ColorDrawable(if (enabled) it else fade(it, 38))) }
    if (shaped(look)) {
        val shape = shapeOf(v)
        val color = when (look) {
            ButtonStyleCase.TINTED -> fade(accent, 16)
            ButtonStyleCase.OUTLINED -> Color.TRANSPARENT
            else -> accent
        }
        shape.setColor(if (enabled) color else fade(color, 38))
        if (look == ButtonStyleCase.OUTLINED) {
            shape.setStroke(maxOf(1, Math.round(density)), if (enabled) accent else fade(accent, 38))
        }
        layers.add(shape)
    }
    val content = when (layers.size) {
        0 -> null
        1 -> layers[0]
        else -> LayerDrawable(layers.toTypedArray())
    }
    val mask = if (projects(v)) null else shapeOf(v).apply { setColor(Color.WHITE) }
    v.background = RippleDrawable(ColorStateList.valueOf(fade(ink, 16)), content, mask)
    v.requestLayout()
    val h = ((if (shaped(look)) 24 else 12) * density).toInt()
    val pv = ((if (look == ButtonStyleCase.PLAIN) 6 else 10) * density).toInt()
    v.setPadding(h, pv, h, pv)
    v.minHeight = if (look == ButtonStyleCase.PLAIN) 0 else (40 * density).toInt()
}

// Gives a button its defaults, the same for drawn and sizing buttons.
internal fun buttonDefaults(v: VexButton) {
    v.isAllCaps = false
    v.minWidth = 0
    v.minimumWidth = 0
    v.minimumHeight = 0
    v.includeFontPadding = false
    v.stateListAnimator = null
    buttonBackground(v)
    styleText(v, v.fontSize, v.fontWeight, false, v.fontDesign)
}

// Reads [v] to assistive technologies as its label set, else its title.
internal fun buttonLabel(v: VexButton) {
    v.contentDescription = v.label ?: v.text?.toString()?.ifEmpty { null }
}

// Sets the state assistive technologies read after the role and label of
// [v], such as "on" or "50 percent", or none for null; API 30 and later,
// where the platform reads it.
internal fun setStateDescription(v: View, state: CharSequence?) {
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) v.stateDescription = state
}

// Returns the drawable resource of the app named [name], or 0: the name
// as it is, else lowercased with characters a resource name can't hold as
// underscores, so VexMark finds vexmark.
@SuppressLint("DiscouragedApi")
internal fun drawableId(context: Context, name: String): Int {
    if (name.isEmpty()) return 0
    val res = context.resources
    val id = res.getIdentifier(name, "drawable", context.packageName)
    if (id != 0) return id
    val normal = name.lowercase().replace(Regex("[^a-z0-9_]"), "_")
    return res.getIdentifier(normal, "drawable", context.packageName)
}

// The band reading DEBUG across the top trailing corner of its bounds,
// clipped to them; it takes no touches, so they reach the views below.
internal class VexBadge(context: Context) : ViewGroup(context), VexView {
    override var vexId = 0
    private val band = TextView(context)

    init {
        val density = resources.displayMetrics.density
        band.text = "DEBUG"
        band.setTextColor(Color.WHITE)
        band.setTextSize(TypedValue.COMPLEX_UNIT_PX, 9 * density)
        band.typeface = Typeface.create(Typeface.DEFAULT, 700, false)
        band.letterSpacing = 0.1f
        band.gravity = Gravity.CENTER
        band.includeFontPadding = false
        band.setBackgroundColor(Color.argb(0xD9, 0xEF, 0x44, 0x44))
        band.importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO
        addView(band)
        isClickable = false
        isFocusable = false
    }

    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
        val w = MeasureSpec.getSize(widthMeasureSpec)
        val h = MeasureSpec.getSize(heightMeasureSpec)
        setMeasuredDimension(w, h)
        val density = resources.displayMetrics.density
        band.measure(
            MeasureSpec.makeMeasureSpec(((w + h) * 1.5f).toInt(), MeasureSpec.EXACTLY),
            MeasureSpec.makeMeasureSpec((18 * density).toInt(), MeasureSpec.EXACTLY),
        )
    }

    // Lays the band at 45 degrees, its centre 25 dp in from the top and
    // trailing edges.
    override fun onLayout(changed: Boolean, l: Int, t: Int, r: Int, b: Int) {
        val density = resources.displayMetrics.density
        val rtl = layoutDirection == View.LAYOUT_DIRECTION_RTL
        val inset = 25 * density
        val cx = if (rtl) inset else (r - l) - inset
        val cy = inset
        val bw = band.measuredWidth
        val bh = band.measuredHeight
        val left = (cx - bw / 2f).toInt()
        val top = (cy - bh / 2f).toInt()
        band.layout(left, top, left + bw, top + bh)
        band.pivotX = bw / 2f
        band.pivotY = bh / 2f
        band.rotation = if (rtl) -45f else 45f
    }
}

private val typefaces = HashMap<Int, Typeface>()

// Returns the system typeface of [design] (standard 0, serif 1, rounded 2,
// monospaced 3) at [weight], 100 to 900.
internal fun typeface(design: Int, weight: Int, italic: Boolean): Typeface {
    val key = (design shl 16) or (weight shl 1) or (if (italic) 1 else 0)
    return typefaces.getOrPut(key) {
        val family = when (design) {
            1 -> "serif"
            3 -> "monospace"
            else -> "sans-serif"
        }
        Typeface.create(Typeface.create(family, Typeface.NORMAL), weight.coerceIn(1, 1000), italic)
    }
}

// Sets the font of [v] to [size] dp at [weight] in [design], in pixels so
// the system's font scale isn't applied on top of the core's.
internal fun styleText(v: TextView, size: Double, weight: Int, italic: Boolean, design: Int) {
    val density = v.resources.displayMetrics.density
    v.setTextSize(TypedValue.COMPLEX_UNIT_PX, (size * density).toFloat())
    v.typeface = typeface(design, weight, italic)
}

// Gives a label its defaults, the same for drawn and sizing labels.
internal fun labelDefaults(v: VexText) {
    v.includeFontPadding = false
    v.ellipsize = TextUtils.TruncateAt.END
    v.gravity = Gravity.START or Gravity.TOP
    v.textAlignment = View.TEXT_ALIGNMENT_VIEW_START
    styleText(v, v.fontSize, v.fontWeight, false, v.fontDesign)
}
