package org.vexlang.ui

import android.content.Context
import android.content.res.ColorStateList
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.RectF
import android.icu.text.NumberFormat
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.widget.CheckBox
import android.widget.CompoundButton
import android.widget.ProgressBar
import android.widget.SeekBar
import android.widget.Switch
import android.widget.TextView

// A view whose touch area grows to 48 dp a side when its frame is smaller.
internal interface VexControl

// A view built of platform widgets that draws again from its fields when
// its font, colours, tint, enabled state or the appearance change.
internal interface VexStyled {
    fun restyle()
}

// Returns [dp] in pixels of [v]'s display, rounded.
internal fun px(v: View, dp: Double): Int = Math.round(dp * v.resources.displayMetrics.density).toInt()

// Returns the tint of [v], or the accent when none is set.
internal fun tintOf(v: View): Int = (v as VexView).state.tint ?: Backend.semantic(SemanticColor.ACCENT)

// Returns the colour set with the color property on [v], or the label colour.
internal fun inkOf(v: View): Int =
    (v as VexView).state.colorOrNull(ColorSlot.COLOR)?.resolve() ?: Backend.semantic(SemanticColor.LABEL)

// Sets the font of the inner text view [t] from the font fields of [font].
internal fun styleInner(t: TextView, font: VexFont) {
    t.setTextSize(android.util.TypedValue.COMPLEX_UNIT_PX, (font.fontSize * t.resources.displayMetrics.density).toFloat())
    t.typeface = typeface(font.fontDesign, font.fontWeight, font.italic, font.family)
}

// Returns whether a measure spec offers a length.
internal fun offered(spec: Int): Boolean = View.MeasureSpec.getMode(spec) != View.MeasureSpec.UNSPECIFIED

// Measures [child] with no bounds.
internal fun measureFree(child: View) {
    val free = View.MeasureSpec.makeMeasureSpec(0, View.MeasureSpec.UNSPECIFIED)
    child.measure(free, free)
}

// Measures [child] exactly at [w] by [h] pixels and lays it out at [x], [y].
internal fun place(child: View, x: Int, y: Int, w: Int, h: Int) {
    child.measure(
        View.MeasureSpec.makeMeasureSpec(maxOf(w, 0), View.MeasureSpec.EXACTLY),
        View.MeasureSpec.makeMeasureSpec(maxOf(h, 0), View.MeasureSpec.EXACTLY),
    )
    child.layout(x, y, x + maxOf(w, 0), y + maxOf(h, 0))
}

// Returns [x] mirrored in a width of [width] for a child [w] wide when
// [rtl].
internal fun mirrored(x: Int, w: Int, width: Int, rtl: Boolean): Int = if (rtl) width - x - w else x

// Returns a state list of [on] when checked and [off] otherwise.
private fun checkedList(on: Int, off: Int): ColorStateList =
    ColorStateList(arrayOf(intArrayOf(android.R.attr.state_checked), intArrayOf()), intArrayOf(on, off))

// Sends the imageLoad event of [v]: decoded at [width] by [height] pixels,
// or failed for [why], as the event's serial numbers it.
internal fun sendImageLoad(v: View, decoded: Boolean, width: Double, height: Double, why: Long) {
    if (Backend.applying) return
    val id = (v as? VexView)?.vexId ?: return
    if (id == 0 || Backend.view(id) !== v || !Backend.wants(id, Event.IMAGE_LOAD)) return
    val phase = if (decoded) Phase.ENDED else Phase.CANCELLED
    Backend.apply(Native.event(id, Event.IMAGE_LOAD, phase, 0, 0.0, 0.0, width, height, 0.0, 0, 0, why, System.nanoTime(), -1))
}

// Sends a change of the value of [v] to [value], in [phase] or 0 for a
// discrete change, marking the property it changed as set.
internal fun sendValue(v: View, value: Double, phase: Int) {
    if (Backend.applying) return
    val id = (v as? VexView)?.vexId ?: return
    if (id == 0 || Backend.view(id) !== v) return
    v.state.mark(
        when (Backend.kindOf(id)) {
            Kind.DRAWER -> Prop.PRESENTED
            Kind.TOGGLE -> Prop.IS_ON
            Kind.PICKER -> Prop.SELECTED_INDEX
            Kind.DATE_PICKER -> Prop.DATE
            else -> Prop.VALUE
        },
    )
    if (!Backend.wants(id, Event.VALUE_CHANGE)) return
    Backend.apply(Native.event(id, Event.VALUE_CHANGE, phase, 0, 0.0, 0.0, 0.0, 0.0, value, 0, 0, 0, System.nanoTime(), -1))
}

// A toggle: a platform switch with its title before it, or a checkbox with
// its title after it, rebuilt when the style changes.
internal class VexToggle(context: Context) : ViewGroup(context), VexView, VexFont, VexControl, VexStyled {
    override var vexId = 0
    override val state = ViewState()
    override var fontSize = 16.0
    override var fontWeight = 400
    override var fontDesign = 0
    override var italic = false
    override var family = ""
    var title = ""
    var isOn = false
    // The toggleStyle case.
    var look = ToggleStyleCase.AUTOMATIC
    private var widget: CompoundButton? = null
    // Set while the backend shows a state, which the user didn't choose.
    private var quiet = false

    init {
        importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_NO
        restyle()
    }

    val checkbox get() = look == ToggleStyleCase.CHECKBOX

    override fun restyle() {
        var w = widget
        if (w == null || (w is CheckBox) != checkbox) {
            if (w != null) removeView(w)
            w = if (checkbox) CheckBox(context) else Switch(context)
            w.gravity = Gravity.CENTER_VERTICAL or Gravity.START
            w.textAlignment = View.TEXT_ALIGNMENT_VIEW_START
            w.includeFontPadding = false
            w.setOnCheckedChangeListener { _, on ->
                if (!quiet) {
                    isOn = on
                    stateText()
                    sendValue(this, if (on) 1.0 else 0.0, 0)
                }
            }
            widget = w
            addView(w)
        }
        quiet = true
        w.isChecked = isOn
        quiet = false
        w.text = title
        styleInner(w, this)
        w.setTextColor(inkOf(this))
        w.isEnabled = isEnabled
        w.contentDescription = contentDescription
        val tint = tintOf(this)
        if (w is Switch) {
            w.thumbTintList = checkedList(tint, if (Backend.night) 0xFFB9B9B9.toInt() else 0xFFF1F1F1.toInt())
            w.trackTintList = checkedList(tint, Backend.semantic(SemanticColor.SECONDARY_LABEL))
        } else {
            w.buttonTintList = checkedList(tint, Backend.semantic(SemanticColor.SECONDARY_LABEL))
        }
        stateText()
        requestLayout()
    }

    private fun stateText() {
        val w = widget ?: return
        if (w is Switch) setStateDescription(w, if (isOn) "on" else "off")
    }

    // Flips the toggle as a user does.
    fun flip(on: Boolean) {
        widget?.isChecked = on
        if (isOn != on) {
            isOn = on
            stateText()
            sendValue(this, if (on) 1.0 else 0.0, 0)
        }
    }

    override fun setEnabled(enabled: Boolean) {
        super.setEnabled(enabled)
        widget?.isEnabled = enabled
    }

    override fun setContentDescription(d: CharSequence?) {
        super.setContentDescription(d)
        widget?.contentDescription = d
    }

    // A switch fills the width offered; a checkbox hugs its title.
    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
        val w = widget!!
        w.measure(
            MeasureSpec.makeMeasureSpec(MeasureSpec.getSize(widthMeasureSpec), MeasureSpec.getMode(widthMeasureSpec)),
            MeasureSpec.makeMeasureSpec(0, MeasureSpec.UNSPECIFIED),
        )
        var width = w.measuredWidth
        if (!checkbox && offered(widthMeasureSpec)) width = MeasureSpec.getSize(widthMeasureSpec)
        if (MeasureSpec.getMode(widthMeasureSpec) == MeasureSpec.EXACTLY) width = MeasureSpec.getSize(widthMeasureSpec)
        var height = w.measuredHeight
        if (MeasureSpec.getMode(heightMeasureSpec) == MeasureSpec.EXACTLY) height = MeasureSpec.getSize(heightMeasureSpec)
        setMeasuredDimension(width, height)
    }

    override fun onLayout(changed: Boolean, l: Int, t: Int, r: Int, b: Int) {
        place(widget!!, 0, 0, r - l, b - t)
    }
}

// A slider: a platform seek bar whose integer steps stand for the range,
// which keeps the exact value it was given while it shows it.
internal class VexSlider(context: Context) : SeekBar(context), VexView, VexControl, VexStyled {
    override var vexId = 0
    override val state = ViewState()
    var low = 0.0
    var high = 1.0
    var stride = 0.0
    var current = 0.0
    private var quiet = false

    private var dragging = false

    init {
        setOnSeekBarChangeListener(object : OnSeekBarChangeListener {
            override fun onProgressChanged(s: SeekBar, progress: Int, fromUser: Boolean) {
                if (quiet || !fromUser) return
                current = valueAt(progress)
                stateText()
                send(if (dragging) Phase.CHANGED else 0)
            }

            override fun onStartTrackingTouch(s: SeekBar) {
                dragging = true
                send(Phase.BEGAN)
            }

            override fun onStopTrackingTouch(s: SeekBar) {
                dragging = false
                send(Phase.ENDED)
            }
        })
        restyle()
    }

    // The number of integer steps the range is shown in.
    private fun steps(): Int {
        if (high <= low) return 1
        if (stride > 0) return Math.round((high - low) / stride).toInt().coerceIn(1, 1_000_000)
        return 1000
    }

    private fun valueAt(progress: Int): Double {
        if (high <= low) return low
        val v = if (stride > 0) low + progress * stride else low + (high - low) * progress / steps()
        return v.coerceIn(low, high)
    }

    // Shows [v] and keeps it as the value.
    fun show(v: Double) {
        current = v
        quiet = true
        max = steps()
        progress = if (high <= low) 0 else Math.round((v - low) / (high - low) * steps()).toInt()
        quiet = false
        stateText()
    }

    fun send(phase: Int) = sendValue(this, current, phase)

    // Shows the bounds and step kept.
    fun range() = show(current)

    private fun stateText() {
        val span = high - low
        val fraction = if (span > 0) (current - low) / span else 0.0
        setStateDescription(this, NumberFormat.getPercentInstance().format(fraction))
    }

    override fun restyle() {
        val tint = ColorStateList.valueOf(tintOf(this))
        progressTintList = tint
        thumbTintList = tint
    }

    // Fills the width offered, or 200 dp with none.
    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
        super.onMeasure(widthMeasureSpec, heightMeasureSpec)
        val w = if (offered(widthMeasureSpec)) MeasureSpec.getSize(widthMeasureSpec) else px(this, 200.0)
        setMeasuredDimension(w, measuredHeight)
    }
}

// A stepper: its title, then two outlined capsule buttons that move the
// value down and up by the step, each disabled at its end of the range.
internal class VexStepper(context: Context) : ViewGroup(context), VexView, VexFont, VexControl, VexStyled {
    override var vexId = 0
    override val state = ViewState()
    override var fontSize = 16.0
    override var fontWeight = 400
    override var fontDesign = 0
    override var italic = false
    override var family = ""
    var title = ""
    var value = 0.0
    var low = 0.0
    var high = 100.0
    var stride = 1.0
    private val label = TextView(context)
    private val minus = VexButton(context)
    private val plus = VexButton(context)

    init {
        label.includeFontPadding = false
        label.gravity = Gravity.CENTER_VERTICAL or Gravity.START
        label.textAlignment = View.TEXT_ALIGNMENT_VIEW_START
        label.importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_NO
        for (b in arrayOf(minus, plus)) {
            buttonDefaults(b)
            b.look = ButtonStyleCase.OUTLINED
            addView(b)
        }
        minus.text = "−"
        plus.text = "+"
        minus.setOnClickListener { step(-1) }
        plus.setOnClickListener { step(1) }
        addView(label)
        restyle()
    }

    private fun by() = if (stride > 0) stride else 1.0

    private fun step(direction: Int) {
        val v = (value + direction * by()).coerceIn(low, maxOf(low, high))
        if (v != value) change(v)
    }

    // Moves the value to [v] as a user does.
    fun change(v: Double) {
        value = v
        refresh()
        sendValue(this, v, 0)
    }

    // Shows the value and range kept.
    fun refresh() {
        minus.isEnabled = isEnabled && value > low
        plus.isEnabled = isEnabled && value < high
        buttonBackground(minus)
        buttonBackground(plus)
        tighten(minus)
        tighten(plus)
        minus.contentDescription = "Decrease $title"
        plus.contentDescription = "Increase $title"
        setStateDescription(minus, NumberFormat.getInstance().format(value))
        setStateDescription(plus, NumberFormat.getInstance().format(value))
    }

    private fun tighten(b: VexButton) {
        val h = px(this, 12.0)
        b.setPadding(h, 0, h, 0)
        b.minWidth = px(this, 48.0)
    }

    override fun restyle() {
        label.text = title
        styleInner(label, this)
        label.setTextColor(inkOf(this))
        label.isEnabled = isEnabled
        val tint = state.tint
        minus.tint = tint
        plus.tint = tint
        styleInner(minus, this)
        styleInner(plus, this)
        refresh()
        requestLayout()
    }

    override fun setEnabled(enabled: Boolean) {
        super.setEnabled(enabled)
        label.isEnabled = enabled
        refresh()
    }

    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
        measureFree(label)
        measureFree(minus)
        measureFree(plus)
        val buttons = minus.measuredWidth + px(this, 8.0) + plus.measuredWidth
        val natural = label.measuredWidth + px(this, 8.0) + buttons
        var width = if (offered(widthMeasureSpec)) maxOf(natural, MeasureSpec.getSize(widthMeasureSpec)) else natural
        if (MeasureSpec.getMode(widthMeasureSpec) == MeasureSpec.EXACTLY) width = MeasureSpec.getSize(widthMeasureSpec)
        var height = maxOf(minus.measuredHeight, label.measuredHeight)
        if (MeasureSpec.getMode(heightMeasureSpec) == MeasureSpec.EXACTLY) height = MeasureSpec.getSize(heightMeasureSpec)
        setMeasuredDimension(width, height)
    }

    override fun onLayout(changed: Boolean, l: Int, t: Int, r: Int, b: Int) {
        val w = r - l
        val h = b - t
        val rtl = layoutDirection == LAYOUT_DIRECTION_RTL
        val gap = px(this, 8.0)
        val pw = plus.measuredWidth
        val mw = minus.measuredWidth
        val bh = minOf(h, minus.measuredHeight)
        val by = (h - bh) / 2
        place(plus, mirrored(w - pw, pw, w, rtl), by, pw, bh)
        place(minus, mirrored(w - pw - gap - mw, mw, w, rtl), by, mw, bh)
        val lw = maxOf(w - pw - mw - 2 * gap, 0)
        place(label, mirrored(0, lw, w, rtl), 0, lw, h)
    }
}

// A ring that fills with a progress, since the platform has no
// determinate spinner.
internal class VexRing(context: Context) : View(context) {
    var progress = 0.0
        set(value) {
            field = value
            invalidate()
        }
    var color = 0
    var track = 0
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.STROKE
        strokeCap = Paint.Cap.ROUND
    }
    private val oval = RectF()

    override fun onDraw(canvas: Canvas) {
        val stroke = 3 * resources.displayMetrics.density
        paint.strokeWidth = stroke
        val r = minOf(width, height) / 2f - stroke / 2
        oval.set(width / 2f - r, height / 2f - r, width / 2f + r, height / 2f + r)
        paint.color = track
        canvas.drawOval(oval, paint)
        paint.color = color
        canvas.drawArc(oval, -90f, (360 * progress.coerceIn(0.0, 1.0)).toFloat(), false, paint)
    }
}

// Progress: a platform spinner without a value, a ring with one, or a
// platform bar, determinate or not, built for the style.
internal class VexProgress(context: Context) : ViewGroup(context), VexView, VexStyled {
    override var vexId = 0
    override val state = ViewState()
    var title = ""
    var progress = Double.NaN
    // The progressStyle case.
    var look = ProgressStyleCase.AUTOMATIC
    private var indicator: View? = null
    private var shown = -1

    init {
        restyle()
    }

    private fun wanted(): Int = when {
        look == ProgressStyleCase.BAR -> BAR
        progress.isNaN() -> SPINNER
        look == ProgressStyleCase.SPINNER -> RING
        else -> BAR
    }

    override fun restyle() {
        val kind = wanted()
        if (kind != shown) {
            indicator?.let { removeView(it) }
            val v: View = when (kind) {
                SPINNER -> ProgressBar(context).also { it.isIndeterminate = true }
                RING -> VexRing(context)
                else -> ProgressBar(context, null, android.R.attr.progressBarStyleHorizontal).also { it.max = 10000 }
            }
            v.importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_NO
            indicator = v
            shown = kind
            addView(v)
            requestLayout()
        }
        val tint = tintOf(this)
        when (val v = indicator) {
            is VexRing -> {
                v.color = tint
                v.track = Backend.semantic(SemanticColor.FILL)
                v.progress = progress
            }
            is ProgressBar -> if (kind == SPINNER) {
                v.indeterminateTintList = ColorStateList.valueOf(tint)
            } else {
                v.isIndeterminate = progress.isNaN()
                v.indeterminateTintList = ColorStateList.valueOf(tint)
                v.progressTintList = ColorStateList.valueOf(tint)
                if (!progress.isNaN()) v.progress = Math.round(progress.coerceIn(0.0, 1.0) * 10000).toInt()
            }
        }
        setStateDescription(
            this,
            if (progress.isNaN()) "In progress" else NumberFormat.getPercentInstance().format(progress),
        )
    }

    // A bar fills the width offered (200 dp with none) and is 4 dp tall; a
    // spinner is 20 dp square.
    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
        var w: Int
        var h: Int
        if (wanted() == BAR) {
            w = if (offered(widthMeasureSpec)) MeasureSpec.getSize(widthMeasureSpec) else px(this, 200.0)
            h = px(this, 4.0)
        } else {
            w = px(this, 20.0)
            h = w
        }
        if (MeasureSpec.getMode(widthMeasureSpec) == MeasureSpec.EXACTLY) w = MeasureSpec.getSize(widthMeasureSpec)
        if (MeasureSpec.getMode(heightMeasureSpec) == MeasureSpec.EXACTLY) h = MeasureSpec.getSize(heightMeasureSpec)
        setMeasuredDimension(w, h)
    }

    override fun onLayout(changed: Boolean, l: Int, t: Int, r: Int, b: Int) {
        val v = indicator ?: return
        val w = r - l
        val h = b - t
        if (shown == BAR) {
            val bh = px(this, 4.0)
            place(v, 0, (h - bh) / 2, w, bh)
        } else {
            val side = px(this, 20.0)
            place(v, (w - side) / 2, (h - side) / 2, side, side)
        }
    }

    override fun getAccessibilityClassName(): CharSequence = ProgressBar::class.java.name

    // Read as its label when one is set, else its title.
    override fun onInitializeAccessibilityNodeInfo(info: android.view.accessibility.AccessibilityNodeInfo) {
        super.onInitializeAccessibilityNodeInfo(info)
        if (contentDescription == null && title.isNotEmpty()) info.contentDescription = title
    }

    private companion object {
        const val SPINNER = 0
        const val RING = 1
        const val BAR = 2
    }
}
