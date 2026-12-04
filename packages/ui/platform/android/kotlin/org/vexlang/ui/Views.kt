package org.vexlang.ui

import android.content.Context
import android.graphics.Color
import android.graphics.Typeface
import android.text.TextUtils
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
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

// A label.
internal class VexText(context: Context) : TextView(context), VexView {
    override var vexId = 0
    var fontSize = 16.0
    var fontWeight = 400
    var fontDesign = 0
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
