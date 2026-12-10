package org.vexlang.ui

import android.animation.Animator
import android.animation.AnimatorListenerAdapter
import android.animation.ArgbEvaluator
import android.animation.ObjectAnimator
import android.animation.ValueAnimator
import android.content.Context
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.RectF
import android.os.Build
import android.text.Editable
import android.text.InputFilter
import android.text.TextPaint
import android.text.TextWatcher
import android.view.HapticFeedbackConstants
import android.view.View
import android.view.accessibility.AccessibilityNodeInfo
import android.view.inputmethod.InputMethodManager
import android.view.animation.AccelerateInterpolator
import android.view.animation.LinearInterpolator
import java.nio.ByteBuffer

// A code field: a row of boxes drawn over the field's own hidden text, one
// character a box, with a blinking cursor, entry animations, animated state
// changes and an error shake, each run by an animator on this view.
internal class VexCodeField(context: Context) : VexField(context, multiLine = false) {
    var length = 6
    var boxWidth = 48.0
    var boxHeight = 56.0
    var spacing = 8.0
    var outline = OutlineCase.ROUNDED_RECTANGLE
    var radius = 8.0
    var cursorStyle = CodeCursorCase.BAR
    var entry = CodeEntryCase.SCALE
    var error = false
    var message = ""
    var obscure = ""
    var hintChar = ""
    var haptics = CodeHapticsCase.SELECTION
    var dismisses = true
    var characters = CodeCharactersCase.DIGITS
    var custom = ""
    var readOnly = false
    var blinks = true
    // Whether the row runs right to left, as the core's layout direction
    // says.
    var rightToLeft = false
    // The cursor's colour, null for the label colour.
    var cursorColor: ColorSource? = null
    // The fill and border colours set for each box state, null for the
    // default, and the border widths.
    val fills = arrayOfNulls<ColorSource>(CodeModel.STATES)
    val borders = arrayOfNulls<ColorSource>(CodeModel.STATES)
    val widths = doubleArrayOf(1.0, 2.0, 1.0, 1.0, 1.0)

    // Set once this class's fields exist; the base class calls refresh
    // while it is made.
    private var ready = false
    // The characters drawn.
    private var shown = emptyList<String>()
    private val boxPaint = Paint(Paint.ANTI_ALIAS_FLAG)
    private val ink = TextPaint(Paint.ANTI_ALIAS_FLAG)
    private val rect = RectF()
    private val argb = ArgbEvaluator()
    // The look each box was drawn with when the running state change
    // started, and how far it has gone.
    private var fromFill = IntArray(0)
    private var fromBorder = IntArray(0)
    private var fromWidth = FloatArray(0)
    private var lastFill = IntArray(0)
    private var lastBorder = IntArray(0)
    private var lastWidth = FloatArray(0)
    private var change = 1f
    private var changer: ValueAnimator? = null
    // Each box's entry progress, 1 when shown, and the character a deleted
    // box shows while it leaves.
    private var entered = FloatArray(0)
    private var leaving = arrayOfNulls<String>(0)
    private var entries = arrayOfNulls<ValueAnimator>(0)
    private var blink: ValueAnimator? = null
    private var cursorAlpha = 1f
    private var cursorAt = -1

    init {
        look = FieldStyleCase.BORDERLESS
        keyboard = KeyboardTypeCase.NUMBER
        contentType = "smsOTPCode"
        correction = false
        capitalization = CapitalizationCase.NONE
        inputs()
        importantForAutofill = View.IMPORTANT_FOR_AUTOFILL_YES
        setTextColor(Color.TRANSPARENT)
        setHintTextColor(Color.TRANSPARENT)
        highlightColor = Color.TRANSPARENT
        isCursorVisible = false
        isLongClickable = true
        filters = arrayOf(InputFilter { source, start, end, dest, dstart, dend -> filter(source, start, end, dest, dstart, dend) })
        addTextChangedListener(object : TextWatcher {
            override fun beforeTextChanged(s: CharSequence, start: Int, count: Int, after: Int) {}

            override fun onTextChanged(s: CharSequence, start: Int, before: Int, count: Int) {}

            // The core's writes redraw without animating.
            override fun afterTextChanged(s: Editable) {
                if (Backend.applying) {
                    shown = CodeModel.characters(s.toString())
                    restate(false)
                }
            }
        })
        ready = true
        resize()
        restate(false)
    }

    // Keeps only what the keyboard allows of an edit, up to the boxes; the
    // edit replaces [dstart] to [dend] of [dest] with [start] to [end] of
    // [source].
    private fun filter(source: CharSequence, start: Int, end: Int, dest: CharSequence, dstart: Int, dend: Int): CharSequence? {
        val added = source.subSequence(start, end).toString()
        val left = CodeModel.characters(dest.toString()).size - CodeModel.characters(dest.subSequence(dstart, dend).toString()).size
        // A read-only field keeps what it has, while the core writes freely.
        if (readOnly && !Backend.applying) return dest.subSequence(dstart, dend)
        val kept = CodeModel.kept(added, maxOf(length - left, 0), characters, custom)
        return if (kept == added) null else kept
    }

    // Returns [text] as the field keeps it.
    fun kept(text: String): String = CodeModel.kept(text, length, characters, custom)

    // Sizes the per-box arrays to the number of boxes.
    private fun resize() {
        if (entered.size == length) return
        entries.forEach { it?.cancel() }
        entered = FloatArray(length) { 1f }
        leaving = arrayOfNulls(length)
        entries = arrayOfNulls(length)
        lastFill = IntArray(length)
        lastBorder = IntArray(length)
        lastWidth = FloatArray(length)
        fromFill = IntArray(length)
        fromBorder = IntArray(length)
        fromWidth = FloatArray(length)
        for (i in 0 until length) target(i).let { (f, b, w) -> lastFill[i] = f; lastBorder[i] = b; lastWidth[i] = w }
    }

    private fun motion() = ValueAnimator.areAnimatorsEnabled()

    private val density get() = resources.displayMetrics.density

    private fun count() = shown.size

    private fun state(i: Int) = CodeModel.boxState(i, count(), length, isFocused, error, isEnabled)

    // Returns the fill, border colour and border width (in pixels) the box
    // [i] is drawn with in its state.
    private fun target(i: Int): Triple<Int, Int, Float> {
        val s = state(i)
        val fill = fills[s]?.resolve() ?: Color.TRANSPARENT
        val border = borders[s]?.resolve() ?: when (s) {
            CodeModel.FOCUSED -> tintOf(this)
            CodeModel.ERROR -> Backend.semantic(SemanticColor.ERROR)
            else -> Backend.semantic(SemanticColor.SEPARATOR)
        }
        return Triple(fill, border, (widths[s] * density).toFloat())
    }

    // Redraws after a change; with [animated] the boxes move to their new
    // looks over 180 ms, unless animations are off.
    fun restate(animated: Boolean) {
        if (!ready) return
        resize()
        changer?.cancel()
        if (animated && motion()) {
            for (i in 0 until length) {
                fromFill[i] = lastFill[i]
                fromBorder[i] = lastBorder[i]
                fromWidth[i] = lastWidth[i]
            }
            change = 0f
            changer = ValueAnimator.ofFloat(0f, 1f).apply {
                duration = CHANGE_MS
                interpolator = AccelerateInterpolator()
                addUpdateListener {
                    change = it.animatedValue as Float
                    invalidate()
                }
                start()
            }
        } else {
            change = 1f
        }
        placeCursor()
        invalidate()
    }

    // Shows the cursor in the next box while the field has the focus and a
    // box is empty, blinking from clear; a move starts the blink again.
    private fun placeCursor() {
        val at = CodeModel.cursorBox(count(), length, isFocused, isEnabled, cursorStyle != CodeCursorCase.NONE)
        if (at < 0 || !motion() || !blinks) {
            blink?.cancel()
            blink = null
            cursorAlpha = 1f
        } else if (at != cursorAt || blink == null) {
            blink?.cancel()
            blink = ValueAnimator.ofFloat(0f, 1f).apply {
                duration = BLINK_MS
                interpolator = LinearInterpolator()
                repeatMode = ValueAnimator.REVERSE
                repeatCount = ValueAnimator.INFINITE
                addUpdateListener {
                    cursorAlpha = it.animatedValue as Float
                    invalidate()
                }
                start()
            }
        }
        cursorAt = at
    }

    // Takes the user's edit: reported as a text change, then animated and
    // tapped, then reported as complete when it fills the last box.
    override fun edited() {
        val was = shown.joinToString("")
        super.edited()
        val now = text.toString()
        val before = shown
        shown = CodeModel.characters(now)
        restate(true)
        var same = 0
        while (same < before.size && same < shown.size && before[same] == shown[same]) same++
        for (i in same until minOf(shown.size, length)) enter(i, null)
        for (i in same until minOf(before.size, length)) if (i >= shown.size) enter(i, before[i])
        if (was != now) tap()
        if (composing || !CodeModel.completes(was, now, length)) return
        if (Events.live(this, Event.COMPLETE)) {
            val n = Native.putText(now)
            Backend.apply(Native.event(vexId, Event.COMPLETE, 0, 0, 0.0, 0.0, 0.0, 0.0, 0.0, 0, 0, serial, System.nanoTime(), n))
        }
        if (dismisses) {
            clearFocus()
            (context.getSystemService(Context.INPUT_METHOD_SERVICE) as? InputMethodManager)?.hideSoftInputFromWindow(windowToken, 0)
        }
    }

    // Gives the haptic feedback of the codeHaptics case set for an edit.
    private fun tap() {
        val c = when (haptics) {
            CodeHapticsCase.SELECTION -> HapticFeedbackConstants.CLOCK_TICK
            CodeHapticsCase.LIGHT -> HapticFeedbackConstants.VIRTUAL_KEY
            CodeHapticsCase.MEDIUM -> HapticFeedbackConstants.KEYBOARD_TAP
            CodeHapticsCase.HEAVY -> HapticFeedbackConstants.CONTEXT_CLICK
            else -> return
        }
        performHapticFeedback(c)
    }

    // Runs the entry animation of the box [i] forward, or in reverse with
    // [gone] shown when a character left it.
    private fun enter(i: Int, gone: String?) {
        entries[i]?.cancel()
        if (entry == CodeEntryCase.NONE || !motion()) {
            entered[i] = 1f
            leaving[i] = null
            return
        }
        leaving[i] = gone
        val a = if (gone == null) ValueAnimator.ofFloat(0f, 1f) else ValueAnimator.ofFloat(1f, 0f)
        a.duration = CHANGE_MS
        a.interpolator = AccelerateInterpolator()
        a.addUpdateListener {
            entered[i] = it.animatedValue as Float
            invalidate()
        }
        a.addListener(object : AnimatorListenerAdapter() {
            override fun onAnimationEnd(animation: Animator) {
                if (leaving[i] == gone) leaving[i] = null
                entered[i] = 1f
                invalidate()
            }
        })
        entries[i] = a
        a.start()
    }

    // Shakes the row, buzzes and announces the message, as the error state
    // turns on; with animations off the row stays still.
    private fun fail() {
        if (motion()) {
            val d = density
            ObjectAnimator.ofFloat(this, "translationX", 0f, -10 * d, 10 * d, -6 * d, 6 * d, -2 * d, 0f).apply {
                duration = 400
                start()
            }
        }
        if (haptics != CodeHapticsCase.NONE) {
            performHapticFeedback(if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) HapticFeedbackConstants.REJECT else HapticFeedbackConstants.LONG_PRESS)
        }
        @Suppress("DEPRECATION")
        if (message.isNotEmpty()) announceForAccessibility(message)
    }

    // Applies the code field property [prop] of the record at [at]; returns
    // false for one it leaves to the text field it is.
    fun setCode(prop: Int, b: ByteBuffer, at: Int): Boolean {
        if (prop in Prop.CODE_IDLE_FILL..Prop.CODE_DISABLED_BORDER_WIDTH) {
            val i = prop - Prop.CODE_IDLE_FILL
            val s = i / 3
            when (i % 3) {
                0 -> fills[s] = (fills[s] ?: ColorSource()).also { it.read(b, at + 16, b.get(at + 2).toInt() and 0xff) }
                1 -> borders[s] = (borders[s] ?: ColorSource()).also { it.read(b, at + 16, b.get(at + 2).toInt() and 0xff) }
                else -> widths[s] = b.getDouble(at + 16)
            }
            restate(false)
            return true
        }
        when (prop) {
            Prop.CODE_LENGTH -> {
                length = maxOf(b.getLong(at + 16).toInt(), 1)
                resize()
            }
            Prop.CODE_BOX -> {
                boxWidth = b.getDouble(at + 16)
                boxHeight = b.getDouble(at + 24)
            }
            Prop.CODE_SPACING -> spacing = b.getDouble(at + 16)
            Prop.OUTLINE -> outline = b.getInt(at + 16)
            Prop.OUTLINE_RADIUS -> radius = b.getDouble(at + 16)
            Prop.CODE_CURSOR -> cursorStyle = b.getInt(at + 16)
            Prop.CODE_ENTRY -> entry = b.getInt(at + 16)
            Prop.CODE_ERROR_MESSAGE -> message = Backend.string(b, at)
            Prop.CODE_ERROR -> {
                val was = error
                error = b.getLong(at + 16) != 0L
                restate(true)
                if (error && !was) fail()
                return true
            }
            Prop.CODE_OBSCURE -> obscure = Backend.string(b, at)
            Prop.CODE_PLACEHOLDER -> hintChar = Backend.string(b, at)
            Prop.CODE_HAPTICS -> haptics = b.getInt(at + 16)
            Prop.CODE_DISMISS_ON_COMPLETE -> dismisses = b.getLong(at + 16) != 0L
            Prop.CODE_CHARACTERS -> characters = b.getInt(at + 16)
            Prop.CODE_CUSTOM_CHARACTERS -> custom = Backend.string(b, at)
            Prop.CODE_CURSOR_COLOR -> cursorColor = (cursorColor ?: ColorSource()).also { it.read(b, at + 16, b.get(at + 2).toInt() and 0xff) }
            Prop.CODE_CURSOR_BLINKS -> blinks = b.getLong(at + 16) != 0L
            Prop.CODE_RIGHT_TO_LEFT -> rightToLeft = b.getLong(at + 16) != 0L
            Prop.CODE_READ_ONLY -> {
                readOnly = b.getLong(at + 16) != 0L
                showSoftInputOnFocus = !readOnly
            }
            // The digits' colour; the field's own text stays clear.
            Prop.COLOR -> state.color(ColorSlot.COLOR).read(b, at + 16, b.get(at + 2).toInt() and 0xff)
            else -> return false
        }
        restate(false)
        return true
    }

    override fun refresh() {
        super.refresh()
        if (!ready) return
        highlightColor = Color.TRANSPARENT
        restate(false)
    }

    override fun setEnabled(enabled: Boolean) {
        val was = isEnabled
        super.setEnabled(enabled)
        if (ready && was != enabled) restate(true)
    }

    override fun onFocusChanged(focused: Boolean, direction: Int, previouslyFocusedRect: android.graphics.Rect?) {
        super.onFocusChanged(focused, direction, previouslyFocusedRect)
        if (ready) restate(true)
    }

    // The insertion point stays after the last character, wherever a tap
    // lands.
    override fun onSelectionChanged(selStart: Int, selEnd: Int) {
        val end = text?.length ?: 0
        if (ready && (selStart != end || selEnd != end)) {
            setSelection(end)
            return
        }
        super.onSelectionChanged(selStart, selEnd)
    }

    override fun onDetachedFromWindow() {
        blink?.cancel()
        blink = null
        super.onDetachedFromWindow()
    }

    // Returns the left edge of the box [i] in pixels; right to left, the
    // row mirrors, the first character in the rightmost box.
    private fun boxLeft(i: Int) =
        (CodeModel.boxLeft(i, length, boxWidth, spacing, rightToLeft) * density).toFloat()

    private fun drawBox(canvas: Canvas, left: Float, top: Float, w: Float, h: Float, stroke: Float, fill: Int, border: Int) {
        rect.set(left + stroke / 2, top + stroke / 2, left + w - stroke / 2, top + h - stroke / 2)
        val shorter = minOf(rect.width(), rect.height())
        val r = when (outline) {
            OutlineCase.RECTANGLE -> 0f
            OutlineCase.CIRCLE, OutlineCase.CAPSULE -> shorter / 2
            else -> minOf(maxOf((radius * density).toFloat() - stroke / 2, 0f), shorter / 2)
        }
        if (outline == OutlineCase.CIRCLE) {
            val cx = rect.centerX()
            val cy = rect.centerY()
            rect.set(cx - shorter / 2, cy - shorter / 2, cx + shorter / 2, cy + shorter / 2)
        }
        boxPaint.style = Paint.Style.FILL
        boxPaint.color = fill
        canvas.drawRoundRect(rect, r, r, boxPaint)
        if (stroke > 0f) {
            boxPaint.style = Paint.Style.STROKE
            boxPaint.strokeWidth = stroke
            boxPaint.color = border
            canvas.drawRoundRect(rect, r, r, boxPaint)
        }
    }

    override fun onDraw(canvas: Canvas) {
        super.onDraw(canvas)
        if (!ready) return
        canvas.save()
        canvas.translate(scrollX.toFloat(), scrollY.toFloat())
        val d = density
        val w = (boxWidth * d).toFloat()
        val h = (boxHeight * d).toFloat()
        val top = (height - h) / 2
        ink.typeface = typeface
        ink.textSize = textSize
        ink.textAlign = Paint.Align.CENTER
        val fm = ink.fontMetrics
        val baseline = top + h / 2 - (fm.ascent + fm.descent) / 2
        val digit = inkOf(this)
        val placeholder = Backend.semantic(SemanticColor.TERTIARY_LABEL)
        for (i in 0 until length) {
            val (f, b, s) = target(i)
            val fill = if (change >= 1f) f else argb.evaluate(change, fromFill[i], f) as Int
            val border = if (change >= 1f) b else argb.evaluate(change, fromBorder[i], b) as Int
            val stroke = if (change >= 1f) s else fromWidth[i] + (s - fromWidth[i]) * change
            lastFill[i] = fill
            lastBorder[i] = border
            lastWidth[i] = stroke
            val left = boxLeft(i)
            drawBox(canvas, left, top, w, h, stroke, fill, border)
            val filled = i < shown.size
            val gone = leaving[i]
            val asHint = !filled && gone == null
            val ch = if (asHint) hintChar else if (obscure.isNotEmpty()) obscure else if (filled) shown[i] else gone!!
            if (ch.isEmpty()) continue
            var color = if (asHint) placeholder else digit
            if (!isEnabled) color = (color and 0xffffff) or ((((color ushr 24) and 0xff) * 0.4f).toInt() shl 24)
            ink.color = color
            val p = if (asHint) 1f else entered[i]
            canvas.save()
            if (entry == CodeEntryCase.FADE) {
                ink.alpha = (ink.alpha * p).toInt()
            } else if (entry == CodeEntryCase.SCALE) {
                canvas.scale(p, p, left + w / 2, top + h / 2)
            } else if (entry == CodeEntryCase.SLIDE) {
                // From 0.8 of the box on its trailing side.
                val side = if (rightToLeft) -1f else 1f
                canvas.translate(side * 0.8f * w * (1f - p), 0f)
            } else if (entry == CodeEntryCase.ROTATION) {
                canvas.rotate(360f * p, left + w / 2, top + h / 2)
            }
            canvas.drawText(ch, left + w / 2, baseline, ink)
            canvas.restore()
        }
        if (cursorAt >= 0) {
            val left = boxLeft(cursorAt)
            val tint = cursorColor?.resolve() ?: Backend.semantic(SemanticColor.LABEL)
            val alpha = (((tint ushr 24) and 0xff) * cursorAlpha).toInt()
            if (cursorStyle == CodeCursorCase.UNDERLINE) {
                boxPaint.style = Paint.Style.FILL
                boxPaint.color = (tint and 0xffffff) or (alpha shl 24)
                canvas.drawRect(left + w / 4, top + h - 10 * d, left + 3 * w / 4, top + h - 8 * d, boxPaint)
            } else {
                // A bar is the '|' glyph of the digits' font.
                ink.color = (tint and 0xffffff) or (alpha shl 24)
                canvas.drawText("|", left + w / 2, baseline, ink)
            }
        }
        canvas.restore()
    }

    // One element: the entered characters as its text (none while
    // obscured), the count as its hint, labelled by the label the core sets.
    override fun onInitializeAccessibilityNodeInfo(info: AccessibilityNodeInfo) {
        super.onInitializeAccessibilityNodeInfo(info)
        info.text = if (obscure.isNotEmpty()) "" else text.toString()
        info.maxTextLength = length
        info.hintText = CodeModel.hint(length, count())
        info.isEditable = !readOnly && isEnabled
    }

    // A read-only field offers no paste.
    override fun onTextContextMenuItem(id: Int): Boolean =
        if (readOnly && (id == android.R.id.paste || id == android.R.id.pasteAsPlainText)) false else super.onTextContextMenuItem(id)

    // The box state [i] is drawn in, for tests and the dump.
    fun stateOf(i: Int) = state(i)

    // The cursor's box, or -1 while it is hidden.
    val cursorBox get() = cursorAt

    companion object {
        // The duration of entry animations and state changes.
        const val CHANGE_MS = 180L
        // Half the period of the cursor's blink.
        const val BLINK_MS = 450L
    }
}
