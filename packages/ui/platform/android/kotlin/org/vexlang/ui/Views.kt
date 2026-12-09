package org.vexlang.ui

import android.annotation.SuppressLint
import android.content.Context
import android.content.res.ColorStateList
import android.graphics.Bitmap
import android.graphics.BitmapShader
import android.graphics.BlendMode
import android.graphics.BlendModeColorFilter
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.ImageDecoder
import android.graphics.Matrix
import android.graphics.Outline
import android.graphics.Paint
import android.graphics.Rect
import android.graphics.RectF
import android.graphics.Shader
import android.graphics.Typeface
import android.graphics.drawable.AnimatedImageDrawable
import android.graphics.drawable.BitmapDrawable
import android.graphics.drawable.ColorDrawable
import android.graphics.drawable.Drawable
import android.graphics.drawable.GradientDrawable
import android.graphics.drawable.LayerDrawable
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
import kotlin.math.ceil

// A backend view, which holds its full native id and what the backend
// keeps for it.
internal interface VexView {
    var vexId: Int
    val state: ViewState
}

// The frame of a backend view inside its native parent, in pixels.
internal class Frame(var x: Int, var y: Int, width: Int, height: Int) : ViewGroup.LayoutParams(width, height)

// A view that holds children at the frames Vex gives them and decides
// nothing about their layout.
internal open class VexContainer(context: Context) : ViewGroup(context), VexView {
    override var vexId = 0
    override val state = ViewState()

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

    // Draws a child's shadow just before the child, so it keeps its place
    // among the siblings.
    override fun drawChild(canvas: Canvas, child: View, drawingTime: Long): Boolean {
        drawShadow(canvas, child)
        return super.drawChild(canvas, child, drawingTime)
    }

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

    // Returns the button or control whose touch area, grown evenly to 48 dp
    // a side within this view's bounds, holds ([x], [y]), or null when a
    // child's frame holds it, as the later sibling on top takes the touch
    // first.
    private fun touchTarget(x: Float, y: Float): View? {
        val min = 48 * resources.displayMetrics.density
        for (i in childCount - 1 downTo 0) {
            val c = getChildAt(i)
            if (c.visibility != VISIBLE) continue
            if (x >= c.left && x < c.right && y >= c.top && y < c.bottom) return null
            if (c !is VexControl || !c.isEnabled) continue
            val dx = maxOf(0f, (min - c.width) / 2)
            val dy = maxOf(0f, (min - c.height) / 2)
            if (x >= c.left - dx && x < c.right + dx && y >= c.top - dy && y < c.bottom + dy) return c
        }
        return null
    }
}

// The view of id 0, which fills the window, system bars included, and
// tells the host when its size changes. It takes the focus a text input
// gives up, so the platform never hands it to another input, unseen by
// screen readers and with no focus highlight.
internal class VexRootView(context: Context) : VexContainer(context) {
    init {
        isFocusableInTouchMode = true
        descendantFocusability = FOCUS_BEFORE_DESCENDANTS
        // Holding the focus is all the root does: it is no stop for screen
        // readers and draws no focus highlight.
        importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_NO
        defaultFocusHighlightEnabled = false
    }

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

// A label: its text in one style, or with spans laid over it, links
// found under a touch.
internal class VexText(context: Context) : TextView(context), VexView, VexFont {
    override var vexId = 0
    override val state = ViewState()
    override var fontSize = 16.0
    override var fontWeight = 400
    override var fontDesign = 0
    override var italic = false
    override var family = ""
    // The text without its spans, and the encoded spans, or null for one
    // style.
    var plain = ""
    var spans: ByteArray? = null
    // The textAlignment and truncation cases.
    var alignment = TextAlignmentCase.LEADING
    var truncation = TruncationCase.TAIL
    // The link under the touch going down, which a lift over it taps.
    private var pressed: VexLink? = null
    // The gradient the text is drawn in, or null for its colour.
    private var gradient: GradientSource? = null

    // Draws the text in [g], or in its colour again for null.
    fun setGradient(g: GradientSource?) {
        gradient = g
        reshade()
    }

    // Builds the gradient's shader for the label's size and appearance.
    private fun reshade() {
        val g = gradient
        paint.shader = if (g == null || width == 0 || height == 0) {
            null
        } else {
            g.shader(0f, 0f, width.toFloat(), height.toFloat(), resources.displayMetrics.density, layoutDirection == LAYOUT_DIRECTION_RTL)
        }
        invalidate()
    }

    override fun onSizeChanged(w: Int, h: Int, oldw: Int, oldh: Int) {
        super.onSizeChanged(w, h, oldw, oldh)
        if (gradient != null) reshade()
    }

    // Shows [plain] in the label's font, with its spans when it has any.
    fun refresh() {
        styleText(this)
        val s = spans
        if (s == null || s.isEmpty()) {
            Precomputed.set(this, plain)
        } else {
            text = spanned(plain, s, this, this, null)
        }
    }

    // Takes a touch going down on a link, and taps the link when it lifts
    // over it; any other touch goes on to the label's own handling.
    @SuppressLint("ClickableViewAccessibility")
    override fun onTouchEvent(event: MotionEvent): Boolean {
        if (spans != null) {
            when (event.actionMasked) {
                MotionEvent.ACTION_DOWN -> pressed = linkAt(this, event.x, event.y)
                MotionEvent.ACTION_UP -> {
                    val link = pressed
                    pressed = null
                    if (link != null) {
                        if (linkAt(this, event.x, event.y) === link) link.onClick(this)
                        return true
                    }
                }
                MotionEvent.ACTION_CANCEL -> pressed = null
            }
            if (pressed != null) return true
        }
        return super.onTouchEvent(event)
    }

    // Takes touches while it has links, so a link is tappable without a tap
    // handler on the label.
    override fun dispatchTouchEvent(event: MotionEvent): Boolean {
        if (spans != null && event.actionMasked == MotionEvent.ACTION_DOWN && !isClickable && linkAt(this, event.x, event.y) != null) {
            return onTouchEvent(event)
        }
        return super.dispatchTouchEvent(event)
    }
}

// A shape: an outline filled and stroked inside its edges, drawn by its
// background, which is also the outline its shadow follows.
internal class VexShape(context: Context) : View(context), VexView {
    override var vexId = 0
    override val state = ViewState()
    val paint = VexPaint()
    // The outline case and the rounded rectangle's radius in dp, as set.
    var outline = OutlineCase.RECTANGLE
    var outlineRadius = 0.0
    // The background colour, filling the frame behind the outline.
    var backColor = 0

    override fun draw(canvas: Canvas) {
        if (backColor ushr 24 != 0) canvas.drawColor(backColor)
        super.draw(canvas)
    }

    init {
        background = paint
        isClickable = false
        importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_NO
    }

    // Draws the outline asked for.
    fun redraw() {
        paint.shape = when (outline) {
            OutlineCase.ROUNDED_RECTANGLE -> ClipOutlineCase.ROUNDED_RECTANGLE
            OutlineCase.CIRCLE -> ClipOutlineCase.CIRCLE
            OutlineCase.CAPSULE -> ClipOutlineCase.CAPSULE
            else -> ClipOutlineCase.RECTANGLE
        }
        paint.radius = (outlineRadius * resources.displayMetrics.density).toFloat()
        invalidateOutline()
    }
}

// A button, its look drawn by the backend from its style, tint and shape,
// its title centred in its frame.
internal class VexButton(context: Context) : Button(context, null, 0, 0), VexView, VexFont, VexControl {
    override var vexId = 0
    override val state = ViewState()
    override var fontSize = 16.0
    override var fontWeight = 400
    override var fontDesign = 0
    override var italic = false
    override var family = ""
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
    // The title as set, which an icon-only button doesn't draw.
    var title = ""
    // The shared icon drawn before the title, "" for none; whether only the
    // icon is drawn; whether a look with no shape drops its side padding.
    var icon = ""
    var iconOnly = false
    var flush = false

    init {
        isClickable = true
        isFocusable = true
        gravity = Gravity.CENTER
    }

    // The opacity set on the button; a press dims it to [PRESSED] of it.
    var opacity = 1f
        set(value) {
            field = value
            animate().cancel()
            alpha = if (isPressed) value * PRESSED else value
        }

    // The alpha applies to each thing the button draws rather than to a
    // layer of them all, so a press dims it with no offscreen buffer.
    override fun hasOverlappingRendering() = false

    // Dims the button at once when pressed and fades it back when
    // released.
    override fun setPressed(pressed: Boolean) {
        val was = isPressed
        super.setPressed(pressed)
        if (pressed == was) return
        animate().cancel()
        if (pressed) {
            alpha = opacity * PRESSED
        } else {
            animate().alpha(opacity).setDuration(RELEASE_MILLIS)
        }
    }

    companion object {
        // The opacity of a pressed button, as a fraction of its own.
        const val PRESSED = 0.55f
        // How long a released button takes to fade back.
        const val RELEASE_MILLIS = 150L
    }
}

// A button showing views: its look drawn from [face], which holds the
// button's style, role, tint and shape but is never shown, under the views
// Vex places in it.
internal class VexContentButton(context: Context) : VexContainer(context), VexControl {
    val face = VexButton(context).also { buttonDefaults(it) }

    init {
        isClickable = true
        isFocusable = true
    }

    // The opacity set on the button; a press dims it to [VexButton.PRESSED]
    // of it.
    var opacity = 1f
        set(value) {
            field = value
            animate().cancel()
            alpha = if (isPressed) value * VexButton.PRESSED else value
        }

    // Draws the look of [face] as the button's background.
    fun restyle() {
        face.isEnabled = isEnabled
        buttonBackground(face)
        background = face.background
    }

    override fun hasOverlappingRendering() = false

    override fun setPressed(pressed: Boolean) {
        val was = isPressed
        super.setPressed(pressed)
        if (pressed == was) return
        animate().cancel()
        if (pressed) {
            alpha = opacity * VexButton.PRESSED
        } else {
            animate().alpha(opacity).setDuration(VexButton.RELEASE_MILLIS)
        }
    }

    // Presses show on the button, not on the views in it.
    override fun dispatchSetPressed(pressed: Boolean) {}
}

// Returns the button [v] is or draws its look with, or null for a view
// that isn't a button.
internal fun buttonOf(v: View): VexButton? = v as? VexButton ?: (v as? VexContentButton)?.face

// Reports the test id of the view it is set on as its node's resource name.
internal object TestIdDelegate : View.AccessibilityDelegate() {
    override fun onInitializeAccessibilityNodeInfo(host: View, info: android.view.accessibility.AccessibilityNodeInfo) {
        super.onInitializeAccessibilityNodeInfo(host, info)
        TestId.report((host as? VexView)?.state?.testId) { info.viewIdResourceName = it }
    }
}

// Draws the look of the button [v] again.
internal fun restyleButton(v: View) {
    if (v is VexContentButton) v.restyle() else if (v is VexButton) buttonBackground(v)
}

// An image drawn in its frame by its content mode, alignment, tiles or cap
// insets: an asset, bytes decoded off the main thread at the drawn size, or
// a shared icon drawn in its font's size and its foreground colour.
internal class VexImage(context: Context) : ImageView(context), VexView, VexFont {
    override var vexId = 0
    override val state = ViewState()
    override var fontSize = 16.0
    override var fontWeight = 400
    override var fontDesign = 0
    override var italic = false
    override var family = ""
    var asset = ""
    var url = ""
    var symbol = ""
    var mode = ContentModeCase.FIT
    var resizable = false
    var templated = false
    var alignment = ImageAlignmentCase.CENTER
    var tile = TileCase.NONE
    // Top, leading, bottom and trailing, in dp.
    val caps = DoubleArray(4)
    var blendMode = BlendModeCase.MULTIPLY
    var interpolation = InterpolationCase.LOW
    var flips = false
    var animation = AnimationCase.AUTOMATIC
    var imageScale = 1.0
    // Whether the asset shown was bundled as a template.
    private var assetTemplate = false
    // Whether the first decode of the image shown waits for layout.
    private var awaiting = false
    var data: ByteArray? = null
    var file = ""
    var loadTransition = LoadTransitionCase.NONE
    // The image's own size in dp, whatever size it was decoded at.
    private var naturalW = 0.0
    private var naturalH = 0.0
    private var generation = 0
    private var decodedSide = 0
    private val drawMatrix = Matrix()
    private val paint = Paint(Paint.FILTER_BITMAP_FLAG or Paint.ANTI_ALIAS_FLAG)
    private val src = Rect()
    private val dst = RectF()

    init {
        scaleType = ScaleType.MATRIX
    }

    private val hasCaps get() = caps.any { it > 0 }

    // Shows the icon named [symbol] in the colour set, or the label colour.
    fun refreshSymbol() {
        if (symbol.isNotEmpty()) {
            scaleType = ScaleType.FIT_CENTER
            val id = iconId(context, symbol)
            if (id != 0) setImageResource(id) else setImageDrawable(null)
        }
        refreshTint()
    }

    // Colours an icon with the foreground colour by its tint, and an image
    // as a template or by its blend colour with a colour filter.
    fun refreshTint() {
        if (symbol.isNotEmpty()) {
            imageTintList = ColorStateList.valueOf(inkOf(this))
            return
        }
        imageTintList = null
        val blend = state.colorOrNull(ColorSlot.BLEND)?.takeIf { !it.isClear }
        val filter = when {
            templated || (assetTemplate && asset.isNotEmpty()) -> BlendModeColorFilter(inkOf(this), BlendMode.SRC_IN)
            blend != null -> BlendModeColorFilter(blend.resolve(), blendOf(blendMode))
            else -> null
        }
        colorFilter = filter
        paint.colorFilter = filter
        invalidate()
    }

    // Shows the asset [name], or nothing for "".
    fun showAsset(name: String) {
        val res = drawableId(context, name)
        if (res != 0) setImageResource(res) else setImageDrawable(null)
        val template = name.isNotEmpty() && name in templateAssets(context)
        if (template != assetTemplate) {
            assetTemplate = template
            refreshTint()
        }
        val d = resources.displayMetrics.density
        naturalW = (drawable?.intrinsicWidth ?: 0).coerceAtLeast(0) / d.toDouble()
        naturalH = (drawable?.intrinsicHeight ?: 0).coerceAtLeast(0) / d.toDouble()
        relayout()
    }

    // Shows the image file at [path], read and decoded off the main thread.
    fun takeFile(path: String) {
        takeData(null)
        file = path
        if (path.isNotEmpty()) await()
    }

    // Shows the image at [address], loaded through the shared cached loader
    // and decoded off the main thread at the drawn size.
    fun takeUrl(address: String) {
        takeData(null)
        url = address
        if (address.isEmpty()) return
        val gen = generation
        imagesPending++
        UrlImages.load(context, address) { bytes ->
            imagesPending--
            if (gen != generation) return@load
            if (bytes == null) {
                sendImageLoad(this, false, 0.0, 0.0, 1)
            } else {
                data = bytes
                await()
            }
        }
    }

    // Takes new bytes to show, dropping any decode still running.
    fun takeData(bytes: ByteArray?) {
        data = bytes
        file = ""
        generation++
        decodedSide = 0
        if (awaiting) {
            awaiting = false
            imagesPending--
        }
        if (bytes == null) {
            naturalW = 0.0
            naturalH = 0.0
            setImageDrawable(null)
        } else {
            await()
        }
    }

    // Counts this image's first decode as pending from now, though it
    // starts only once layout gives the view its size.
    private fun await() {
        awaiting = true
        imagesPending++
        decode()
    }

    override fun onLayout(changed: Boolean, left: Int, top: Int, right: Int, bottom: Int) {
        super.onLayout(changed, left, top, right, bottom)
        if (awaiting) decode(inLayout = true)
    }

    // Decodes the bytes again for options that change the size they are
    // drawn at.
    fun redecode() {
        decodedSide = 0
        decode()
        relayout()
    }

    override fun onSizeChanged(w: Int, h: Int, oldw: Int, oldh: Int) {
        super.onSizeChanged(w, h, oldw, oldh)
        decode(inLayout = true)
        relayout()
    }

    override fun onAttachedToWindow() {
        super.onAttachedToWindow()
        refreshAnimation()
    }

    override fun onDetachedFromWindow() {
        if (awaiting) {
            awaiting = false
            imagesPending--
        }
        (drawable as? AnimatedImageDrawable)?.stop()
        super.onDetachedFromWindow()
    }

    // Plays an animated image unless its animation case, or animations
    // turned off in the system's settings, say not to.
    fun refreshAnimation() {
        val a = drawable as? AnimatedImageDrawable ?: return
        val plays = isAttachedToWindow && when (animation) {
            AnimationCase.ON -> true
            AnimationCase.OFF -> false
            else -> android.animation.ValueAnimator.areAnimatorsEnabled()
        }
        if (plays) a.start() else a.stop()
    }

    // Decodes the bytes on a background thread at the pixel size they are
    // drawn at, once per data unless the frame grows past that size; tiles
    // and cap insets draw at the image's own size.
    private fun decode(inLayout: Boolean = false) {
        val bytes = data
        val path = file
        if (bytes == null && path.isEmpty()) return
        // Sizes are known only once layout has run; a view laid out with no
        // size decodes one pixel's worth, so its image still reports its
        // size or its failure.
        if (!inLayout && !isLaidOut) return
        if (width <= 0 && !awaiting) return
        val w = if (width > 0) width else 1
        val h = if (height > 0) height else 1
        val full = tile != TileCase.NONE || hasCaps
        val side = if (full) Int.MAX_VALUE else maxOf(w, h)
        if (side <= decodedSide) return
        decodedSide = side
        val gen = generation
        val m = if (resizable) mode else ContentModeCase.STRETCH
        val scale = if (imageScale > 0) imageScale else 1.0
        val density = resources.displayMetrics.density.toDouble()
        if (awaiting) awaiting = false else imagesPending++
        imageDecoder.execute {
            var nw = 0.0
            var nh = 0.0
            var why = 2L
            val source = if (bytes != null) {
                ImageDecoder.createSource(java.nio.ByteBuffer.wrap(bytes))
            } else {
                val f = java.io.File(path)
                if (!f.isFile) why = 3L
                ImageDecoder.createSource(f)
            }
            val drawable = if (why == 3L) null else try {
                ImageDecoder.decodeDrawable(source) { d, info, _ ->
                    nw = info.size.width / scale
                    nh = info.size.height / scale
                    if (full) {
                        d.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
                    } else {
                        val r = drawnRect(w.toDouble(), h.toDouble(), nw * density, nh * density, m, ImageAlignmentCase.CENTER, false)
                        val s = maxOf(r.width() / info.size.width, r.height() / info.size.height)
                        if (s < 1) d.setTargetSize(maxOf(1, ceil(info.size.width * s).toInt()), maxOf(1, ceil(info.size.height * s).toInt()))
                    }
                }
            } catch (e: java.io.IOException) {
                null
            }
            mainHandler.post {
                imagesPending--
                if (gen == generation) {
                    val first = naturalW == 0.0
                    naturalW = if (drawable != null) nw else 0.0
                    naturalH = if (drawable != null) nh else 0.0
                    if (first && drawable != null && loadTransition == LoadTransitionCase.FADE &&
                        android.animation.ValueAnimator.areAnimatorsEnabled()
                    ) {
                        alpha = 0f
                        animate().alpha(1f).setDuration(250).start()
                    }
                    if (first) sendImageLoad(this, drawable != null, nw * scale, nh * scale, why)
                    setImageDrawable(drawable)
                    refreshTint()
                    refreshAnimation()
                    relayout()
                }
            }
        }
    }

    // Sets the matrix that draws the image in its drawn rect, mirrored in
    // right-to-left layouts when it flips.
    fun relayout() {
        if (symbol.isNotEmpty()) return
        val d = drawable
        val w = width.toDouble()
        val h = height.toDouble()
        val density = resources.displayMetrics.density.toDouble()
        drawMatrix.reset()
        if (d != null && d.intrinsicWidth > 0 && d.intrinsicHeight > 0) {
            val nw = if (naturalW > 0) naturalW * density else d.intrinsicWidth.toDouble()
            val nh = if (naturalH > 0) naturalH * density else d.intrinsicHeight.toDouble()
            val m = if (resizable) mode else ContentModeCase.STRETCH
            val r = drawnRect(w, h, nw, nh, m, alignment, layoutDirection == LAYOUT_DIRECTION_RTL)
            drawMatrix.setScale(r.width() / d.intrinsicWidth, r.height() / d.intrinsicHeight)
            drawMatrix.postTranslate(r.left, r.top)
        }
        if (flips && layoutDirection == LAYOUT_DIRECTION_RTL) drawMatrix.postScale(-1f, 1f, (w / 2).toFloat(), 0f)
        imageMatrix = drawMatrix
        val bitmap = (d as? BitmapDrawable)?.bitmap
        val filtered = interpolation != InterpolationCase.NONE
        (d as? BitmapDrawable)?.isFilterBitmap = filtered
        paint.isFilterBitmap = filtered
        if (interpolation == InterpolationCase.HIGH && bitmap != null && bitmap.config != Bitmap.Config.HARDWARE) bitmap.setHasMipMap(true)
        paint.shader = if (tile != TileCase.NONE && bitmap != null) {
            val shader = BitmapShader(
                bitmap,
                if (tile == TileCase.VERTICAL) Shader.TileMode.CLAMP else Shader.TileMode.REPEAT,
                if (tile == TileCase.HORIZONTAL) Shader.TileMode.CLAMP else Shader.TileMode.REPEAT,
            )
            val m = Matrix()
            m.setScale((naturalW * density / bitmap.width).toFloat(), (naturalH * density / bitmap.height).toFloat())
            shader.setLocalMatrix(m)
            shader
        } else {
            null
        }
        invalidate()
    }

    override fun onDraw(canvas: Canvas) {
        val bitmap = (drawable as? BitmapDrawable)?.bitmap
        if (symbol.isNotEmpty() || bitmap == null || (tile == TileCase.NONE && !hasCaps)) {
            super.onDraw(canvas)
            return
        }
        val save = canvas.save()
        if (flips && layoutDirection == LAYOUT_DIRECTION_RTL) canvas.scale(-1f, 1f, width / 2f, 0f)
        if (tile != TileCase.NONE) {
            val density = resources.displayMetrics.density
            val tw = if (tile == TileCase.VERTICAL) minOf(width.toFloat(), (naturalW * density).toFloat()) else width.toFloat()
            val th = if (tile == TileCase.HORIZONTAL) minOf(height.toFloat(), (naturalH * density).toFloat()) else height.toFloat()
            canvas.drawRect(0f, 0f, tw, th, paint)
        } else {
            drawSlices(canvas, bitmap)
        }
        canvas.restoreToCount(save)
    }

    // Draws [bitmap] in nine slices: corners at their size, edges stretched
    // along their length and the middle across the rest.
    private fun drawSlices(canvas: Canvas, bitmap: Bitmap) {
        val density = resources.displayMetrics.density
        val px = bitmap.width / naturalW.coerceAtLeast(1e-9)
        val py = bitmap.height / naturalH.coerceAtLeast(1e-9)
        val sx = intArrayOf(0, (caps[1] * px).toInt(), bitmap.width - (caps[3] * px).toInt(), bitmap.width)
        val sy = intArrayOf(0, (caps[0] * py).toInt(), bitmap.height - (caps[2] * py).toInt(), bitmap.height)
        val dx = floatArrayOf(0f, (caps[1] * density).toFloat(), width - (caps[3] * density).toFloat(), width.toFloat())
        val dy = floatArrayOf(0f, (caps[0] * density).toFloat(), height - (caps[2] * density).toFloat(), height.toFloat())
        val shader = paint.shader
        paint.shader = null
        for (row in 0 until 3) for (col in 0 until 3) {
            src.set(sx[col], sy[row], sx[col + 1], sy[row + 1])
            dst.set(dx[col], dy[row], dx[col + 1], dy[row + 1])
            if (src.width() > 0 && src.height() > 0 && dst.width() > 0 && dst.height() > 0) canvas.drawBitmap(bitmap, src, dst, paint)
        }
        paint.shader = shader
    }
}

// Returns the drawn rect, in pixels, of an image of [nw] by [nh] pixels in
// a [w] by [h] frame by the contentMode case [mode] and the imageAlignment
// case [align], [rtl] putting leading on the right.
internal fun drawnRect(w: Double, h: Double, nw: Double, nh: Double, mode: Int, align: Int, rtl: Boolean): RectF {
    if (nw <= 0 || nh <= 0) return RectF(0f, 0f, w.toFloat(), h.toFloat())
    var sx = w / nw
    var sy = h / nh
    when (mode) {
        ContentModeCase.FILL -> { sx = maxOf(sx, sy); sy = sx }
        ContentModeCase.STRETCH -> {}
        ContentModeCase.FIT_WIDTH -> sy = sx
        ContentModeCase.FIT_HEIGHT -> sx = sy
        ContentModeCase.ORIGINAL -> { sx = 1.0; sy = 1.0 }
        ContentModeCase.SCALE_DOWN -> { sx = minOf(1.0, minOf(sx, sy)); sy = sx }
        else -> { sx = minOf(sx, sy); sy = sx }
    }
    val dw = nw * sx
    val dh = nh * sy
    var col = align % 3
    val row = align / 3
    if (rtl) col = 2 - col
    val x = (w - dw) * col / 2
    val y = (h - dh) * row / 2
    return RectF(x.toFloat(), y.toFloat(), (x + dw).toFloat(), (y + dh).toFloat())
}

// Returns the blend mode for the blendMode case [m].
internal fun blendOf(m: Int): BlendMode = when (m) {
    BlendModeCase.SCREEN -> BlendMode.SCREEN
    BlendModeCase.OVERLAY -> BlendMode.OVERLAY
    BlendModeCase.DARKEN -> BlendMode.DARKEN
    BlendModeCase.LIGHTEN -> BlendMode.LIGHTEN
    BlendModeCase.SOURCE_ATOP -> BlendMode.SRC_ATOP
    else -> BlendMode.MULTIPLY
}

// The image decodes started or waiting for layout on the main thread and
// not landed there yet.
internal var imagesPending = 0

// Runs the landing of decodes on the main thread, whether or not their view
// is attached.
internal val mainHandler = android.os.Handler(android.os.Looper.getMainLooper())

// The threads that decode images from bytes.
internal val imageDecoder: java.util.concurrent.ExecutorService by lazy { java.util.concurrent.Executors.newFixedThreadPool(2) }

// Loads the bytes of images from URLs: one download per address however
// many images wait for it, the bytes kept in memory (32 MB, least recently
// used out first) and in the HTTP cache on disk (200 MB, honouring the
// server's caching headers). Its callbacks run on the main thread.
internal object UrlImages {
    private val memory = object : android.util.LruCache<String, ByteArray>(32 shl 20) {
        override fun sizeOf(key: String, value: ByteArray) = value.size
    }
    private val waiting = HashMap<String, MutableList<(ByteArray?) -> Unit>>()
    private val network: java.util.concurrent.ExecutorService by lazy { java.util.concurrent.Executors.newFixedThreadPool(4) }
    private var cacheDir: java.io.File? = null
    private val diskCache by lazy {
        cacheDir?.let {
            android.net.http.HttpResponseCache.getInstalled()
                ?: try {
                    android.net.http.HttpResponseCache.install(java.io.File(it, "vex-images"), 200L shl 20)
                } catch (e: java.io.IOException) {
                    null
                }
        }
    }

    // Calls [done] with the bytes at [url], or with null when loading fails
    // or the server answers with an error.
    fun load(context: Context, url: String, done: (ByteArray?) -> Unit) {
        memory.get(url)?.let {
            done(it)
            return
        }
        waiting[url]?.let {
            it += done
            return
        }
        waiting[url] = mutableListOf(done)
        if (cacheDir == null) cacheDir = context.applicationContext.cacheDir
        network.execute {
            val bytes = fetch(url)
            mainHandler.post {
                if (bytes != null) memory.put(url, bytes)
                waiting.remove(url)?.forEach { it(bytes) }
            }
        }
    }

    // Clears the bytes kept in memory, as the system asks when it runs low.
    fun trim() = memory.evictAll()

    private fun fetch(url: String): ByteArray? = try {
        diskCache
        val c = java.net.URL(url).openConnection() as java.net.HttpURLConnection
        c.connectTimeout = 15_000
        c.readTimeout = 30_000
        c.useCaches = true
        try {
            if (c.responseCode !in 200..299) null else c.inputStream.use { it.readBytes() }.takeIf { it.isNotEmpty() }
        } finally {
            c.disconnect()
        }
    } catch (e: java.io.IOException) {
        null
    } catch (e: SecurityException) {
        null
    } catch (e: IllegalArgumentException) {
        null
    }
}

// The outline a view is clipped to: a clipOutline case and the radius of
// its rounded rectangle, in pixels, and as set in dp.
internal class VexOutline(var shape: Int, var radius: Float) : ViewOutlineProvider() {
    var radiusDp = 0.0

    override fun getOutline(view: View, outline: Outline) {
        if (shape == ClipOutlineCase.NONE) return BACKGROUND.getOutline(view, outline)
        outlineOf(shape, radius, view.width, view.height, outline)
    }
}

// Sets [outline] to the clipOutline case [shape] in a [w] by [h] frame, a
// rounded rectangle's radius kept to half the shorter side.
internal fun outlineOf(shape: Int, radius: Float, w: Int, h: Int, outline: Outline) {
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
    followClip(v)
    (v.parent as? View)?.invalidate()
}

// Sets the radius of the rounded rectangle [v] is clipped to by
// clipOutline to [radius] dp.
internal fun setCornerRadius(v: View, radius: Double) {
    val clip = clipOf(v)
    clip.radiusDp = radius
    clip.radius = (radius * v.resources.displayMetrics.density).toFloat()
    v.invalidateOutline()
    if (v is VexButton) buttonBackground(v)
    followClip(v)
    (v.parent as? View)?.invalidate()
}

// Sets the background of [v] to [color]; a button draws it under its look.
internal fun setBackground(v: View, color: Int) {
    val bt = buttonOf(v)
    if (bt != null) {
        bt.fill = color
        restyleButton(v)
    } else if (v is VexShape) {
        v.backColor = color
        v.invalidate()
    } else {
        paintOf(v).fill = color
    }
}

// Sets the border of [v], inside its edges along its clip outline, to
// [color] and [width] dp.
internal fun setBorder(v: View, color: Int, width: Double) {
    if (v is VexShape) return
    val p = paintOf(v)
    p.stroke = color
    p.strokeWidth = (width * v.resources.displayMetrics.density).toFloat()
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

// Sets the tint of [v] to [color], or the accent for null: a button's
// look and a label's links.
internal fun setTint(v: View, color: Int?) {
    (v as VexView).state.tint = color
    val bt = buttonOf(v)
    if (bt != null) {
        bt.tint = color
        restyleButton(v)
    } else if (v is VexStyled) {
        v.restyle()
    } else if (v is VexField) {
        v.refresh()
    } else if (v is TextView) {
        v.setLinkTextColor(color ?: Backend.semantic(SemanticColor.ACCENT))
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

// Draws the button's look: its background colour, the look's shape in the
// tint and the title colour. A press dims the button ([VexButton.setPressed]).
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
    v.compoundDrawableTintList = v.textColors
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
    v.background = when (layers.size) {
        0 -> null
        1 -> layers[0]
        else -> LayerDrawable(layers.toTypedArray())
    }
    v.requestLayout()
    var h = ((if (shaped(look)) 24 else 12) * density).toInt()
    if (v.flush && !shaped(look)) h = 0
    if (v.iconOnly) h = maxOf(0, ((48 * density - v.textSize * 1.2f) / 2).toInt())
    val pv = ((if (look == ButtonStyleCase.PLAIN) 6 else 10) * density).toInt()
    v.setPadding(h, pv, h, pv)
    v.minHeight = if (v.iconOnly) (48 * density).toInt() else if (look == ButtonStyleCase.PLAIN) 0 else (40 * density).toInt()
    v.minWidth = if (v.iconOnly) (48 * density).toInt() else 0
}

// Shows the icon of [v] before its title, at the title's line height, in
// the title's colour, and the title unless only the icon is drawn.
internal fun buttonIcon(v: VexButton) {
    val id = iconId(v.context, v.icon)
    val d = if (id == 0) null else v.context.getDrawable(id)?.mutate()
    if (d != null) {
        val side = Math.round(v.textSize * 1.2f)
        d.setBounds(0, 0, side, side)
    }
    v.setCompoundDrawablesRelative(d, null, null, null)
    v.compoundDrawablePadding = if (d != null && !v.iconOnly) (6 * v.resources.displayMetrics.density).toInt() else 0
    v.compoundDrawableTintList = v.textColors
    v.text = if (v.iconOnly && d != null) "" else v.title
    buttonLabel(v)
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
    styleText(v)
}

// Reads [v] to assistive technologies as its label set, else its title.
internal fun buttonLabel(v: VexButton) {
    v.contentDescription = v.label ?: v.title.ifEmpty { null }
}

// Sets the state assistive technologies read after the role and label of
// [v], such as "on" or "50 percent", or none for null; API 30 and later,
// where the platform reads it.
internal fun setStateDescription(v: View, state: CharSequence?) {
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) v.stateDescription = state
}

// The drawable resource found for each asset name looked up.
private val drawableIds = HashMap<String, Int>()

// Returns the drawable resource of the app named [name], or 0: the one the
// Gradle plugin made from assets/images, else the name as it is, else
// lowercased with characters a resource name can't hold as underscores, so
// VexMark finds vexmark.
@SuppressLint("DiscouragedApi")
internal fun drawableId(context: Context, name: String): Int {
    if (name.isEmpty()) return 0
    drawableIds[name]?.let { return it }
    val res = context.resources
    var id = res.getIdentifier(assetResourceName(name), "drawable", context.packageName)
    if (id == 0) id = res.getIdentifier(name, "drawable", context.packageName)
    if (id == 0) id = res.getIdentifier(name.lowercase().replace(Regex("[^a-z0-9_]"), "_"), "drawable", context.packageName)
    drawableIds[name] = id
    return id
}

// Returns the resource name the Gradle plugin gives the asset [name]: vx_
// and the FNV-1a hash of its UTF-8 bytes in hex, since resource names hold
// only lower-case letters, digits and underscores.
internal fun assetResourceName(name: String): String {
    var h = -0x340d631b7bdddcdbL
    for (b in name.toByteArray(Charsets.UTF_8)) {
        h = h xor (b.toLong() and 0xff)
        h *= 0x100000001b3L
    }
    return "vx_" + java.lang.Long.toHexString(h).padStart(16, '0')
}

// The names of the assets bundled as templates, from package.toml's
// [assets] table, read once.
private var templateNames: Set<String>? = null

// Returns the names of the assets bundled as templates.
@SuppressLint("DiscouragedApi")
internal fun templateAssets(context: Context): Set<String> {
    templateNames?.let { return it }
    val res = context.resources
    val id = res.getIdentifier("vx_template_assets", "array", context.packageName)
    val names = if (id == 0) emptySet() else res.getStringArray(id).toHashSet()
    templateNames = names
    return names
}

// The band reading DEBUG across the top trailing corner of its bounds,
// clipped to them; it takes no touches, so they reach the views below.
internal class VexBadge(context: Context) : ViewGroup(context), VexView {
    override var vexId = 0
    override val state = ViewState()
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

// Gives a label its defaults, the same for drawn and sizing labels.
internal fun labelDefaults(v: VexText) {
    v.includeFontPadding = false
    v.ellipsize = TextUtils.TruncateAt.END
    v.gravity = Gravity.START or Gravity.TOP
    v.textAlignment = View.TEXT_ALIGNMENT_VIEW_START
    v.setLinkTextColor(Backend.semantic(SemanticColor.ACCENT))
    v.highlightColor = Color.TRANSPARENT
    styleText(v)
}
