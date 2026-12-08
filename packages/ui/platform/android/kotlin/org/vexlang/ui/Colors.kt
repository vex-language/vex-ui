package org.vexlang.ui

import java.nio.ByteBuffer

// A colour as a record gave it: fixed, semantic or dynamic, kept so the
// backend can resolve it again when light and dark switch and print it as
// it was asked for. One is kept per colour property of a view and reused.
internal class ColorSource {
    private val light = FloatArray(4)
    private var lightSemantic = 0
    private val dark = FloatArray(4)
    private var darkSemantic = 0
    var dynamic = false
        private set
    // The gradient the record gave, whose first colour this colour holds,
    // or null for a colour.
    var gradient: GradientSource? = null
        private set

    // Whether the colour depends on light and dark.
    val varies get() = dynamic || lightSemantic != 0 || gradient != null

    // Whether the colour is clear, which an image's blend colour is for none.
    val isClear get() = !dynamic && lightSemantic == 0 && light[3] == 0f

    // Reads the color or dynamicColor payload at [at] of the record of
    // value kind [value].
    fun read(b: ByteBuffer, at: Int, value: Int) {
        if (value == Value.GRADIENT) {
            gradient = GradientSource(b, at)
            readStop(b, at + 28)
            return
        }
        gradient = null
        readOne(b, at, light).also { lightSemantic = it }
        dynamic = value == Value.DYNAMIC_COLOR
        if (dynamic) darkSemantic = readOne(b, at + 20, dark)
    }

    // Reads the light and dark colours of the gradient stop at [at], dynamic
    // when they differ.
    fun readStop(b: ByteBuffer, at: Int) {
        lightSemantic = readOne(b, at, light)
        darkSemantic = readOne(b, at + 20, dark)
        dynamic = lightSemantic != darkSemantic || !light.contentEquals(dark)
    }

    // Reads the colour of the span payload at [at], and its dark side at
    // [darkAt] when it isn't negative.
    fun readSpan(b: ByteBuffer, at: Int, darkAt: Int) {
        lightSemantic = readOne(b, at, light)
        dynamic = darkAt >= 0
        if (dynamic) darkSemantic = readOne(b, darkAt, dark)
    }

    private fun readOne(b: ByteBuffer, at: Int, rgba: FloatArray): Int {
        for (k in 0 until 4) rgba[k] = b.getFloat(at + 4 * k)
        return b.getInt(at + 16)
    }

    // Returns the colour in ARGB for the views' current appearance.
    fun resolve(): Int =
        if (dynamic && Backend.night) resolveOne(dark, darkSemantic) else resolveOne(light, lightSemantic)

    private fun resolveOne(rgba: FloatArray, semantic: Int): Int {
        if (semantic != 0) {
            val c = Backend.semantic(semantic)
            if (rgba[3] == 1f) return c
            val a = Math.round(((c ushr 24) and 0xff) * rgba[3].coerceIn(0f, 1f))
            return (c and 0xffffff) or (a shl 24)
        }
        return argb(rgba[0], rgba[1], rgba[2], rgba[3])
    }

    // Returns the colour in its printed form, as the headless backend
    // prints the record.
    fun print(): String {
        gradient?.let { return it.print() }
        if (!dynamic) return printOne(light, lightSemantic)
        return "dynamic(${printOne(light, lightSemantic)},${printOne(dark, darkSemantic)})"
    }

    private fun printOne(rgba: FloatArray, semantic: Int): String {
        if (semantic != 0) {
            return if (rgba[3] == 1f) "semantic($semantic)" else "semantic($semantic)@${number(rgba[3].toDouble())}"
        }
        return "rgba(${number(rgba[0].toDouble())},${number(rgba[1].toDouble())},${number(rgba[2].toDouble())},${number(rgba[3].toDouble())})"
    }
}

// Returns the extended sRGB colour [r], [g], [b], [a] clamped to sRGB, as
// ARGB; views take 8-bit colours.
internal fun argb(r: Float, g: Float, b: Float, a: Float): Int {
    fun byte(v: Float) = Math.round(v.coerceIn(0f, 1f) * 255f)
    return (byte(a) shl 24) or (byte(r) shl 16) or (byte(g) shl 8) or byte(b)
}

// The colour properties a view keeps the source of, each with its slot.
internal object ColorSlot {
    const val BACKGROUND = 0
    const val COLOR = 1
    const val BORDER = 2
    const val SHADOW = 3
    const val TINT = 4
    const val FILL = 5
    const val STROKE = 6
    const val BLEND = 7
    const val COUNT = 8

    // Returns the slot of the colour property [prop], or -1.
    fun of(prop: Int): Int = when (prop) {
        Prop.BACKGROUND -> BACKGROUND
        Prop.COLOR -> COLOR
        Prop.BORDER_COLOR -> BORDER
        Prop.SHADOW_COLOR -> SHADOW
        Prop.TINT -> TINT
        Prop.FILL -> FILL
        Prop.STROKE_COLOR -> STROKE
        Prop.BLEND_COLOR -> BLEND
        else -> -1
    }

    // The property of each slot.
    val props = intArrayOf(Prop.BACKGROUND, Prop.COLOR, Prop.BORDER_COLOR, Prop.SHADOW_COLOR, Prop.TINT, Prop.FILL, Prop.STROKE_COLOR, Prop.BLEND_COLOR)
}

// Returns [v] in its printed form: with no decimal point when it is whole,
// else in the fewest digits that read back as [v].
internal fun number(v: Double): String {
    if (v == Math.floor(v) && Math.abs(v) < 1e15) return v.toLong().toString()
    if (!v.isFinite()) return v.toString().lowercase()
    val exact = java.math.BigDecimal(v)
    for (digits in 1..17) {
        val d = exact.round(java.math.MathContext(digits))
        if (d.toDouble() == v) return d.stripTrailingZeros().toPlainString()
    }
    return exact.toPlainString()
}
