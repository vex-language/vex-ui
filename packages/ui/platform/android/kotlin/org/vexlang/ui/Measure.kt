package org.vexlang.ui

import android.view.View.MeasureSpec
import android.view.ViewGroup
import kotlin.math.ceil

// Measurements for layout, made on sizing views set up exactly as the
// drawn ones, so a view given the answer draws what was measured.
internal object Measure {
    // Where a text request's text starts in the scratch buffer.
    private const val TEXT_AT = 48
    private var label: VexText? = null
    private var bytes = ByteArray(256)

    // Drops the sizing views, made in the context of the window the backend
    // was attached to.
    fun release() {
        label = null
    }

    // Measures the text request in the scratch buffer, followed by [length]
    // bytes of UTF-8 and the request's encoded spans, and writes the width,
    // height, both baselines and the line count back as doubles.
    fun text(length: Int) {
        val s = Native.scratch
        val size = s.getDouble(0)
        val width = s.getDouble(8)
        val weight = s.getInt(20)
        val italic = s.getInt(24) != 0
        val wraps = s.getInt(28) != 0
        val lineLimit = s.getInt(32)
        val design = s.getInt(36)
        val spansLength = s.getInt(40)
        if (length > bytes.size) bytes = ByteArray(maxOf(length, bytes.size * 2))
        for (k in 0 until length) bytes[k] = s.get(TEXT_AT + k)
        val text = String(bytes, 0, length, Charsets.UTF_8)
        var spans: ByteArray? = null
        if (spansLength > 0) {
            val at = TEXT_AT + ((length + 7) and 7.inv())
            spans = ByteArray(spansLength)
            for (k in 0 until spansLength) spans[k] = s.get(at + k)
        }

        val v = label ?: VexText(Backend.context()).also {
            // A text view reads its layout params when its text changes.
            it.layoutParams = ViewGroup.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT)
            labelDefaults(it)
            label = it
        }
        v.fontSize = size
        v.fontWeight = weight
        v.fontDesign = design
        v.italic = italic
        v.family = ""
        v.maxLines = if (lineLimit > 0) lineLimit else Int.MAX_VALUE
        v.plain = text
        v.spans = spans
        v.refresh()
        val d = v.resources.displayMetrics.density
        val widthSpec = if (wraps) {
            MeasureSpec.makeMeasureSpec(ceil(width * d).toInt().coerceAtLeast(0), MeasureSpec.AT_MOST)
        } else {
            MeasureSpec.makeMeasureSpec(0, MeasureSpec.UNSPECIFIED)
        }
        v.measure(widthSpec, MeasureSpec.makeMeasureSpec(0, MeasureSpec.UNSPECIFIED))
        val layout = v.layout
        val lines = layout?.lineCount ?: 1
        val first = layout?.getLineBaseline(0) ?: 0
        val last = layout?.getLineBaseline(lines - 1) ?: 0
        s.putDouble(0, if (length == 0) 0.0 else v.measuredWidth / d.toDouble())
        s.putDouble(8, v.measuredHeight / d.toDouble())
        s.putDouble(16, (v.paddingTop + first) / d.toDouble())
        s.putDouble(24, (v.paddingTop + last) / d.toDouble())
        s.putDouble(32, lines.toDouble())
    }

    // Measures a control of [kind] described by the [length] bytes of set
    // records in the scratch buffer, and writes its width and height back.
    // A negative proposal leaves that axis unconstrained.
    fun control(kind: Int, length: Int, width: Double, height: Double) {
        val s = Native.scratch
        val v = Backend.sizing(kind)
        if (v == null) {
            if (Backend.debug) throw IllegalStateException("vxui android: measuring native kind $kind isn't on Android yet")
            s.putDouble(0, 0.0)
            s.putDouble(8, 0.0)
            return
        }
        if (length >= 16) {
            val count = s.getInt(8)
            var at = 16
            repeat(count) {
                val op = s.getShort(at).toInt() and 0xffff
                val value = s.get(at + 2).toInt() and 0xff
                val prop = s.getInt(at + 12)
                if (op == Op.SET && prop > 0 && prop < propKinds.size && propKinds[prop] and (1 shl kind) != 0 &&
                    Backend.fits(prop, value)
                ) {
                    Backend.setProperty(v, prop, s, at)
                }
                at += s.getInt(at + 4)
            }
        }
        val d = v.resources.displayMetrics.density.toDouble()
        if (v is VexImage) {
            if (v.symbol.isNotEmpty()) {
                // An icon is a square of its font's line height, or empty
                // when the app has no drawable of its name.
                val side = if (iconId(v.context, v.symbol) == 0) 0.0 else lineHeight(v)
                s.putDouble(0, side)
                s.putDouble(8, side)
                return
            }
            if (v.url.isNotEmpty()) {
                s.putDouble(0, width.coerceAtLeast(0.0))
                s.putDouble(8, height.coerceAtLeast(0.0))
            } else {
                val image = v.drawable
                s.putDouble(0, (image?.intrinsicWidth ?: 0).coerceAtLeast(0) / d)
                s.putDouble(8, (image?.intrinsicHeight ?: 0).coerceAtLeast(0) / d)
            }
            return
        }
        v.measure(spec(width, d), spec(height, d))
        // A field takes the width offered, and its fitting width with none.
        val w = if (v is VexField && width >= 0 && width.isFinite()) width else v.measuredWidth / d
        s.putDouble(0, w)
        s.putDouble(8, v.measuredHeight / d)
    }

    private val paint = android.text.TextPaint()

    // Returns the line height of the font of [v], in dp, whole.
    private fun lineHeight(v: VexImage): Double {
        val d = v.resources.displayMetrics.density
        paint.textSize = (v.fontSize * d).toFloat()
        paint.typeface = typeface(v.fontDesign, v.fontWeight, v.italic, v.family)
        return ceil(paint.fontSpacing / d.toDouble())
    }

    private fun spec(length: Double, density: Double): Int =
        if (length < 0 || !length.isFinite()) {
            MeasureSpec.makeMeasureSpec(0, MeasureSpec.UNSPECIFIED)
        } else {
            MeasureSpec.makeMeasureSpec(ceil(length * density).toInt(), MeasureSpec.AT_MOST)
        }
}
