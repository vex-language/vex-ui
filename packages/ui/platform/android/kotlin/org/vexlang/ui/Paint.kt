package org.vexlang.ui

import android.graphics.Canvas
import android.graphics.Color
import android.graphics.ColorFilter
import android.graphics.Outline
import android.graphics.Paint
import android.graphics.PixelFormat
import android.graphics.Rect
import android.graphics.RectF
import android.graphics.RenderNode
import android.graphics.drawable.Drawable
import android.view.View

// What the backend keeps for a view beyond what the platform view holds:
// the properties set, the sources of its colours, and the paint modifiers
// as they were asked for.
internal class ViewState {
    // The properties set, one bit each, which the printed tree shows.
    private var props = 0L
    private var moreProps = 0L
    private var lastProps = 0L
    private val colors = arrayOfNulls<ColorSource>(ColorSlot.COUNT)
    var alpha = 1.0
    // The transform, as the scale, rotation, tilt, perspective and anchor
    // properties set it.
    var scaleX = 1.0
    var scaleY = 1.0
    var rotation = 0.0
    var tiltX = 0.0
    var tiltY = 0.0
    var perspective = 1000.0
    var anchorX = 0.5
    var anchorY = 0.5
    var borderWidth = 0.0
    var shadowRadius = 0.0
    var shadowX = 0.0
    var shadowY = 0.0
    // The node that casts the view's shadow, drawn by its parent before it.
    var shadow: RenderNode? = null
    // The colour the view's tint resolves to, or null for the accent.
    var tint: Int? = null
    // The view's encoded menu, or null for none.
    var menu: ByteArray? = null
    // The view's test id, reported as its resource name, or null for none.
    var testId: String? = null

    // Returns the source of the colour in [slot], made on first use.
    fun color(slot: Int): ColorSource = colors[slot] ?: ColorSource().also { colors[slot] = it }

    // Returns the source of the colour in [slot], or null when none was set.
    fun colorOrNull(slot: Int): ColorSource? = colors[slot]

    // Marks the property [prop] as set.
    fun mark(prop: Int) {
        if (prop < 64) {
            props = props or (1L shl prop)
        } else if (prop < 128) {
            moreProps = moreProps or (1L shl (prop - 64))
        } else if (prop < 192) {
            lastProps = lastProps or (1L shl (prop - 128))
        }
    }

    // Returns whether the property [prop] was set.
    fun has(prop: Int): Boolean =
        if (prop < 64) {
            props and (1L shl prop) != 0L
        } else if (prop < 128) {
            moreProps and (1L shl (prop - 64)) != 0L
        } else {
            prop < 192 && lastProps and (1L shl (prop - 128)) != 0L
        }

    fun clear() {
        props = 0L
        moreProps = 0L
        lastProps = 0L
        colors.fill(null)
        alpha = 1.0
        scaleX = 1.0
        scaleY = 1.0
        rotation = 0.0
        tiltX = 0.0
        tiltY = 0.0
        perspective = 1000.0
        anchorX = 0.5
        anchorY = 0.5
        borderWidth = 0.0
        shadowRadius = 0.0
        shadowX = 0.0
        shadowY = 0.0
        shadow = null
        tint = null
        menu = null
        testId = null
    }
}

// The background a view draws: a fill and a stroke inside its edges along
// an outline, which is also the outline its shadow and clip follow. A
// shape's whole look; for other views the background colour and border.
internal class VexPaint : Drawable() {
    private val fillPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.FILL }
    private val strokePaint = Paint(Paint.ANTI_ALIAS_FLAG).apply { style = Paint.Style.STROKE }
    private val rect = RectF()
    var fill = 0
        set(v) { field = v; fillPaint.color = if (gradient != null) Color.BLACK else v; invalidateSelf() }
    // The gradient filling the outline in place of [fill], or null.
    private var gradient: GradientSource? = null
    private var density = 1f
    var stroke = 0
        set(v) { field = v; strokePaint.color = v; invalidateSelf() }
    // The stroke's width in pixels.
    var strokeWidth = 0f
        set(v) { field = v; strokePaint.strokeWidth = v; invalidateSelf() }
    // The outline as a clipOutline case and the rounded rectangle's radius
    // in pixels.
    var shape = ClipOutlineCase.RECTANGLE
        set(v) { field = v; invalidateSelf() }
    var radius = 0f
        set(v) { field = v; invalidateSelf() }

    // Fills with [g] in place of [fill], or with [fill] again for null, at
    // [density] pixels per point.
    fun setGradient(g: GradientSource?, density: Float) {
        gradient = g
        this.density = density
        fillPaint.color = if (g != null) Color.BLACK else fill
        reshade()
        invalidateSelf()
    }

    // Builds the gradient's shader for the bounds and appearance.
    private fun reshade() {
        val g = gradient
        val b = bounds
        fillPaint.shader = if (g == null || b.isEmpty) {
            null
        } else {
            g.shader(b.left.toFloat(), b.top.toFloat(), b.width().toFloat(), b.height().toFloat(), density, layoutDirection == View.LAYOUT_DIRECTION_RTL)
        }
    }

    override fun onBoundsChange(bounds: Rect) {
        if (gradient != null) reshade()
    }

    override fun onLayoutDirectionChanged(layoutDirection: Int): Boolean {
        if (gradient != null) reshade()
        return gradient != null
    }

    override fun draw(canvas: Canvas) {
        val b = bounds
        if (fill ushr 24 != 0 || gradient != null) {
            rect.set(b)
            drawShape(canvas, fillPaint)
        }
        if (strokeWidth > 0 && stroke ushr 24 != 0) {
            val half = strokeWidth / 2
            rect.set(b.left + half, b.top + half, b.right - half, b.bottom - half)
            drawShape(canvas, strokePaint)
        }
    }

    // Draws the outline of [rect] with [p]; radii are kept to half the
    // shorter side, measured on the whole bounds.
    private fun drawShape(canvas: Canvas, p: Paint) {
        val half = minOf(bounds.width(), bounds.height()) / 2f
        val inset = (bounds.width() - rect.width()) / 2
        when (shape) {
            ClipOutlineCase.ROUNDED_RECTANGLE -> {
                val r = (minOf(radius, half) - inset).coerceAtLeast(0f)
                canvas.drawRoundRect(rect, r, r, p)
            }
            ClipOutlineCase.CAPSULE -> {
                val r = (half - inset).coerceAtLeast(0f)
                canvas.drawRoundRect(rect, r, r, p)
            }
            ClipOutlineCase.CIRCLE -> canvas.drawCircle(rect.centerX(), rect.centerY(), (half - inset).coerceAtLeast(0f), p)
            else -> canvas.drawRect(rect, p)
        }
    }

    override fun getOutline(outline: Outline) {
        val b = bounds
        outlineOf(shape, radius, b.width(), b.height(), outline)
        outline.offset(b.left, b.top)
        outline.alpha = if (fill ushr 24 == 0) 0f else (fill ushr 24) / 255f
    }

    override fun setAlpha(alpha: Int) {}

    override fun setColorFilter(colorFilter: ColorFilter?) {}

    @Deprecated("Deprecated in Java")
    override fun getOpacity(): Int = PixelFormat.TRANSLUCENT
}

// Sets the transform of [v] from its state: scale and rotation, the tilt
// around the vertical axis then the horizontal one, seen from the
// perspective's distance, around its anchor.
internal fun applyTransform(v: View) {
    val s = (v as VexView).state
    v.scaleX = s.scaleX.toFloat()
    v.scaleY = s.scaleY.toFloat()
    v.rotation = s.rotation.toFloat()
    v.rotationX = s.tiltX.toFloat()
    v.rotationY = s.tiltY.toFloat()
    // The camera distance is in inches of the screen's density, which the
    // renderer measures at 72 points to the inch.
    val m = v.resources.displayMetrics
    v.cameraDistance = (s.perspective * m.density * m.densityDpi / 72.0).toFloat()
    placePivot(v)
    if (s.shadow != null) (v.parent as? View)?.invalidate()
}

// Places the pivot of [v] at its anchor for its frame, mirrored right to
// left.
internal fun placePivot(v: View) {
    val s = (v as VexView).state
    if (s.anchorX == 0.5 && s.anchorY == 0.5) {
        v.resetPivot()
        return
    }
    val f = v.layoutParams as? Frame ?: return
    val x = if (v.layoutDirection == View.LAYOUT_DIRECTION_RTL) 1 - s.anchorX else s.anchorX
    v.pivotX = (x * f.width).toFloat()
    v.pivotY = (s.anchorY * f.height).toFloat()
}

// Returns the paint of [v]'s background, made and set on first use.
internal fun paintOf(v: View): VexPaint =
    v.background as? VexPaint ?: VexPaint().also {
        it.shape = clipShape(v).takeIf { s -> s != ClipOutlineCase.NONE } ?: ClipOutlineCase.RECTANGLE
        it.radius = (v.outlineProvider as? VexOutline)?.radius ?: 0f
        v.background = it
    }

// Makes the background of [v] follow its clip outline, so its border and
// fill have the clip's corners.
internal fun followClip(v: View) {
    val p = v.background as? VexPaint ?: return
    if (v is VexShape) return
    p.shape = clipShape(v).takeIf { it != ClipOutlineCase.NONE } ?: ClipOutlineCase.RECTANGLE
    p.radius = (v.outlineProvider as? VexOutline)?.radius ?: 0f
}

// Sets the shadow of [v] from its state: a node of its own outline at an
// elevation of the radius asked for, which its parent draws just before
// it, so the shadow keeps the view's place among its siblings rather than
// lifting it above them as an elevation on the view would. Android places
// its light itself, so the offset is kept only for the printed tree.
internal fun updateShadow(v: View) {
    val s = (v as VexView).state
    val color = s.colorOrNull(ColorSlot.SHADOW)?.resolve() ?: 0
    if (s.shadowRadius <= 0 || color ushr 24 == 0) {
        s.shadow = null
        (v.parent as? View)?.invalidate()
        return
    }
    val node = s.shadow ?: RenderNode("shadow").also { s.shadow = it }
    node.elevation = (s.shadowRadius * v.resources.displayMetrics.density).toFloat()
    node.spotShadowColor = color
    node.ambientShadowColor = color
    (v.parent as? View)?.invalidate()
}

private val shadowOutline = Outline()

// Draws the shadow of [child] of [parent] on [canvas], before the child.
internal fun drawShadow(canvas: Canvas, child: View) {
    val node = (child as? VexView)?.state?.shadow ?: return
    if (child.visibility != View.VISIBLE || !canvas.isHardwareAccelerated || child.width == 0 || child.height == 0) return
    shadowOutline.setEmpty()
    outlineFor(child, shadowOutline)
    if (shadowOutline.isEmpty) return
    shadowOutline.alpha = 1f
    node.setOutline(shadowOutline)
    node.alpha = child.alpha
    // The shadow is drawn transformed as the child is.
    val m = child.matrix
    val transformed = !m.isIdentity
    if (transformed) {
        canvas.save()
        canvas.translate(child.left.toFloat(), child.top.toFloat())
        canvas.concat(m)
        node.setPosition(0, 0, child.width, child.height)
    } else {
        node.setPosition(child.left, child.top, child.right, child.bottom)
    }
    canvas.enableZ()
    canvas.drawRenderNode(node)
    canvas.disableZ()
    if (transformed) canvas.restore()
}

// Sets [outline] to the outline of [v] for its shadow: its clip, else its
// background's, else that of its one child filling it, as for a clipped
// view whose shadow has a container of its own, else its frame.
private fun outlineFor(v: View, outline: Outline) {
    val clip = clipShape(v)
    if (clip != ClipOutlineCase.NONE) {
        outlineOf(clip, (v.outlineProvider as VexOutline).radius, v.width, v.height, outline)
        return
    }
    val bg = v.background
    if (bg != null && v !is VexButton) {
        bg.getOutline(outline)
        if (!outline.isEmpty) return
    }
    if (v is android.view.ViewGroup && v.childCount == 1) {
        val only = v.getChildAt(0)
        if (only.left == 0 && only.top == 0 && only.width == v.width && only.height == v.height) {
            val inner = clipShape(only)
            if (inner != ClipOutlineCase.NONE) {
                outlineOf(inner, (only.outlineProvider as VexOutline).radius, v.width, v.height, outline)
                return
            }
        }
    }
    outline.setRect(0, 0, v.width, v.height)
}
