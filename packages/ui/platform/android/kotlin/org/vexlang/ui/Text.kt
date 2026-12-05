package org.vexlang.ui

import android.graphics.Typeface
import android.text.PrecomputedText
import android.text.SpannableString
import android.text.Spanned
import android.text.TextPaint
import android.text.style.AbsoluteSizeSpan
import android.text.style.ClickableSpan
import android.text.style.ForegroundColorSpan
import android.text.style.StrikethroughSpan
import android.text.style.TypefaceSpan
import android.text.style.UnderlineSpan
import android.util.TypedValue
import android.view.View
import android.widget.TextView
import java.nio.ByteBuffer
import java.nio.ByteOrder

// A backend view that draws text in a font of its own.
internal interface VexFont {
    var fontSize: Double
    var fontWeight: Int
    var fontDesign: Int
    var italic: Boolean
    var family: String
}

private val typefaces = HashMap<Long, Typeface>()
private val families = HashMap<String, Int>()

// Returns the typeface of [family], or of the system family of [design]
// (standard 0, serif 1, rounded 2, monospaced 3) when it is empty, at
// [weight], 100 to 900. A family the platform doesn't have is the system
// font, as Typeface.create gives it.
internal fun typeface(design: Int, weight: Int, italic: Boolean, family: String = ""): Typeface {
    val f = if (family.isEmpty()) 0 else families.getOrPut(family) { families.size + 1 }
    val key = (f.toLong() shl 32) or (design.toLong() shl 16) or (weight.toLong() shl 1) or (if (italic) 1L else 0L)
    return typefaces.getOrPut(key) {
        val name = family.ifEmpty {
            when (design) {
                1 -> "serif"
                3 -> "monospace"
                else -> "sans-serif"
            }
        }
        Typeface.create(Typeface.create(name, Typeface.NORMAL), weight.coerceIn(1, 1000), italic)
    }
}

// Sets the font of [v] from its font fields, in pixels so the system's
// font scale isn't applied on top of the core's.
internal fun <T> styleText(v: T) where T : TextView, T : VexFont {
    val density = v.resources.displayMetrics.density
    v.setTextSize(TypedValue.COMPLEX_UNIT_PX, (v.fontSize * density).toFloat())
    v.typeface = typeface(v.fontDesign, v.fontWeight, v.italic, v.family)
}

// Laid-out text kept from measuring for the label that shows it, so a label
// given the text it was measured with reuses the glyph measurements instead
// of making them again; bounded, the oldest dropped first.
internal object Precomputed {
    private val cache = object : LinkedHashMap<String, PrecomputedText>(64, 0.75f, true) {
        override fun removeEldestEntry(eldest: MutableMap.MutableEntry<String, PrecomputedText>?) = size > 256
    }

    // Sets [text] on [v], from the cache when the text was laid out with the
    // same paint, else laid out now and kept.
    fun set(v: TextView, text: String) {
        if (text.isEmpty()) {
            v.text = text
            return
        }
        val params = v.textMetricsParams
        val kept = cache[text]
        if (kept != null && kept.params == params) {
            v.text = kept
            return
        }
        val made = PrecomputedText.create(text, params)
        cache[text] = made
        v.text = made
    }

    fun clear() = cache.clear()
}

// A link span of a label, read as a link by assistive technologies, which
// sends the link event with its index when tapped.
internal class VexLink(val index: Int, private val colored: Boolean, private val underlined: Boolean) : ClickableSpan() {
    override fun onClick(widget: View) {
        Events.link(widget, index)
    }

    // Draws the link in the label's tint unless the span sets a colour, and
    // underlines it only when the span asks.
    override fun updateDrawState(ds: TextPaint) {
        if (!colored) ds.color = ds.linkColor
        ds.isUnderlineText = underlined
    }
}

private val spanColor = ColorSource()

// Returns the UTF-16 index of each UTF-8 offset of [s], one past its end
// included.
private fun utf16Offsets(s: String): IntArray {
    val bytes = s.toByteArray(Charsets.UTF_8)
    val at = IntArray(bytes.size + 1)
    var i = 0
    var k = 0
    while (i < bytes.size) {
        val c = bytes[i].toInt() and 0xff
        val len = if (c < 0x80) 1 else if (c < 0xE0) 2 else if (c < 0xF0) 3 else 4
        for (j in 0 until len) if (i + j <= bytes.size) at[minOf(i + j, bytes.size)] = k
        i += len
        k += if (len == 4) 2 else 1
    }
    at[bytes.size] = k
    return at
}

// Returns [text] with the encoded [spans] laid over it, on a label whose
// font is [base] at [size] dp; adds the index of each link span to [links].
internal fun spanned(text: String, spans: ByteArray, view: TextView, base: VexFont, links: ArrayList<Int>?): CharSequence {
    val b = ByteBuffer.wrap(spans).order(ByteOrder.LITTLE_ENDIAN)
    if (spans.size < 4) return text
    val out = SpannableString(text)
    val at = utf16Offsets(text)
    val density = view.resources.displayMetrics.density
    val count = b.getInt(0)
    var pos = 4
    for (i in 0 until count) {
        if (spans.size - pos < 12) break
        val start = b.getInt(pos)
        val end = b.getInt(pos + 4)
        val set = b.getInt(pos + 8)
        pos += 12
        fun bit(n: Int) = set and (1 shl n) != 0
        var size = base.fontSize
        var weight = 400
        var design = 0
        var family = ""
        var colorAt = -1
        var darkAt = -1
        if (bit(SpanBit.SIZE)) { size = b.getDouble(pos); pos += 8 }
        if (bit(SpanBit.WEIGHT)) { weight = b.getInt(pos); pos += 4 }
        if (bit(SpanBit.DESIGN)) { design = b.getInt(pos); pos += 4 }
        if (bit(SpanBit.FAMILY)) {
            val n = b.getInt(pos)
            family = String(spans, pos + 4, n, Charsets.UTF_8)
            pos += (4 + n + 1 + 3) and 3.inv()
        }
        if (bit(SpanBit.COLOR)) { colorAt = pos; pos += 20 }
        if (bit(SpanBit.DARK_COLOR)) { darkAt = pos; pos += 20 }
        if (start > end || end >= at.size) continue
        val s = at[start]
        val e = at[end]
        if (s >= e) continue
        val fontBits = (1 shl SpanBit.SIZE) or (1 shl SpanBit.WEIGHT) or (1 shl SpanBit.DESIGN) or
            (1 shl SpanBit.ITALIC) or (1 shl SpanBit.FAMILY)
        if (set and fontBits != 0) {
            if (bit(SpanBit.SIZE)) out.setSpan(AbsoluteSizeSpan(Math.round(size * density).toInt()), s, e, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
            out.setSpan(TypefaceSpan(typeface(design, weight, bit(SpanBit.ITALIC), family)), s, e, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
        }
        if (colorAt >= 0) {
            spanColor.readSpan(b, colorAt, darkAt)
            out.setSpan(ForegroundColorSpan(spanColor.resolve()), s, e, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
        }
        if (bit(SpanBit.UNDERLINE)) out.setSpan(UnderlineSpan(), s, e, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
        if (bit(SpanBit.STRIKETHROUGH)) out.setSpan(StrikethroughSpan(), s, e, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
        if (bit(SpanBit.LINK)) {
            out.setSpan(VexLink(i, colorAt >= 0, bit(SpanBit.UNDERLINE)), s, e, Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
            links?.add(i)
        }
    }
    return out
}

// Returns the link of [v] under ([x], [y]) in pixels inside it, or null;
// a touch a few dp beside a link's glyphs still finds it.
internal fun linkAt(v: TextView, x: Float, y: Float): VexLink? {
    val layout = v.layout ?: return null
    val text = v.text as? Spanned ?: return null
    val px = x - v.totalPaddingLeft + v.scrollX
    val py = y - v.totalPaddingTop + v.scrollY
    val line = layout.getLineForVertical(py.toInt())
    val slop = 4 * v.resources.displayMetrics.density
    if (py < layout.getLineTop(line) - slop || py > layout.getLineBottom(line) + slop) return null
    if (px < layout.getLineLeft(line) - slop || px > layout.getLineRight(line) + slop) return null
    val offset = layout.getOffsetForHorizontal(line, px)
    val found = text.getSpans(offset, offset, VexLink::class.java)
    if (found.isNotEmpty()) return found[0]
    if (offset > 0) {
        val before = text.getSpans(offset - 1, offset, VexLink::class.java)
        if (before.isNotEmpty()) return before[0]
    }
    return null
}

// Returns the middle of link span [index] of [v] in pixels inside it, or
// null when it has no such link.
internal fun linkCentre(v: TextView, index: Int): Pair<Float, Float>? {
    val layout = v.layout ?: return null
    val text = v.text as? Spanned ?: return null
    val link = text.getSpans(0, text.length, VexLink::class.java).firstOrNull { it.index == index } ?: return null
    val start = text.getSpanStart(link)
    val end = text.getSpanEnd(link)
    val line = layout.getLineForOffset(start)
    val endLine = layout.getLineForOffset(end)
    val x0 = layout.getPrimaryHorizontal(start)
    val x1 = if (endLine == line) layout.getPrimaryHorizontal(end) else layout.getLineRight(line)
    val y = (layout.getLineTop(line) + layout.getLineBottom(line)) / 2f
    return Pair((x0 + x1) / 2 + v.totalPaddingLeft, y + v.totalPaddingTop)
}
