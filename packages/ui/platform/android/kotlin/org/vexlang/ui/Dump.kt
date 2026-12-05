package org.vexlang.ui

import android.text.TextUtils
import android.view.View
import android.widget.TextView

// The native tree read back from the views, printed as the headless backend
// prints its own, for the view tests.
internal object Dump {
    // Returns the tree under [root], one line per view after its id and a
    // tab, the window's line first; [safe] is the safe area in dp.
    fun tree(root: VexRootView, safe: DoubleArray): String {
        val d = root.resources.displayMetrics.density.toDouble()
        val rtl = root.layoutDirection == View.LAYOUT_DIRECTION_RTL
        val out = StringBuilder()
        out.append("0\twindow ").append(number(root.width / d)).append('x').append(number(root.height / d))
            .append(" scale ").append(number(d)).append(if (rtl) " rtl" else " ltr")
            .append(" safe ").append(safe.joinToString(",") { number(it) })
        for (i in 0 until root.childCount) describe(root.getChildAt(i), 1, d, out)
        return out.toString()
    }

    private fun describe(v: View, depth: Int, d: Double, out: StringBuilder) {
        val id = (v as? VexView)?.vexId ?: return
        if (Backend.view(id) !== v) return
        val kind = Backend.kindOf(id)
        val props = v.state.props
        out.append('\n').append(id.toUInt()).append('\t')
        repeat(depth) { out.append("  ") }
        out.append(kindNames.getOrElse(kind) { "$kind" })
        if (props and (1L shl Prop.TEXT) != 0L) out.append(' ').append(value(v, kind, Prop.TEXT))
        val rest = ArrayList<String>()
        for (p in 1 until minOf(64, propNames.size)) {
            if (p == Prop.TEXT || props and (1L shl p) == 0L) continue
            rest.add("${propNames[p]}=${value(v, kind, p)}")
        }
        traits(v, kind)?.let { rest.add("traits=$it") }
        rest.sort()
        for (r in rest) out.append(' ').append(r)
        val on = Backend.eventsOf(id)
        val events = ArrayList<String>()
        for (e in 1 until eventNames.size) if (on and (1 shl e) != 0) events.add(eventNames[e])
        events.sort()
        if (events.isNotEmpty()) out.append(" on=").append(events.joinToString(","))
        out.append(' ').append(number(v.left / d)).append(',').append(number(v.top / d))
            .append(' ').append(number(v.width / d)).append('x').append(number(v.height / d))
        if (v is VexContainer) {
            for (i in 0 until v.childCount) describe(v.getChildAt(i), depth + 1, d, out)
        }
    }

    // Returns the traits assistive technologies read [v] with, by the names
    // the headless backend prints, or null for none it names.
    private fun traits(v: View, kind: Int): String? = when {
        v.importantForAccessibility == View.IMPORTANT_FOR_ACCESSIBILITY_NO -> null
        kind == Kind.BUTTON -> "button"
        kind == Kind.CONTAINER && v.contentDescription != null && v.isScreenReaderFocusable -> "staticText"
        else -> null
    }

    private fun quoted(s: CharSequence?): String {
        val t = (s ?: "").toString().replace("\\", "\\\\").replace("\"", "\\\"").replace("\n", "\\n")
        return "\"$t\""
    }

    private fun bool(b: Boolean) = if (b) "true" else "false"

    private fun case(prop: Int, c: Int): String = caseNames.getOrNull(prop)?.getOrNull(c) ?: "$c"

    // Returns the colour source in [slot] of [v] in its printed form, or the
    // colour [shown] when the view shows another than the source resolves to.
    private fun color(v: View, slot: Int, shown: Int? = null): String {
        val src = (v as VexView).state.colorOrNull(slot) ?: return "?"
        if (shown != null && shown != src.resolve()) return rgba(shown)
        return src.print()
    }

    private fun rgba(c: Int): String {
        fun f(shift: Int) = number(((c ushr shift) and 0xff) / 255.0)
        return "rgba(${f(16)},${f(8)},${f(0)},${f(24)})"
    }

    // Returns the value of the property [prop] that [v] of [kind] shows, in
    // its printed form.
    private fun value(v: View, kind: Int, prop: Int): String {
        val s = (v as VexView).state
        return when (prop) {
            Prop.TEXT -> quoted(if (v is VexText) v.plain else (v as? TextView)?.text)
            Prop.BACKGROUND -> color(v, ColorSlot.BACKGROUND, (v.background as? VexPaint)?.fill?.takeIf { v !is VexButton && v !is VexShape })
            Prop.HIDDEN -> bool(v.visibility != View.VISIBLE)
            Prop.COLOR -> color(v, ColorSlot.COLOR, if (v is VexText) v.currentTextColor else null)
            Prop.ENABLED -> bool(v.isEnabled)
            Prop.ACCESSIBILITY_LABEL -> quoted(if (v is VexButton) v.label else v.contentDescription)
            Prop.ASSET -> quoted((v as VexImage).asset)
            Prop.URL -> quoted((v as VexImage).url)
            Prop.FONT_SIZE -> number((v as? VexFont)?.fontSize ?: 0.0)
            Prop.FONT_WEIGHT -> "${(v as? VexFont)?.fontWeight ?: 0}"
            Prop.FONT_DESIGN -> "${(v as? VexFont)?.fontDesign ?: 0}"
            Prop.ITALIC -> bool((v as? VexFont)?.italic == true)
            Prop.FONT_FAMILY -> quoted((v as? VexFont)?.family)
            Prop.CORNER_RADIUS -> number((v.outlineProvider as? VexOutline)?.radiusDp ?: 0.0)
            Prop.CLIP_OUTLINE -> case(prop, clipShape(v))
            Prop.LINE_LIMIT -> (v as TextView).maxLines.let { if (it == Int.MAX_VALUE) "0" else "$it" }
            Prop.TEXT_ALIGNMENT -> case(
                prop,
                when ((v as TextView).textAlignment) {
                    View.TEXT_ALIGNMENT_CENTER -> TextAlignmentCase.CENTER
                    View.TEXT_ALIGNMENT_VIEW_END -> TextAlignmentCase.TRAILING
                    else -> TextAlignmentCase.LEADING
                },
            )
            Prop.TRUNCATION -> case(
                prop,
                when ((v as TextView).ellipsize) {
                    TextUtils.TruncateAt.START -> TruncationCase.HEAD
                    TextUtils.TruncateAt.MIDDLE -> TruncationCase.MIDDLE
                    else -> TruncationCase.TAIL
                },
            )
            Prop.SELECTABLE -> bool((v as TextView).isTextSelectable)
            Prop.SPANS -> spans((v as VexText).spans ?: ByteArray(0))
            Prop.BORDER_COLOR -> color(v, ColorSlot.BORDER)
            Prop.BORDER_WIDTH -> number(s.borderWidth)
            Prop.SHADOW_COLOR -> color(v, ColorSlot.SHADOW)
            Prop.SHADOW_RADIUS -> number(s.shadowRadius)
            Prop.SHADOW_OFFSET -> "${number(s.shadowX)}x${number(s.shadowY)}"
            Prop.ALPHA -> if (v.alpha == s.alpha.toFloat()) number(s.alpha) else number(v.alpha.toDouble())
            Prop.TINT -> color(v, ColorSlot.TINT)
            Prop.OUTLINE -> case(prop, (v as VexShape).outline)
            Prop.OUTLINE_RADIUS -> number((v as VexShape).outlineRadius)
            Prop.FILL -> color(v, ColorSlot.FILL, (v as VexShape).paint.fill)
            Prop.STROKE_COLOR -> color(v, ColorSlot.STROKE, (v as VexShape).paint.stroke)
            Prop.STROKE_WIDTH -> number(s.borderWidth)
            Prop.BUTTON_STYLE -> case(prop, (v as VexButton).look)
            Prop.ROLE -> case(prop, (v as VexButton).role)
            Prop.BUTTON_RADIUS -> number((v as VexButton).radius)
            else -> "?"
        }
    }

    // Returns the encoded spans [p] in their printed form, as the headless
    // backend prints them.
    fun spans(p: ByteArray): String {
        val b = java.nio.ByteBuffer.wrap(p).order(java.nio.ByteOrder.LITTLE_ENDIAN)
        if (p.size < 4) return "malformed(${p.size})"
        val count = b.getInt(0)
        var pos = 4
        val out = ArrayList<String>()
        val color = ColorSource()
        for (i in 0 until count) {
            if (p.size - pos < 12) return "malformed(${p.size})"
            val start = b.getInt(pos).toUInt()
            val end = b.getInt(pos + 4).toUInt()
            val set = b.getInt(pos + 8)
            pos += 12
            fun bit(n: Int) = set and (1 shl n) != 0
            val parts = arrayListOf("$start..$end")
            var size = 0.0
            var weight = 0
            var design = 0
            if (bit(SpanBit.SIZE)) { size = b.getDouble(pos); pos += 8 }
            if (bit(SpanBit.WEIGHT)) { weight = b.getInt(pos); pos += 4 }
            if (bit(SpanBit.DESIGN)) { design = b.getInt(pos); pos += 4 }
            var family: String? = null
            if (bit(SpanBit.FAMILY)) {
                val n = b.getInt(pos)
                family = String(p, pos + 4, n, Charsets.UTF_8)
                pos += (4 + n + 1 + 3) and 3.inv()
            }
            var colorAt = -1
            var darkAt = -1
            if (bit(SpanBit.COLOR)) { colorAt = pos; pos += 20 }
            if (bit(SpanBit.DARK_COLOR)) { darkAt = pos; pos += 20 }
            if (set == 0) continue
            if (bit(SpanBit.SIZE)) {
                parts.add("size=${number(size)}")
                if (weight != 400) parts.add("w$weight")
                if (design != 0) parts.add("design=$design")
            }
            if (bit(SpanBit.ITALIC)) parts.add("italic")
            if (family != null) parts.add("family=${quoted(family)}")
            if (colorAt >= 0) {
                color.readSpan(b, colorAt, darkAt)
                parts.add("color=${color.print()}")
            }
            if (bit(SpanBit.UNDERLINE)) parts.add("underline")
            if (bit(SpanBit.STRIKETHROUGH)) parts.add("strikethrough")
            if (bit(SpanBit.LINK)) parts.add("link")
            out.add(parts.joinToString(" "))
        }
        return "[${out.joinToString(", ")}]"
    }
}
