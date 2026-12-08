package org.vexlang.ui

import android.content.Context
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.RectF
import android.graphics.drawable.Drawable
import android.os.Build
import android.os.Bundle
import android.text.Editable
import android.text.InputType
import android.text.TextPaint
import android.text.TextWatcher
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.accessibility.AccessibilityNodeInfo
import android.view.inputmethod.BaseInputConnection
import android.view.inputmethod.EditorInfo
import android.view.inputmethod.InputConnection
import android.view.inputmethod.InputConnectionWrapper
import android.view.inputmethod.InputMethodManager
import android.widget.EditText

// A text input: a single-line field, or a multi-line editor. It keeps the
// count of the user's edits ([serial]) and the count the core last saw
// ([textSerial]), so text the core sends never replaces an edit it hasn't
// seen yet.
internal class VexField(context: Context, val multiLine: Boolean) : EditText(context), VexView, VexFont, VexControl {
    override var vexId = 0
    override val state = ViewState()
    override var fontSize = 16.0
    override var fontWeight = 400
    override var fontDesign = 0
    override var italic = false
    override var family = ""
    var serial = 0L
    var textSerial = 0L
    // Whether a composition was open after the last edit.
    var composing = false
    var placeholder = ""
    // The cases of the field's settings, as set.
    var look = FieldStyleCase.AUTOMATIC
    var keyboard = KeyboardTypeCase.TEXT
    var submit = SubmitLabelCase.AUTOMATIC
    var capitalization = CapitalizationCase.SENTENCES
    var correction = true
    var secure = false
    var contentType = ""
    // The decorations around the text: icons by drawable name, texts, and
    // whether the clear and reveal buttons show.
    var leadingIcon = ""
    var leadingText = ""
    var trailingText = ""
    var trailingIcon = ""
    var clearButton = false
    var revealButton = false
    // The error the field is in, or "" for none.
    var errorText = ""
    // Where the clear and reveal buttons are drawn, in view coordinates;
    // empty when not drawn.
    private val clearBox = RectF()
    private val revealBox = RectF()
    // The button a touch went down on: 1 clear, 2 reveal, 0 none.
    private var pressed = 0
    private val decoPaint = TextPaint(Paint.ANTI_ALIAS_FLAG)
    // Set between the start and end of a text change, when the selection
    // moves with the text and is reported with it.
    private var changing = false
    // The selection last reported, so a move reported with an edit isn't
    // reported again.
    private var sentStart = -1L
    private var sentEnd = -1L
    private var sentSerial = -1L
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG)
    private val box = RectF()

    init {
        background = null
        includeFontPadding = false
        gravity = Gravity.START or (if (multiLine) Gravity.TOP else Gravity.CENTER_VERTICAL)
        textAlignment = View.TEXT_ALIGNMENT_VIEW_START
        imeOptions = EditorInfo.IME_FLAG_NO_EXTRACT_UI
        setTextColor(Backend.semantic(SemanticColor.LABEL))
        addTextChangedListener(object : TextWatcher {
            override fun beforeTextChanged(s: CharSequence, start: Int, count: Int, after: Int) {
                changing = true
            }

            override fun onTextChanged(s: CharSequence, start: Int, before: Int, count: Int) {}

            override fun afterTextChanged(s: Editable) {
                changing = false
                if (!Backend.applying && !preparing) edited()
            }
        })
        setOnEditorActionListener { _, _, _ -> submitted() }
        inputs()
        styleText(this)
        refresh()
    }

    // The user's edit: counted, then reported with the text, the selection
    // and the composition.
    fun edited() {
        serial++
        val open = BaseInputConnection.getComposingSpanStart(text) >= 0
        val id = vexId
        val t = text.toString()
        if (Events.live(this, Event.TEXT_CHANGE)) {
            val n = Native.putText(t)
            val start = utf8Offset(t, selectionStart)
            val end = utf8Offset(t, selectionEnd)
            sentStart = start
            sentEnd = end
            sentSerial = serial
            Backend.apply(
                Native.event(id, Event.TEXT_CHANGE, 0, if (open) COMPOSING else 0, 0.0, 0.0, 0.0, 0.0, 0.0, start, end, serial, System.nanoTime(), n),
            )
        }
        if ((open || composing) && Events.live(this, Event.COMPOSITION)) {
            val phase = if (!open) Phase.ENDED else if (composing) Phase.CHANGED else Phase.BEGAN
            var start = 0L
            var end = 0L
            if (open) {
                start = utf8Offset(t, BaseInputConnection.getComposingSpanStart(text))
                end = utf8Offset(t, BaseInputConnection.getComposingSpanEnd(text))
            }
            Backend.apply(Native.event(id, Event.COMPOSITION, phase, 0, 0.0, 0.0, 0.0, 0.0, 0.0, start, end, serial, System.nanoTime(), -1))
        }
        composing = open
    }

    override fun onSelectionChanged(selStart: Int, selEnd: Int) {
        super.onSelectionChanged(selStart, selEnd)
        if (vexId == 0 || changing || Backend.applying || preparing) return
        if (!Events.live(this, Event.SELECTION_CHANGE)) return
        val t = text.toString()
        val start = utf8Offset(t, selStart)
        val end = utf8Offset(t, selEnd)
        if (start == sentStart && end == sentEnd && serial == sentSerial) return
        sentStart = start
        sentEnd = end
        sentSerial = serial
        Backend.apply(Native.event(vexId, Event.SELECTION_CHANGE, 0, 0, 0.0, 0.0, 0.0, 0.0, 0.0, start, end, serial, System.nanoTime(), -1))
    }

    override fun onFocusChanged(focused: Boolean, direction: Int, previouslyFocusedRect: android.graphics.Rect?) {
        super.onFocusChanged(focused, direction, previouslyFocusedRect)
        if (vexId == 0) return
        invalidate()
        if (!focused) compositionFinished()
        if (Backend.applying || !Events.live(this, Event.FOCUS)) return
        Backend.apply(
            Native.event(vexId, Event.FOCUS, if (focused) Phase.BEGAN else Phase.ENDED, 0, 0.0, 0.0, 0.0, 0.0, 0.0, 0, 0, 0, System.nanoTime(), -1),
        )
    }

    // The return key runs the submit action, or without one hides the
    // keyboard, as the platforms do.
    fun submitted(): Boolean {
        if (multiLine) return false
        if (Events.live(this, Event.SUBMIT)) {
            val n = Native.putText(text.toString())
            Backend.apply(Native.event(vexId, Event.SUBMIT, 0, 0, 0.0, 0.0, 0.0, 0.0, 0.0, 0, 0, 0, System.nanoTime(), n))
        } else if (!Backend.applying) {
            blur(this)
        }
        return true
    }

    // Shows [s] as the core's text, unless the user edited since the core
    // last looked or a composition is open; the cursor goes to its end.
    fun show(s: String) {
        if (serial > textSerial || BaseInputConnection.getComposingSpanStart(text) >= 0 || text.toString() == s) return
        setText(s)
        setSelection(text.length)
    }

    // Selects the UTF-8 range [start] to [end].
    fun select(start: Long, end: Long) {
        val t = text.toString()
        val a = utf16Index(t, start)
        val b = utf16Index(t, maxOf(start, end))
        setSelection(a, b)
    }

    // Sets the platform's input type and action from the settings.
    fun inputs() {
        var type = when (keyboard) {
            KeyboardTypeCase.NUMBER -> InputType.TYPE_CLASS_NUMBER
            KeyboardTypeCase.DECIMAL -> InputType.TYPE_CLASS_NUMBER or InputType.TYPE_NUMBER_FLAG_DECIMAL
            KeyboardTypeCase.PHONE -> InputType.TYPE_CLASS_PHONE
            KeyboardTypeCase.EMAIL -> InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_EMAIL_ADDRESS
            KeyboardTypeCase.URL -> InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_URI
            else -> InputType.TYPE_CLASS_TEXT
        }
        if (type and InputType.TYPE_MASK_CLASS == InputType.TYPE_CLASS_TEXT) {
            if (secure) {
                type = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_PASSWORD
            } else if (revealButton) {
                // A revealed password is still one: no suggestions learn it.
                type = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_VARIATION_VISIBLE_PASSWORD
            } else {
                type = type or when (capitalization) {
                    CapitalizationCase.SENTENCES -> InputType.TYPE_TEXT_FLAG_CAP_SENTENCES
                    CapitalizationCase.WORDS -> InputType.TYPE_TEXT_FLAG_CAP_WORDS
                    CapitalizationCase.CHARACTERS -> InputType.TYPE_TEXT_FLAG_CAP_CHARACTERS
                    else -> 0
                }
                type = type or if (correction) InputType.TYPE_TEXT_FLAG_AUTO_CORRECT else InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS
            }
            if (multiLine) type = type or InputType.TYPE_TEXT_FLAG_MULTI_LINE
        } else if (secure && type and InputType.TYPE_MASK_CLASS == InputType.TYPE_CLASS_NUMBER) {
            type = type or InputType.TYPE_NUMBER_VARIATION_PASSWORD
        }
        if (inputType != type) {
            val start = selectionStart
            val end = selectionEnd
            inputType = type
            // A password input type sets a monospace typeface.
            styleText(this)
            if (start >= 0 && end >= 0) setSelection(minOf(start, text.length), minOf(end, text.length))
        }
        val action = when (submit) {
            SubmitLabelCase.DONE -> EditorInfo.IME_ACTION_DONE
            SubmitLabelCase.GO -> EditorInfo.IME_ACTION_GO
            SubmitLabelCase.NEXT -> EditorInfo.IME_ACTION_NEXT
            SubmitLabelCase.SEARCH -> EditorInfo.IME_ACTION_SEARCH
            SubmitLabelCase.SEND -> EditorInfo.IME_ACTION_SEND
            else -> EditorInfo.IME_ACTION_UNSPECIFIED
        }
        imeOptions = action or EditorInfo.IME_FLAG_NO_EXTRACT_UI
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            if (contentType.isEmpty()) {
                importantForAutofill = View.IMPORTANT_FOR_AUTOFILL_AUTO
                setAutofillHints(*emptyArray<String>())
            } else {
                setAutofillHints(contentType)
            }
        }
        if (isFocused) (context.getSystemService(Context.INPUT_METHOD_SERVICE) as InputMethodManager).restartInput(this)
    }

    // Applies the look, the placeholder, the room for the decorations and
    // the tint.
    fun refresh() {
        hint = placeholder
        val pad = if (multiLine || look == FieldStyleCase.BORDERLESS) 0 else px(this, 12.0)
        val pv = if (multiLine || look == FieldStyleCase.BORDERLESS) 0 else px(this, 10.0)
        setPaddingRelative(pad + leadingWidth().toInt(), pv, pad + trailingWidth().toInt(), pv)
        val tint = tintOf(this)
        highlightColor = (tint and 0xffffff) or (0x66 shl 24)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) textCursorDrawable?.setTint(tint)
        invalidate()
    }

    // Draws the look under the text: a filled rounded box for the default,
    // an outlined one for bordered, the tint's outline while focused.
    override fun draw(canvas: Canvas) {
        if (errorText.isNotEmpty() && (multiLine || look == FieldStyleCase.BORDERLESS)) {
            // A look without an outline gets one in its error state.
            val d = resources.displayMetrics.density
            box.set(scrollX + d / 2, scrollY + d / 2, scrollX + width - d / 2, scrollY + height - d / 2)
            paint.style = Paint.Style.STROKE
            paint.strokeWidth = d
            paint.color = Backend.semantic(SemanticColor.ERROR)
            canvas.drawRoundRect(box, 8 * d, 8 * d, paint)
        }
        if (!multiLine && look != FieldStyleCase.BORDERLESS) {
            val d = resources.displayMetrics.density
            val stroke = (if (isFocused) 2 else 1) * d
            box.set(scrollX + stroke / 2, scrollY + stroke / 2, scrollX + width - stroke / 2, scrollY + height - stroke / 2)
            val r = 8 * d
            if (look == FieldStyleCase.AUTOMATIC) {
                paint.style = Paint.Style.FILL
                paint.color = Backend.semantic(SemanticColor.FILL)
                canvas.drawRoundRect(box, r, r, paint)
            }
            if (look == FieldStyleCase.BORDERED || isFocused || errorText.isNotEmpty()) {
                paint.style = Paint.Style.STROKE
                paint.strokeWidth = stroke
                paint.color = if (errorText.isNotEmpty()) {
                    Backend.semantic(SemanticColor.ERROR)
                } else if (isFocused) {
                    tintOf(this)
                } else {
                    Backend.semantic(SemanticColor.TERTIARY_LABEL)
                }
                canvas.drawRoundRect(box, r, r, paint)
            }
        }
        super.draw(canvas)
        drawDecorations(canvas)
    }

    private val gap get() = 6 * resources.displayMetrics.density
    private val iconSide get() = textSize * 1.25f

    private fun textWidth(s: String): Float {
        decoPaint.textSize = textSize
        decoPaint.typeface = typeface
        return decoPaint.measureText(s)
    }

    // The width the decorations before the text take, gaps included.
    private fun leadingWidth(): Float {
        var w = 0f
        if (leadingIcon.isNotEmpty()) w += iconSide + gap
        if (multiLine) return w
        if (leadingText.isNotEmpty()) w += textWidth(leadingText) + gap
        return w
    }

    // The width the decorations after the text take, gaps included; the
    // clear button's room is kept while it is hidden, so the text doesn't
    // move when it shows.
    private fun trailingWidth(): Float {
        var w = 0f
        if (trailingIcon.isNotEmpty()) w += iconSide + gap
        if (multiLine) return w
        if (trailingText.isNotEmpty()) w += textWidth(trailingText) + gap
        if (clearButton) w += iconSide + gap
        if (revealButton) w += iconSide + gap
        return w
    }

    // Whether the clear button shows: while focused and holding text.
    private val showsClear get() = clearButton && isFocused && text.isNotEmpty()

    private fun icon(name: String): Drawable? {
        val id = iconId(context, name)
        if (id == 0) return null
        return context.getDrawable(id)?.mutate()?.also { it.setTint(Backend.semantic(SemanticColor.SECONDARY_LABEL)) }
    }

    // Draws [name] as an icon whose start edge is [at] from the start edge,
    // returning where its box is, in view coordinates.
    private fun drawIcon(canvas: Canvas, name: String, at: Float, box: RectF? = null) {
        val side = iconSide
        val rtl = layoutDirection == View.LAYOUT_DIRECTION_RTL
        val left = scrollX + if (rtl) width - at - side else at
        // Beside the first line in an editor, centred in a field.
        val top = if (multiLine) paddingTop + ((lineHeight - side) / 2).coerceAtLeast(0f) else scrollY + (height - side) / 2
        box?.set(left, top, left + side, top + side)
        val d = icon(name) ?: return
        d.setBounds(left.toInt(), top.toInt(), (left + side).toInt(), (top + side).toInt())
        d.draw(canvas)
    }

    private fun drawText(canvas: Canvas, s: String, at: Float) {
        decoPaint.textSize = textSize
        decoPaint.typeface = typeface
        decoPaint.color = Backend.semantic(SemanticColor.SECONDARY_LABEL)
        val w = decoPaint.measureText(s)
        val rtl = layoutDirection == View.LAYOUT_DIRECTION_RTL
        val left = scrollX + if (rtl) width - at - w else at
        val base = scrollY + (layout?.let { extendedPaddingTop + it.getLineBaseline(0).toFloat() } ?: (height / 2f))
        canvas.drawText(s, left, base, decoPaint)
    }

    // Draws the icons, texts and buttons around the text, in the room the
    // padding keeps for them.
    private fun drawDecorations(canvas: Canvas) {
        clearBox.setEmpty()
        revealBox.setEmpty()
        if (multiLine) {
            if (leadingIcon.isNotEmpty()) drawIcon(canvas, leadingIcon, 0f)
            if (trailingIcon.isNotEmpty()) drawIcon(canvas, trailingIcon, width - iconSide)
            return
        }
        val pad = if (look == FieldStyleCase.BORDERLESS) 0f else px(this, 12.0).toFloat()
        var at = pad
        if (leadingIcon.isNotEmpty()) {
            drawIcon(canvas, leadingIcon, at)
            at += iconSide + gap
        }
        if (leadingText.isNotEmpty()) drawText(canvas, leadingText, at)
        // From the end edge: the reveal button, the clear button, the icon,
        // then the text.
        var end = pad
        if (revealButton) {
            end += iconSide
            drawIcon(canvas, if (secure) "visibility" else "visibility_off", width - end, revealBox)
            end += gap
        }
        if (clearButton) {
            end += iconSide
            if (showsClear) drawIcon(canvas, "close", width - end, clearBox)
            end += gap
        }
        if (trailingIcon.isNotEmpty()) {
            end += iconSide
            drawIcon(canvas, trailingIcon, width - end)
            end += gap
        }
        if (trailingText.isNotEmpty()) drawText(canvas, trailingText, width - end - textWidth(trailingText))
    }

    // Returns the button at the view point [x], [y]: 1 clear, 2 reveal, 0
    // none, with a margin that makes each at least a touch target wide.
    private fun buttonAt(x: Float, y: Float): Int {
        val m = gap
        val px = x + scrollX
        val py = y + scrollY
        if (!clearBox.isEmpty && px >= clearBox.left - m && px <= clearBox.right + m && py >= 0 + scrollY && py <= height + scrollY) return 1
        if (!revealBox.isEmpty && px >= revealBox.left - m && px <= revealBox.right + m && py >= 0 + scrollY && py <= height + scrollY) return 2
        return 0
    }

    override fun onTouchEvent(event: MotionEvent): Boolean {
        when (event.actionMasked) {
            MotionEvent.ACTION_DOWN -> {
                pressed = buttonAt(event.x, event.y)
                if (pressed != 0) return true
            }
            MotionEvent.ACTION_UP -> if (pressed != 0) {
                val button = pressed
                pressed = 0
                if (buttonAt(event.x, event.y) == button) press(button)
                return true
            }
            MotionEvent.ACTION_CANCEL -> pressed = 0
            else -> if (pressed != 0) return true
        }
        return super.onTouchEvent(event)
    }

    // Runs the clear button, for [button] 1, or the reveal button, for 2.
    fun press(button: Int) {
        if (button == 1) {
            setText("")
        } else if (Events.live(this, Event.REVEAL_TEXT)) {
            Backend.apply(Native.event(vexId, Event.REVEAL_TEXT, 0, 0, 0.0, 0.0, 0.0, 0.0, 0.0, 0, 0, 0, System.nanoTime(), -1))
        }
    }

    // Whether the clear button, for [button] 1, or the reveal button, for
    // 2, shows.
    fun shows(button: Int): Boolean = if (button == 1) showsClear else revealButton && !multiLine

    // The buttons drawn on the field are offered to assistive technologies
    // as actions of the field.
    override fun onInitializeAccessibilityNodeInfo(info: AccessibilityNodeInfo) {
        super.onInitializeAccessibilityNodeInfo(info)
        if (errorText.isNotEmpty()) {
            info.isContentInvalid = true
            info.error = errorText
        }
        if (showsClear) info.addAction(AccessibilityNodeInfo.AccessibilityAction(CLEAR_ACTION, "Clear text"))
        if (revealButton) info.addAction(AccessibilityNodeInfo.AccessibilityAction(REVEAL_ACTION, if (secure) "Show password" else "Hide password"))
    }

    override fun performAccessibilityAction(action: Int, arguments: Bundle?): Boolean {
        if (action == CLEAR_ACTION && showsClear) {
            press(1)
            return true
        }
        if (action == REVEAL_ACTION && revealButton) {
            press(2)
            return true
        }
        return super.performAccessibilityAction(action, arguments)
    }

    // An input method can end a composition without changing the text,
    // which no text watcher sees; it is reported here.
    override fun onCreateInputConnection(outAttrs: EditorInfo): InputConnection? {
        val ic = super.onCreateInputConnection(outAttrs) ?: return null
        return object : InputConnectionWrapper(ic, false) {
            override fun finishComposingText(): Boolean {
                val done = super.finishComposingText()
                compositionFinished()
                return done
            }
        }
    }

    // Puts the field in the error state for [error], or out of it for "",
    // announcing an error that appears or changes.
    fun showError(error: String) {
        if (error == errorText) return
        errorText = error
        invalidate()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            // A live region speaks its state as it changes.
            accessibilityLiveRegion = if (error.isEmpty()) View.ACCESSIBILITY_LIVE_REGION_NONE else View.ACCESSIBILITY_LIVE_REGION_POLITE
            stateDescription = error.ifEmpty { null }
        } else if (error.isNotEmpty()) {
            @Suppress("DEPRECATION")
            announceForAccessibility(error)
        }
    }

    // Reports the end of a composition that left the text as it was.
    fun compositionFinished() {
        if (!composing || BaseInputConnection.getComposingSpanStart(text) >= 0) return
        composing = false
        if (Backend.applying || !Events.live(this, Event.COMPOSITION)) return
        Backend.apply(Native.event(vexId, Event.COMPOSITION, Phase.ENDED, 0, 0.0, 0.0, 0.0, 0.0, 0.0, 0, 0, serial, System.nanoTime(), -1))
    }

    companion object {
        // The ids of the field's own accessibility actions.
        private val CLEAR_ACTION = View.generateViewId()
        private val REVEAL_ACTION = View.generateViewId()
        // The flag of a text change made while a composition is open.
        const val COMPOSING = 1

        // Set while a test prepares an input for its edit, whose cursor
        // moves aren't the user's.
        var preparing = false

        // Gives [v] the focus and shows the keyboard for it.
        fun focus(v: VexField) {
            v.requestFocus()
            if (Backend.keyboards) {
                val imm = v.context.getSystemService(Context.INPUT_METHOD_SERVICE) as InputMethodManager
                v.post { imm.showSoftInput(v, 0) }
            }
        }

        // Takes the focus from [v] and hides the keyboard.
        fun blur(v: View) {
            val imm = v.context.getSystemService(Context.INPUT_METHOD_SERVICE) as InputMethodManager
            imm.hideSoftInputFromWindow(v.windowToken, 0)
            v.clearFocus()
        }
    }
}

// Returns the UTF-8 offset of the UTF-16 index [index] of [s].
internal fun utf8Offset(s: String, index: Int): Long {
    var bytes = 0L
    var i = 0
    val n = minOf(maxOf(index, 0), s.length)
    while (i < n) {
        val c = s[i]
        bytes += when {
            c.code < 0x80 -> 1
            c.code < 0x800 -> 2
            Character.isHighSurrogate(c) && i + 1 < s.length -> {
                i++
                4
            }
            else -> 3
        }
        i++
    }
    return bytes
}

// Returns the UTF-16 index of the UTF-8 offset [offset] of [s], at the start
// of the character it falls in.
internal fun utf16Index(s: String, offset: Long): Int {
    var bytes = 0L
    var i = 0
    while (i < s.length) {
        val c = s[i]
        val pair = Character.isHighSurrogate(c) && i + 1 < s.length
        val size = if (c.code < 0x80) 1 else if (c.code < 0x800) 2 else if (pair) 4 else 3
        if (bytes + size > offset) break
        bytes += size
        i += if (pair) 2 else 1
    }
    return i
}
