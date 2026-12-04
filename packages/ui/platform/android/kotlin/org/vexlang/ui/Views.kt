package org.vexlang.ui

import android.annotation.SuppressLint
import android.content.Context
import android.content.res.ColorStateList
import android.graphics.Color
import android.graphics.Outline
import android.graphics.Typeface
import android.graphics.drawable.ColorDrawable
import android.graphics.drawable.RippleDrawable
import android.text.TextUtils
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.view.ViewOutlineProvider
import android.widget.ImageView
import android.widget.TextView
import com.google.android.material.button.MaterialButton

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

// A button, in the text button style, its title centred in its frame.
internal class VexButton(context: Context) :
    MaterialButton(context, null, androidx.appcompat.R.attr.borderlessButtonStyle), VexView, VexFont {
    override var vexId = 0
    override var fontSize = 16.0
    override var fontWeight = 400
    override var fontDesign = 0
    // The colour set as the button's own background, or null.
    var fill: Int? = null

    // Sizes a ripple drawn on the parent to reach the parent's farthest
    // corner, so it fills the parent's shape.
    override fun onLayout(changed: Boolean, left: Int, top: Int, right: Int, bottom: Int) {
        super.onLayout(changed, left, top, right, bottom)
        val ripple = background as? RippleDrawable ?: return
        val p = parent as? View
        if (fill != null || p == null) return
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

// The outline of a view with rounded corners, the radius kept to half the
// shorter side.
internal class RoundedOutline(var radius: Float) : ViewOutlineProvider() {
    override fun getOutline(view: View, outline: Outline) {
        val r = minOf(radius, minOf(view.width, view.height) / 2f)
        outline.setRoundRect(0, 0, view.width, view.height, r)
    }
}

// Rounds the corners of [v] by [radius] dp, clipping its drawing, or stops
// rounding them when [radius] is 0.
internal fun setCornerRadius(v: View, radius: Double) {
    val px = (radius * v.resources.displayMetrics.density).toFloat()
    if (px <= 0f) {
        v.outlineProvider = ViewOutlineProvider.BACKGROUND
        v.clipToOutline = false
        return
    }
    val o = v.outlineProvider as? RoundedOutline
    if (o != null) {
        o.radius = px
        v.invalidateOutline()
    } else {
        v.outlineProvider = RoundedOutline(px)
    }
    v.clipToOutline = true
}

// Sets the background of [v] to [color]; a button keeps its ripple over it.
internal fun setBackground(v: View, color: Int) {
    if (v is VexButton) {
        v.fill = color
        buttonBackground(v)
    } else {
        v.setBackgroundColor(color)
    }
}

// Sets the text colour of [v] to [color]; a disabled button shows it at
// 38% opacity.
internal fun setTextColor(v: View, color: Int) {
    if (v !is TextView) return
    if (v is VexButton) {
        val disabled = (color and 0xffffff) or (((color ushr 24) * 38 / 100) shl 24)
        v.setTextColor(
            ColorStateList(arrayOf(intArrayOf(-android.R.attr.state_enabled), intArrayOf()), intArrayOf(disabled, color)),
        )
    } else {
        v.setTextColor(color)
    }
}

// Gives [v] a ripple for its pressed and focused states in place of the
// style's state layer, which has a shape of its own. Over the button's own
// fill the ripple is bounded by it; with none it is drawn on the nearest
// ancestor with a background, so it follows that ancestor's rounded
// corners rather than the button's frame.
internal fun buttonBackground(v: VexButton) {
    val ink = Backend.semantic(SemanticColor.LABEL)
    val ripple = ColorStateList.valueOf((ink and 0xffffff) or (0x29 shl 24))
    v.background = RippleDrawable(ripple, v.fill?.let { ColorDrawable(it) }, null)
    v.requestLayout()
}

// Gives a button its defaults, the same for drawn and sizing buttons.
internal fun buttonDefaults(v: VexButton) {
    v.isAllCaps = false
    v.insetTop = 0
    v.insetBottom = 0
    v.minWidth = 0
    v.minHeight = 0
    v.minimumWidth = 0
    v.minimumHeight = 0
    v.includeFontPadding = false
    buttonBackground(v)
    styleText(v, v.fontSize, v.fontWeight, false, v.fontDesign)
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
