package org.vexlang.ui

import android.content.Context
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.RectF
import android.os.Build
import android.text.Editable
import android.text.InputType
import android.text.TextWatcher
import android.view.Gravity
import android.view.View
import android.view.inputmethod.BaseInputConnection
import android.view.inputmethod.EditorInfo
import android.view.inputmethod.InputMethodManager
import android.widget.EditText

// A text input: a single-line field, or a multi-line editor. It keeps the
// count of the user's edits ([serial]) and the count the core last saw
// ([textSerial]), so text the core sends never replaces an edit it hasn't
// seen yet.
internal open class VexField(context: Context, val multiLine: Boolean) : EditText(context), VexView, VexFont, VexControl {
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
    // The text after the last change, the core's or the user's.
    private var lastText = ""
    var placeholder = ""
    // The cases of the field's settings, as set.
    var look = FieldStyleCase.AUTOMATIC
    var keyboard = KeyboardTypeCase.TEXT
    var submit = SubmitLabelCase.AUTOMATIC
    var capitalization = CapitalizationCase.SENTENCES
    var correction = true
    var secure = false
    var contentType = ""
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

            // An edit that leaves the text and its composition as they
            // were, as an input method may send when it connects on focus,
            // isn't the user's.
            override fun afterTextChanged(s: Editable) {
                changing = false
                val t = s.toString()
                val open = BaseInputConnection.getComposingSpanStart(s) >= 0
                val same = t == lastText && open == composing
                lastText = t
                if (!Backend.applying && !preparing && !same) edited()
            }
        })
        setOnEditorActionListener { _, _, _ -> submitted() }
        inputs()
        styleText(this)
        refresh()
    }

    // The user's edit: counted, then reported with the text, the selection
    // and the composition.
    open fun edited() {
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

    // Applies the look, the placeholder and the tint.
    open fun refresh() {
        hint = placeholder
        val pad = if (multiLine || look == FieldStyleCase.BORDERLESS) 0 else px(this, 12.0)
        val pv = if (multiLine || look == FieldStyleCase.BORDERLESS) 0 else px(this, 10.0)
        setPaddingRelative(pad, pv, pad, pv)
        val tint = tintOf(this)
        highlightColor = (tint and 0xffffff) or (0x66 shl 24)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) textCursorDrawable?.setTint(tint)
        invalidate()
    }

    // Draws the look under the text: a filled rounded box for the default,
    // an outlined one for bordered, the tint's outline while focused.
    override fun draw(canvas: Canvas) {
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
            if (look == FieldStyleCase.BORDERED || isFocused) {
                paint.style = Paint.Style.STROKE
                paint.strokeWidth = stroke
                paint.color = if (isFocused) tintOf(this) else Backend.semantic(SemanticColor.TERTIARY_LABEL)
                canvas.drawRoundRect(box, r, r, paint)
            }
        }
        super.draw(canvas)
    }

    companion object {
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
