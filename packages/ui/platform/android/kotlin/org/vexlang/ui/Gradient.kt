package org.vexlang.ui

import android.graphics.LinearGradient
import android.graphics.Matrix
import android.graphics.RadialGradient
import android.graphics.Shader
import android.graphics.SweepGradient
import java.nio.ByteBuffer

// A gradient as a record gave it, kept to build its shader again for a new
// size or appearance and to print it as it was asked for.
internal class GradientSource(b: ByteBuffer, at: Int) {
    private val kind = b.getInt(at)
    private val count = b.getInt(at + 4)
    private val geometry = FloatArray(4) { b.getFloat(at + 8 + 4 * it) }
    private val locations = FloatArray(count) { b.getFloat(at + 24 + 48 * it) }
    private val colors = Array(count) { i -> ColorSource().also { it.readStop(b, at + 28 + 48 * i) } }

    // Returns the shader that draws the gradient over the [w] by [h] pixels
    // at [x], [y], at [density] pixels per point, mirrored when [rtl].
    fun shader(x: Float, y: Float, w: Float, h: Float, density: Float, rtl: Boolean): Shader {
        val g = geometry.copyOf()
        if (rtl) g[0] = 1 - g[0]
        if (kind == 0 && rtl) g[2] = 1 - g[2]
        var reversed = false
        if (kind == 2) {
            // A mirrored sweep runs the other way from the mirrored angles; a
            // sweep that goes back is drawn forward with its stops reversed.
            if (rtl) {
                val s = g[2]
                g[2] = 180 - g[3]
                g[3] = 180 - s
                reversed = !reversed
            }
            if (g[3] < g[2]) {
                val s = g[2]
                g[2] = g[3]
                g[3] = s
                reversed = !reversed
            }
        }
        // A negative end radius, in pixels from here, reaches half the
        // shorter side.
        if (kind == 1) g[3] = if (g[3] < 0) minOf(w, h) / 2 else g[3] * density
        // A shader takes at least two colours.
        val n = maxOf(count, 2)
        val argb = IntArray(n)
        val at = FloatArray(n)
        for (i in 0 until n) {
            val from = minOf(i, count - 1)
            val k = if (reversed) count - 1 - from else from
            var l = if (count == 1) i.toFloat() else if (reversed) 1 - locations[k] else locations[k]
            if (kind == 1) {
                val end = maxOf(g[3], 0.0001f)
                l = (g[2] + l * (g[3] - g[2])) / end
            } else if (kind == 2) {
                l = minOf(1f, l * (g[3] - g[2]) / 360f)
            }
            argb[i] = colors[k].resolve()
            at[i] = l
        }
        val cx = x + g[0] * w
        val cy = y + g[1] * h
        return when (kind) {
            1 -> RadialGradient(cx, cy, maxOf(g[3], 0.01f), argb, at, Shader.TileMode.CLAMP)
            2 -> SweepGradient(cx, cy, argb, at).also { s ->
                s.setLocalMatrix(Matrix().also { it.setRotate(g[2], cx, cy) })
            }
            else -> LinearGradient(cx, cy, x + g[2] * w, y + g[3] * h, argb, at, Shader.TileMode.CLAMP)
        }
    }

    // Returns the gradient in its printed form, as the headless backend
    // prints the record.
    fun print(): String {
        val out = StringBuilder(listOf("linear", "radial", "angular")[kind]).append('(')
        out.append(geometry.joinToString(",") { number(it.toDouble()) })
        for (i in 0 until count) out.append(';').append(colors[i].print()).append('@').append(number(locations[i].toDouble()))
        return out.append(')').toString()
    }
}
