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
        val st = v.state
        out.append('\n').append(id.toUInt()).append('\t')
        repeat(depth) { out.append("  ") }
        out.append(kindNames.getOrElse(kind) { "$kind" })
        // An input the user edited shows its text and cursor, as the
        // headless backend's does, though the core never set them.
        val edited = v is VexField && v.serial > 0
        if (edited || st.has(Prop.TEXT)) out.append(' ').append(value(v, kind, Prop.TEXT))
        val rest = ArrayList<String>()
        for (p in 1 until propNames.size) {
            if (p == Prop.TEXT || !(st.has(p) || (edited && p == Prop.SELECTION))) continue
            rest.add("${propNames[p]}=${value(v, kind, p)}")
        }
        traits(v, kind)?.let { rest.add("traits=$it") }
        if (v is VexField && v.isFocused) rest.add("focused=true")
        if (v is VexScroll && (v.offsetX != 0.0 || v.offsetY != 0.0)) rest.add("offset=${number(v.offsetX)},${number(v.offsetY)}")
        if (v is VexListView && v.offsetY != 0.0) rest.add("offset=0,${number(v.offsetY)}")
        rest.sort()
        for (r in rest) out.append(' ').append(r)
        val on = Backend.eventsOf(id)
        val events = ArrayList<String>()
        for (e in 1 until eventNames.size) if (on and (1 shl e) != 0) events.add(eventNames[e])
        events.sort()
        if (events.isNotEmpty()) out.append(" on=").append(events.joinToString(","))
        out.append(' ').append(number(v.left / d)).append(',').append(number(v.top / d))
            .append(' ').append(number(v.width / d)).append('x').append(number(v.height / d))
        // A list's cells on screen, in the order it added them, and a
        // stack's screens, bottom first, covered ones included.
        val host = Backend.hostOf(v) ?: (v as? VexListView) ?: (v as? VexStack)
        if (host != null) {
            for (i in 0 until host.childCount) describe(host.getChildAt(i), depth + 1, d, out)
        }
    }

    // Returns the traits assistive technologies read [v] with, by the names
    // the headless backend prints, or null for none it names.
    private fun traits(v: View, kind: Int): String? = when {
        kind == Kind.TOGGLE -> if ((v as VexToggle).checkbox) "button,toggleButton" else "switch"
        kind == Kind.SLIDER || kind == Kind.STEPPER -> "adjustable"
        kind == Kind.PROGRESS -> "updatesFrequently"
        kind == Kind.MENU_BUTTON -> "button"
        kind == Kind.PICKER -> when ((v as VexPicker).look) {
            PickerStyleCase.WHEEL -> "adjustable"
            PickerStyleCase.SEGMENTED -> null
            else -> "button"
        }
        v.importantForAccessibility == View.IMPORTANT_FOR_ACCESSIBILITY_NO -> null
        kind == Kind.BUTTON -> if (buttonOf(v)!!.role == RoleCase.LINK) "link" else "button"
        kind == Kind.CONTAINER && v.contentDescription != null && v.isScreenReaderFocusable -> "staticText"
        else -> null
    }

    // Returns a bullet for each character of [s], as a secure field shows it.
    private fun masked(s: String): String {
        val it = java.text.BreakIterator.getCharacterInstance()
        it.setText(s)
        var n = 0
        while (it.next() != java.text.BreakIterator.DONE) n++
        return "\u2022".repeat(n)
    }

    // Returns the text of [v] of [kind] as it shows it.
    private fun textOf(v: View): CharSequence? = when (v) {
        is VexText -> v.plain
        is VexButton -> v.title
        is VexField -> if (v.secure) masked(v.text.toString()) else v.text
        is VexToggle -> v.title
        is VexStepper -> v.title
        is VexProgress -> v.title
        is VexPicker -> v.title
        is VexDatePicker -> v.title
        else -> (v as? TextView)?.text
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
        if (shown != null && src.gradient == null && shown != src.resolve()) return rgba(shown)
        return src.print()
    }

    private fun rgba(c: Int): String {
        fun f(shift: Int) = number(((c ushr shift) and 0xff) / 255.0)
        return "rgba(${f(16)},${f(8)},${f(0)},${f(24)})"
    }

    // Returns the printed value of the code field property [prop] of [c], or
    // null for one it shares with text fields.
    private fun codeValue(c: VexCodeField, prop: Int): String? {
        if (prop in Prop.CODE_IDLE_FILL..Prop.CODE_DISABLED_BORDER_WIDTH) {
            val i = prop - Prop.CODE_IDLE_FILL
            return when (i % 3) {
                0 -> c.fills[i / 3]?.print() ?: "?"
                1 -> c.borders[i / 3]?.print() ?: "?"
                else -> number(c.widths[i / 3])
            }
        }
        return when (prop) {
            Prop.CODE_LENGTH -> "${c.length}"
            Prop.CODE_BOX -> "${number(c.boxWidth)}x${number(c.boxHeight)}"
            Prop.CODE_SPACING -> number(c.spacing)
            Prop.OUTLINE -> case(prop, c.outline)
            Prop.OUTLINE_RADIUS -> number(c.radius)
            Prop.CODE_CURSOR -> case(prop, c.cursorStyle)
            Prop.CODE_ENTRY -> case(prop, c.entry)
            Prop.CODE_ERROR -> bool(c.error)
            Prop.CODE_ERROR_MESSAGE -> quoted(c.message)
            Prop.CODE_OBSCURE -> quoted(c.obscure)
            Prop.CODE_PLACEHOLDER -> quoted(c.hintChar)
            Prop.CODE_HAPTICS -> case(prop, c.haptics)
            Prop.CODE_DISMISS_ON_COMPLETE -> bool(c.dismisses)
            Prop.CODE_CHARACTERS -> case(prop, c.characters)
            Prop.CODE_CUSTOM_CHARACTERS -> quoted(c.custom)
            Prop.CODE_CURSOR_COLOR -> c.cursorColor?.print() ?: "?"
            Prop.CODE_CURSOR_BLINKS -> bool(c.blinks)
            Prop.CODE_READ_ONLY -> bool(c.readOnly)
            Prop.CODE_RIGHT_TO_LEFT -> bool(c.rightToLeft)
            Prop.COLOR -> color(c, ColorSlot.COLOR)
            else -> null
        }
    }

    // Returns the value of the property [prop] that [v] of [kind] shows, in
    // its printed form.
    private fun value(v: View, kind: Int, prop: Int): String {
        val s = (v as VexView).state
        if (v is VexCodeField) codeValue(v, prop)?.let { return it }
        return when (prop) {
            Prop.TEXT -> quoted(textOf(v))
            Prop.BACKGROUND -> color(v, ColorSlot.BACKGROUND, (v.background as? VexPaint)?.fill?.takeIf { buttonOf(v) == null && v !is VexShape })
            Prop.HIDDEN -> bool(v.visibility != View.VISIBLE)
            Prop.COLOR -> color(v, ColorSlot.COLOR, if (v is VexText) v.currentTextColor else null)
            Prop.ENABLED -> bool(v.isEnabled)
            Prop.ACCESSIBILITY_LABEL -> quoted(if (v is VexButton) v.label else v.contentDescription)
            Prop.ASSET -> quoted((v as VexImage).asset)
            Prop.URL -> quoted((v as VexImage).url)
            Prop.IMAGE_DATA -> "bytes(${(v as VexImage).data?.size ?: 0})"
            Prop.CONTENT_MODE -> case(prop, (v as VexImage).mode)
            Prop.RESIZABLE -> bool((v as VexImage).resizable)
            Prop.TEMPLATE -> bool((v as VexImage).templated)
            Prop.IMAGE_ALIGNMENT -> case(prop, (v as VexImage).alignment)
            Prop.TILE -> case(prop, (v as VexImage).tile)
            Prop.CAP_INSETS -> (v as VexImage).caps.joinToString(",") { number(it) }
            Prop.BLEND_COLOR -> color(v, ColorSlot.BLEND)
            Prop.BLEND_MODE -> case(prop, (v as VexImage).blendMode)
            Prop.INTERPOLATION -> case(prop, (v as VexImage).interpolation)
            Prop.FLIPS_FOR_RIGHT_TO_LEFT -> bool((v as VexImage).flips)
            Prop.ANIMATION -> case(prop, (v as VexImage).animation)
            Prop.FILE -> quoted((v as VexImage).file)
            Prop.LOAD_TRANSITION -> case(prop, (v as VexImage).loadTransition)
            Prop.IMAGE_SCALE -> number((v as VexImage).imageScale)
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
            Prop.SCALE -> "${number(s.scaleX)}x${number(s.scaleY)}"
            Prop.ROTATION -> number(s.rotation)
            Prop.TILT -> "${number(s.tiltX)}x${number(s.tiltY)}"
            Prop.PERSPECTIVE -> number(s.perspective)
            Prop.ANCHOR -> "${number(s.anchorX)}x${number(s.anchorY)}"
            Prop.ALPHA -> if (v.alpha == s.alpha.toFloat()) number(s.alpha) else number(v.alpha.toDouble())
            Prop.TINT -> color(v, ColorSlot.TINT)
            Prop.OUTLINE -> case(prop, (v as VexShape).outline)
            Prop.OUTLINE_RADIUS -> number((v as VexShape).outlineRadius)
            Prop.FILL -> color(v, ColorSlot.FILL, (v as VexShape).paint.fill)
            Prop.STROKE_COLOR -> color(v, ColorSlot.STROKE, (v as VexShape).paint.stroke)
            Prop.STROKE_WIDTH -> number(s.borderWidth)
            Prop.BUTTON_STYLE -> case(prop, buttonOf(v)!!.look)
            Prop.ROLE -> case(prop, buttonOf(v)!!.role)
            Prop.BUTTON_RADIUS -> number(buttonOf(v)!!.radius)
            Prop.ICON -> quoted((v as VexButton).icon)
            Prop.ICON_ONLY -> bool((v as VexButton).iconOnly)
            Prop.FLUSH -> bool((v as VexButton).flush)
            Prop.CONTENT -> bool(v is VexContentButton)
            Prop.SYMBOL -> quoted((v as VexImage).symbol)
            Prop.IS_ON -> bool((v as VexToggle).isOn)
            Prop.TOGGLE_STYLE -> case(prop, (v as VexToggle).look)
            Prop.VALUE, Prop.MIN_VALUE, Prop.MAX_VALUE, Prop.STEP -> number(
                when (v) {
                    is VexSlider -> when (prop) {
                        Prop.VALUE -> v.current
                        Prop.MIN_VALUE -> v.low
                        Prop.MAX_VALUE -> v.high
                        else -> v.stride
                    }
                    is VexStepper -> when (prop) {
                        Prop.VALUE -> v.value
                        Prop.MIN_VALUE -> v.low
                        Prop.MAX_VALUE -> v.high
                        else -> v.stride
                    }
                    else -> 0.0
                },
            )
            Prop.PROGRESS -> number((v as VexProgress).progress)
            Prop.PROGRESS_STYLE -> case(prop, (v as VexProgress).look)
            Prop.PLACEHOLDER -> quoted((v as VexField).placeholder)
            Prop.TEXT_SERIAL -> "${(v as VexField).textSerial}"
            Prop.SELECTION -> {
                val f = v as VexField
                val t = f.text.toString()
                "${utf8Offset(t, f.selectionStart)}..${utf8Offset(t, f.selectionEnd)}"
            }
            Prop.KEYBOARD_TYPE -> case(prop, (v as VexField).keyboard)
            Prop.SUBMIT_LABEL -> case(prop, (v as VexField).submit)
            Prop.CONTENT_TYPE -> quoted((v as VexField).contentType)
            Prop.CAPITALIZATION -> case(prop, (v as VexField).capitalization)
            Prop.AUTOCORRECTION -> bool((v as VexField).correction)
            Prop.FIELD_STYLE -> case(prop, (v as VexField).look)
            Prop.SECURE -> bool((v as VexField).secure)
            Prop.CONTENT_SIZE -> "${number((v as VexScroll).contentWidth)}x${number(v.contentHeight)}"
            Prop.CONTENT_INSET -> (v as VexScroll).insets.joinToString(",") { number(it) }
            Prop.SCROLL_AXES -> case(prop, (v as VexScroll).axes)
            Prop.SHOWS_INDICATORS -> bool((v as VexScroll).indicators)
            Prop.KEYBOARD_DISMISS -> case(prop, (v as VexScroll).dismiss)
            Prop.SCROLL_ENABLED -> bool(if (v is VexListView) v.scrolls else (v as VexScroll).scrolls)
            Prop.SCROLL_SNAP -> case(prop, if (v is VexListView) v.snap else (v as VexScroll).snap)
            Prop.SNAP_OFFSETS -> (v as VexScroll).snapOffsets.joinToString(",") { number(it) }
            Prop.OPTIONS -> (v as VexPicker).options.joinToString(",", "[", "]") { quoted(it) }
            // As accessibility services read it, so a picker that hides its
            // choice from them reads back unlike the headless tree.
            Prop.SELECTED_INDEX -> "${(v as VexPicker).spokenIndex()}"
            Prop.PICKER_STYLE -> case(prop, (v as VexPicker).look)
            Prop.SHOWS_TITLE -> bool((v as VexPicker).showsTitle)
            Prop.DATE -> localIso((v as VexDatePicker).date)
            Prop.MIN_DATE -> localIso((v as VexDatePicker).minDate)
            Prop.MAX_DATE -> localIso((v as VexDatePicker).maxDate)
            Prop.DATE_COMPONENTS -> case(prop, (v as VexDatePicker).components)
            Prop.DATE_PICKER_STYLE -> case(prop, (v as VexDatePicker).look)
            Prop.MENU -> s.menu?.let { menuText(it) } ?: "[]"
            Prop.TITLE -> quoted((v as VexScreen).title)
            Prop.TITLE_DISPLAY -> case(prop, (v as VexScreen).titleDisplay)
            Prop.BAR_HIDDEN -> bool((v as VexScreen).barHidden)
            Prop.STATUS_BAR_STYLE -> case(prop, (v as VexScreen).statusStyle)
            Prop.STATUS_BAR_HIDDEN -> bool((v as VexScreen).statusHidden)
            Prop.STATUS_BAR_ANIMATION -> case(prop, (v as VexScreen).statusAnimation)
            Prop.NAV_BAR_STYLE -> case(prop, (v as VexScreen).navStyle)
            Prop.TEST_ID -> quoted(v.createAccessibilityNodeInfo().viewIdResourceName)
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
