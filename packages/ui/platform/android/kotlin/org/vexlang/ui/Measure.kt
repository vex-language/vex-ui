package org.vexlang.ui

import android.view.View.MeasureSpec
import android.view.ViewGroup
import kotlin.math.ceil

// Measurements for layout, made on sizing views set up exactly as the
// drawn ones, so a view given the answer draws what was measured.
internal object Measure {
    private var label: VexText? = null

    // Drops the sizing views, made in the context of the window the backend
    // was attached to.
    fun release() {
        label = null
    }

    // Measures the text request in the scratch buffer, followed by [length]
    // bytes of UTF-8, and writes the width, height, both baselines and the
    // line count back as doubles.
    fun text(length: Int) {
        val s = Native.scratch
        val size = s.getDouble(0)
        val width = s.getDouble(8)
        val weight = s.getInt(20)
        val italic = s.getInt(24) != 0
        val wraps = s.getInt(28) != 0
        val lineLimit = s.getInt(32)
        val design = s.getInt(36)
        val bytes = ByteArray(length)
        for (k in 0 until length) bytes[k] = s.get(40 + k)

        val v = label ?: VexText(Backend.context()).also {
            // A text view reads its layout params when its text changes.
            it.layoutParams = ViewGroup.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT)
            labelDefaults(it)
            label = it
        }
        styleText(v, size, weight, italic, design)
        v.maxLines = if (lineLimit > 0) lineLimit else Int.MAX_VALUE
        v.text = String(bytes, Charsets.UTF_8)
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
                    propValues[prop] == value
                ) {
                    Backend.setProperty(v, prop, s, at)
                }
                at += s.getInt(at + 4)
            }
        }
        val d = v.resources.displayMetrics.density.toDouble()
        if (v is VexImage) {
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
        s.putDouble(0, v.measuredWidth / d)
        s.putDouble(8, v.measuredHeight / d)
    }

    private fun spec(length: Double, density: Double): Int =
        if (length < 0 || !length.isFinite()) {
            MeasureSpec.makeMeasureSpec(0, MeasureSpec.UNSPECIFIED)
        } else {
            MeasureSpec.makeMeasureSpec(ceil(length * density).toInt(), MeasureSpec.AT_MOST)
        }
}
