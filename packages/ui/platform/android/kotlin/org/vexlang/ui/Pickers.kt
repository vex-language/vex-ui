package org.vexlang.ui

import android.app.DatePickerDialog
import android.app.TimePickerDialog
import android.content.Context
import android.os.Build
import android.text.SpannableString
import android.text.format.DateFormat
import android.text.style.ForegroundColorSpan
import android.view.Gravity
import android.view.Menu
import android.view.View
import android.view.ViewGroup
import android.widget.CalendarView
import android.widget.DatePicker
import android.widget.NumberPicker
import android.widget.PopupMenu
import android.widget.TextView
import android.widget.TimePicker
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.time.Instant
import java.time.LocalDateTime
import java.time.ZoneId

// One entry of an encoded menu.
internal class MenuEntry(val kind: Int, val flags: Int, val children: Int, val title: String, val icon: String) {
    fun flag(f: Int) = flags and (1 shl f) != 0
}

// Returns the entries of the encoded menu [p], depth first.
internal fun menuEntries(p: ByteArray): List<MenuEntry> {
    if (p.size < 4) return emptyList()
    val b = ByteBuffer.wrap(p).order(ByteOrder.LITTLE_ENDIAN)
    val count = b.getInt(0)
    var pos = 4
    fun text(): String {
        var end = pos
        while (end < p.size && p[end] != 0.toByte()) end++
        val s = String(p, pos, end - pos, Charsets.UTF_8)
        pos = end + 1
        return s
    }
    val out = ArrayList<MenuEntry>(count)
    for (i in 0 until count) {
        if (p.size - pos < 4) break
        val kind = p[pos].toInt() and 0xff
        val flags = p[pos + 1].toInt() and 0xff
        val children = b.getShort(pos + 2).toInt() and 0xffff
        pos += 4
        val title = text()
        val icon = text()
        out.add(MenuEntry(kind, flags, children, title, icon))
    }
    return out
}

// Returns the menu [p] in its printed form, as the headless backend prints
// it: `✓` after a checked item, `!` after a destructive one, `~` after a
// disabled one, a section as its title after a dash before its entries, a
// submenu as its title and its entries in brackets.
internal fun menuText(p: ByteArray): String {
    val entries = menuEntries(p)
    var at = 0
    fun scope(count: Int, out: ArrayList<String>) {
        repeat(count) {
            if (at >= entries.size) return
            val e = entries[at++]
            when (e.kind) {
                MenuKind.ITEM -> {
                    val s = StringBuilder(e.title)
                    if (e.flag(MenuFlag.CHECKED)) s.append(" ✓")
                    if (e.flag(MenuFlag.DESTRUCTIVE)) s.append(" !")
                    if (e.flag(MenuFlag.DISABLED)) s.append(" ~")
                    out.add(s.toString())
                }
                MenuKind.SECTION -> {
                    out.add(if (e.title.isEmpty()) "—" else "— ${e.title}")
                    scope(e.children, out)
                }
                else -> {
                    val inner = ArrayList<String>()
                    scope(e.children, inner)
                    out.add("${e.title} >[${inner.joinToString(", ")}]")
                }
            }
        }
    }
    val out = ArrayList<String>()
    while (at < entries.size) scope(1, out)
    return "[${out.joinToString(", ")}]"
}

// Returns whether entry [index] of the menu [p] is an item that can be
// chosen.
internal fun menuChoosable(p: ByteArray, index: Int): Boolean {
    val e = menuEntries(p).getOrNull(index) ?: return false
    return e.kind == MenuKind.ITEM && !e.flag(MenuFlag.DISABLED)
}

// Opens the menu [p] at [anchor]; choosing an item sends its index.
internal fun openMenu(anchor: View, p: ByteArray) {
    val popup = PopupMenu(anchor.context, anchor)
    val entries = menuEntries(p)
    var at = 0
    var groups = 0
    val error = Backend.semantic(SemanticColor.ERROR)
    fun fill(menu: Menu, count: Int, group: Int) {
        repeat(count) {
            if (at >= entries.size) return
            val index = at
            val e = entries[at++]
            when (e.kind) {
                MenuKind.ITEM -> {
                    val title: CharSequence = if (e.flag(MenuFlag.DESTRUCTIVE)) {
                        SpannableString(e.title).also { it.setSpan(ForegroundColorSpan(error), 0, it.length, 0) }
                    } else {
                        e.title
                    }
                    val item = menu.add(group, index, index, title)
                    if (e.flag(MenuFlag.CHECKED)) {
                        item.isCheckable = true
                        item.isChecked = true
                    }
                    item.isEnabled = !e.flag(MenuFlag.DISABLED)
                    val icon = iconId(anchor.context, e.icon)
                    if (icon != 0) item.setIcon(icon)
                }
                MenuKind.SECTION -> fill(menu, e.children, ++groups)
                else -> fill(menu.addSubMenu(group, index, index, e.title), e.children, group)
            }
        }
    }
    while (at < entries.size) fill(popup.menu, 1, 0)
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) popup.menu.setGroupDividerEnabled(true)
    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) popup.setForceShowIcon(true)
    popup.setOnMenuItemClickListener { item ->
        if (item.hasSubMenu()) return@setOnMenuItemClickListener false
        Events.menu(anchor, item.itemId)
        true
    }
    popup.show()
}

// Sets the menu of [v] to [p], or none; a menu button opens it when
// tapped, any other view when long-pressed.
internal fun setMenu(v: View, kind: Int, p: ByteArray?) {
    (v as VexView).state.menu = p
    if (kind == Kind.MENU_BUTTON) return
    if (p == null) {
        v.setOnLongClickListener(null)
        v.isLongClickable = false
    } else {
        v.setOnLongClickListener { openMenu(it, (it as VexView).state.menu ?: return@setOnLongClickListener false); true }
    }
}

// A picker: a menu button showing the selection, a row of segments, or a
// platform wheel, built for the style.
internal class VexPicker(context: Context) : ViewGroup(context), VexView, VexFont, VexControl, VexStyled {
    override var vexId = 0
    override val state = ViewState()
    override var fontSize = 16.0
    override var fontWeight = 400
    override var fontDesign = 0
    override var italic = false
    override var family = ""
    var title = ""
    var options: Array<String> = emptyArray()
    var chosen = -1
    // The pickerStyle case.
    var look = PickerStyleCase.AUTOMATIC
    var showsTitle = false
    private val label = TextView(context)
    private var button: VexButton? = null
    private val segments = ArrayList<VexButton>()
    private var wheel: NumberPicker? = null
    private var built = -1
    private var quiet = false

    init {
        label.includeFontPadding = false
        label.gravity = Gravity.CENTER_VERTICAL or Gravity.START
        label.importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_NO
        addView(label)
        restyle()
    }

    private fun style(): Int = when (look) {
        PickerStyleCase.SEGMENTED, PickerStyleCase.WHEEL -> look
        else -> PickerStyleCase.MENU
    }

    private val titled get() = showsTitle && style() == PickerStyleCase.MENU

    private fun build() {
        val s = style()
        if (s == built && (s != PickerStyleCase.SEGMENTED || segments.size == options.size)) return
        button?.let { removeView(it) }
        wheel?.let { removeView(it) }
        for (b in segments) removeView(b)
        segments.clear()
        button = null
        wheel = null
        built = s
        when (s) {
            PickerStyleCase.SEGMENTED -> for (i in options.indices) {
                val b = VexButton(context)
                buttonDefaults(b)
                b.setOnClickListener { choose(i) }
                segments.add(b)
                addView(b)
            }
            PickerStyleCase.WHEEL -> {
                val w = NumberPicker(context)
                w.wrapSelectorWheel = false
                w.descendantFocusability = FOCUS_BLOCK_DESCENDANTS
                w.setOnValueChangedListener { _, _, n -> if (!quiet) choose(n) }
                wheel = w
                addView(w)
            }
            else -> {
                val b = VexButton(context)
                buttonDefaults(b)
                b.look = ButtonStyleCase.OUTLINED
                b.setOnClickListener { open() }
                button = b
                addView(b)
            }
        }
    }

    private fun shown(): String = options.getOrNull(chosen) ?: ""

    override fun restyle() {
        build()
        label.text = title
        styleInner(label, this)
        label.setTextColor(inkOf(this))
        label.visibility = if (titled) VISIBLE else GONE
        val ink = state.colorOrNull(ColorSlot.COLOR)?.resolve()
        val tint = state.tint
        button?.let { b ->
            b.text = shown()
            b.titleColor = ink
            b.tint = tint
            styleInner(b, this)
            b.isEnabled = isEnabled
            val more = iconId(context, "expand_more")
            if (more != 0) {
                val d = context.getDrawable(more)!!.mutate()
                val side = Math.round(b.textSize * 1.2f)
                d.setBounds(0, 0, side, side)
                b.setCompoundDrawablesRelative(null, null, d, null)
                b.compoundDrawablePadding = px(this, 4.0)
            }
            buttonBackground(b)
            b.compoundDrawableTintList = b.textColors
            b.contentDescription = title
            setStateDescription(b, shown())
        }
        for ((i, b) in segments.withIndex()) {
            b.text = options[i]
            b.look = if (i == chosen) ButtonStyleCase.FILLED else ButtonStyleCase.OUTLINED
            b.tint = tint
            if (i != chosen) b.titleColor = ink
            styleInner(b, this)
            b.isEnabled = isEnabled
            b.isSelected = i == chosen
            buttonBackground(b)
            val h = px(this, 12.0)
            b.setPadding(h, 0, h, 0)
        }
        wheel?.let { w ->
            quiet = true
            w.displayedValues = null
            w.minValue = 0
            w.maxValue = maxOf(options.size - 1, 0)
            w.displayedValues = if (options.isEmpty()) arrayOf("") else options
            if (chosen in options.indices) w.value = chosen
            w.isEnabled = isEnabled
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) w.textColor = ink ?: Backend.semantic(SemanticColor.LABEL)
            w.contentDescription = title
            // The wheel's current row is its input, read as the selected item.
            wheelInput(w)?.isSelected = chosen in options.indices
            quiet = false
        }
        requestLayout()
    }

    // Opens the menu of options, the selection checked.
    private fun open() {
        val anchor = button ?: return
        val popup = PopupMenu(context, anchor)
        for ((i, o) in options.withIndex()) popup.menu.add(1, i, i, o)
        popup.menu.setGroupCheckable(1, true, true)
        popup.menu.findItem(chosen)?.isChecked = true
        popup.setOnMenuItemClickListener {
            choose(it.itemId)
            true
        }
        popup.show()
    }

    // Segments and a wheel are read as a group labelled with the title and
    // stating the chosen option, as a menu's button is.
    override fun onInitializeAccessibilityNodeInfo(info: android.view.accessibility.AccessibilityNodeInfo) {
        super.onInitializeAccessibilityNodeInfo(info)
        if (button != null) return
        if (contentDescription == null && title.isNotEmpty()) info.contentDescription = title
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) info.stateDescription = shown()
    }

    // Returns the option accessibility services read as chosen: the one
    // item reported selected, when the group states the same option, or -1.
    fun spokenIndex(): Int {
        if (button != null) return chosen
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R && createAccessibilityNodeInfo().stateDescription?.toString() != shown()) return -1
        val w = wheel
        if (w != null) {
            // The wheel's provider reports its input as virtual view 2.
            val input = w.accessibilityNodeProvider?.createAccessibilityNodeInfo(2) ?: return -1
            return if (input.isSelected && input.text?.toString() == shown()) chosen else -1
        }
        val on = segments.indices.filter { segments[it].createAccessibilityNodeInfo().isSelected }
        return on.singleOrNull() ?: -1
    }

    // Chooses option [index] as a user does.
    fun choose(index: Int) {
        if (index !in options.indices) return
        chosen = index
        restyle()
        sendValue(this, index.toDouble(), 0)
    }

    override fun setEnabled(enabled: Boolean) {
        super.setEnabled(enabled)
        if (built >= 0) restyle()
    }

    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
        var w = 0
        var h = 0
        val offer = if (offered(widthMeasureSpec)) MeasureSpec.getSize(widthMeasureSpec) else -1
        when (built) {
            PickerStyleCase.WHEEL -> {
                val p = wheel!!
                measureFree(p)
                w = if (offer >= 0) offer else px(this, 320.0)
                h = p.measuredHeight
            }
            PickerStyleCase.SEGMENTED -> {
                for (b in segments) {
                    measureFree(b)
                    w += b.measuredWidth
                    h = maxOf(h, b.measuredHeight)
                }
                if (offer >= 0) w = maxOf(w, offer)
                if (segments.isEmpty()) h = px(this, 40.0)
            }
            else -> {
                val b = button!!
                // As wide as the widest option.
                val kept = b.text
                var most = 0
                for (o in options) {
                    b.text = o
                    measureFree(b)
                    most = maxOf(most, b.measuredWidth)
                }
                b.text = kept
                measureFree(b)
                w = maxOf(most, b.measuredWidth)
                h = b.measuredHeight
                if (titled) {
                    measureFree(label)
                    val natural = label.measuredWidth + px(this, 8.0) + w
                    w = if (offer >= 0) maxOf(natural, offer) else natural
                    h = maxOf(h, label.measuredHeight)
                }
            }
        }
        if (MeasureSpec.getMode(widthMeasureSpec) == MeasureSpec.EXACTLY) w = MeasureSpec.getSize(widthMeasureSpec)
        if (MeasureSpec.getMode(heightMeasureSpec) == MeasureSpec.EXACTLY) h = MeasureSpec.getSize(heightMeasureSpec)
        setMeasuredDimension(w, h)
    }

    override fun onLayout(changed: Boolean, l: Int, t: Int, r: Int, b: Int) {
        val w = r - l
        val h = b - t
        val rtl = layoutDirection == LAYOUT_DIRECTION_RTL
        wheel?.let { place(it, 0, 0, w, h) }
        if (segments.isNotEmpty()) {
            var x = 0
            for ((i, s) in segments.withIndex()) {
                val sw = if (i == segments.size - 1) w - x else w / segments.size
                place(s, mirrored(x, sw, w, rtl), 0, sw, h)
                x += sw
            }
        }
        button?.let { bt ->
            measureFree(bt)
            val bw = minOf(bt.measuredWidth, w)
            val trailing = titled
            place(bt, mirrored(if (trailing) w - bw else 0, bw, w, rtl), 0, bw, h)
            val lw = maxOf(w - bw - px(this, 8.0), 0)
            place(label, mirrored(0, lw, w, rtl), 0, lw, h)
        }
    }
}

// Returns [secs], seconds since 1970, as local date and time.
private fun local(secs: Double): LocalDateTime =
    LocalDateTime.ofInstant(Instant.ofEpochMilli(Math.round(secs * 1000)), ZoneId.systemDefault())

// Returns the local [t] as seconds since 1970.
private fun seconds(t: LocalDateTime): Double =
    t.atZone(ZoneId.systemDefault()).toInstant().toEpochMilli() / 1000.0

// Returns [secs], seconds since 1970, as local ISO 8601 text with no offset
// and the fewest fraction digits of milli- or microseconds, or nan for no
// moment.
// Returns the text field showing the current row of [w].
private fun wheelInput(w: NumberPicker): android.widget.EditText? {
    for (i in 0 until w.childCount) (w.getChildAt(i) as? android.widget.EditText)?.let { return it }
    return null
}

internal fun localIso(secs: Double): String {
    if (secs.isNaN()) return "nan"
    val micros = Math.round(secs * 1e6)
    val whole = Math.floorDiv(micros, 1_000_000L)
    val frac = micros - whole * 1_000_000L
    val t = LocalDateTime.ofInstant(Instant.ofEpochSecond(whole), ZoneId.systemDefault())
    val text = String.format(
        java.util.Locale.ROOT, "%04d-%02d-%02dT%02d:%02d:%02d",
        t.year, t.monthValue, t.dayOfMonth, t.hour, t.minute, t.second,
    )
    return when {
        frac % 1000 != 0L -> String.format(java.util.Locale.ROOT, "%s.%06d", text, frac)
        frac != 0L -> String.format(java.util.Locale.ROOT, "%s.%03d", text, frac / 1000)
        else -> text
    }
}

// A date picker: a button showing the moment that opens the platform's
// dialogs, the platform's calendar and clock inline, or its wheels.
internal class VexDatePicker(context: Context) : ViewGroup(context), VexView, VexFont, VexControl, VexStyled {
    override var vexId = 0
    override val state = ViewState()
    override var fontSize = 16.0
    override var fontWeight = 400
    override var fontDesign = 0
    override var italic = false
    override var family = ""
    var title = ""
    var date = 0.0
    var minDate = Double.NaN
    var maxDate = Double.NaN
    // The dateComponents and datePickerStyle cases.
    var components = DateComponentsCase.DATE
    var look = DatePickerStyleCase.AUTOMATIC
    private val label = TextView(context)
    private var button: VexButton? = null
    private var calendar: CalendarView? = null
    private var clock: TimePicker? = null
    private var wheel: DatePicker? = null
    private var hours: NumberPicker? = null
    private var minutes: NumberPicker? = null
    // The AM and PM wheel of a 12-hour clock, and whether it comes first.
    private var meridiem: NumberPicker? = null
    private var markerFirst = false
    private var built = -1
    private var builtComponents = -1
    private var quiet = false

    init {
        label.includeFontPadding = false
        label.gravity = Gravity.CENTER_VERTICAL or Gravity.START
        label.importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_NO
        addView(label)
        restyle()
    }

    private fun style() = if (look == DatePickerStyleCase.INLINE || look == DatePickerStyleCase.WHEEL) look else DatePickerStyleCase.COMPACT

    private val hasDate get() = components != DateComponentsCase.TIME
    private val hasTime get() = components != DateComponentsCase.DATE

    private fun build() {
        val s = style()
        if (s == built && components == builtComponents) return
        for (v in arrayOf<View?>(button, calendar, clock, wheel, hours, minutes, meridiem)) v?.let { removeView(it) }
        button = null
        calendar = null
        clock = null
        wheel = null
        hours = null
        minutes = null
        meridiem = null
        built = s
        builtComponents = components
        when (s) {
            DatePickerStyleCase.INLINE -> {
                if (hasDate) {
                    val c = CalendarView(context)
                    c.setOnDateChangeListener { _, y, m, d -> if (!quiet) pick(seconds(local(date).withYear(y).withMonth(m + 1).withDayOfMonth(d))) }
                    calendar = c
                    addView(c)
                }
                if (hasTime) {
                    val t = TimePicker(context)
                    t.setIs24HourView(DateFormat.is24HourFormat(context))
                    t.setOnTimeChangedListener { _, h, m -> if (!quiet) pick(seconds(local(date).withHour(h).withMinute(m))) }
                    clock = t
                    addView(t)
                }
            }
            DatePickerStyleCase.WHEEL -> {
                if (hasDate) {
                    @Suppress("DEPRECATION")
                    val d = DatePicker(context, null, 0, android.R.style.Widget_DatePicker)
                    @Suppress("DEPRECATION")
                    d.calendarViewShown = false
                    d.descendantFocusability = FOCUS_BLOCK_DESCENDANTS
                    d.setOnDateChangedListener { _, y, m, day -> if (!quiet) pick(seconds(local(date).withYear(y).withMonth(m + 1).withDayOfMonth(day))) }
                    wheel = d
                    addView(d)
                }
                if (hasTime) {
                    // The hours follow the user's 12- or 24-hour setting,
                    // with the locale's AM and PM marker where it puts it.
                    val h = NumberPicker(context)
                    val locale = java.util.Locale.getDefault()
                    if (DateFormat.is24HourFormat(context)) {
                        h.minValue = 0
                        h.maxValue = 23
                        h.setFormatter { String.format(locale, "%02d", it) }
                    } else {
                        h.minValue = 1
                        h.maxValue = 12
                        h.setFormatter { String.format(locale, "%d", it) }
                        val a = NumberPicker(context)
                        a.minValue = 0
                        a.maxValue = 1
                        a.displayedValues = java.text.DateFormatSymbols.getInstance(locale).amPmStrings
                        a.descendantFocusability = FOCUS_BLOCK_DESCENDANTS
                        a.setOnValueChangedListener { _, _, n -> if (!quiet) pick(seconds(local(date).withHour(Clock.hour(h.value, n == 1)))) }
                        markerFirst = Clock.markerFirst(DateFormat.getBestDateTimePattern(locale, "hm"))
                        meridiem = a
                        addView(a)
                    }
                    h.descendantFocusability = FOCUS_BLOCK_DESCENDANTS
                    h.setOnValueChangedListener { _, _, n ->
                        if (quiet) return@setOnValueChangedListener
                        val a = meridiem
                        pick(seconds(local(date).withHour(if (a == null) n else Clock.hour(n, a.value == 1))))
                    }
                    val m = NumberPicker(context)
                    m.minValue = 0
                    m.maxValue = 59
                    m.setFormatter { String.format(locale, "%02d", it) }
                    m.descendantFocusability = FOCUS_BLOCK_DESCENDANTS
                    m.setOnValueChangedListener { _, _, n -> if (!quiet) pick(seconds(local(date).withMinute(n))) }
                    hours = h
                    minutes = m
                    addView(h)
                    addView(m)
                }
            }
            else -> {
                val b = VexButton(context)
                buttonDefaults(b)
                b.look = ButtonStyleCase.TINTED
                b.setOnClickListener { open() }
                button = b
                addView(b)
            }
        }
    }

    // Returns the moment as the platform formats it for the components.
    private fun formatted(): String {
        val ms = Math.round(date * 1000)
        val day = DateFormat.getMediumDateFormat(context).format(java.util.Date(ms))
        val time = DateFormat.getTimeFormat(context).format(java.util.Date(ms))
        return when (components) {
            DateComponentsCase.TIME -> time
            DateComponentsCase.DATE_AND_TIME -> "$day $time"
            else -> day
        }
    }

    override fun restyle() {
        build()
        label.text = title
        styleInner(label, this)
        label.setTextColor(inkOf(this))
        label.visibility = if (built == DatePickerStyleCase.COMPACT) VISIBLE else GONE
        quiet = true
        val t = local(date)
        button?.let { b ->
            b.text = formatted()
            b.tint = state.tint
            styleInner(b, this)
            b.isEnabled = isEnabled
            buttonBackground(b)
            b.contentDescription = "$title, ${b.text}"
        }
        calendar?.let { c ->
            if (!minDate.isNaN()) c.minDate = Math.round(minDate * 1000)
            if (!maxDate.isNaN()) c.maxDate = Math.round(maxDate * 1000)
            c.setDate(Math.round(date * 1000), false, true)
            c.isEnabled = isEnabled
        }
        clock?.let { c ->
            c.hour = t.hour
            c.minute = t.minute
            c.isEnabled = isEnabled
        }
        wheel?.let { d ->
            if (!minDate.isNaN()) d.minDate = Math.round(minDate * 1000)
            if (!maxDate.isNaN()) d.maxDate = Math.round(maxDate * 1000)
            d.updateDate(t.year, t.monthValue - 1, t.dayOfMonth)
            d.isEnabled = isEnabled
        }
        hours?.let {
            it.value = if (meridiem == null) t.hour else Clock.twelve(t.hour)
            it.isEnabled = isEnabled
        }
        meridiem?.let {
            it.value = if (Clock.pm(t.hour)) 1 else 0
            it.isEnabled = isEnabled
        }
        minutes?.let {
            it.value = t.minute
            it.isEnabled = isEnabled
        }
        quiet = false
        requestLayout()
    }

    // Opens the platform's date dialog, then its time dialog for a date and
    // time, or the time dialog alone.
    private fun open() {
        val t = local(date)
        val time = {
            TimePickerDialog(context, { _, h, m -> pick(seconds(local(date).withHour(h).withMinute(m))) }, t.hour, t.minute, DateFormat.is24HourFormat(context)).show()
        }
        if (!hasDate) return time()
        val d = DatePickerDialog(context, { _, y, m, day ->
            pick(seconds(local(date).withYear(y).withMonth(m + 1).withDayOfMonth(day)))
            if (hasTime) time()
        }, t.year, t.monthValue - 1, t.dayOfMonth)
        if (!minDate.isNaN()) d.datePicker.minDate = Math.round(minDate * 1000)
        if (!maxDate.isNaN()) d.datePicker.maxDate = Math.round(maxDate * 1000)
        d.show()
    }

    // Picks the moment [secs] as a user does.
    fun pick(secs: Double) {
        date = secs
        restyle()
        sendValue(this, secs, 0)
    }

    override fun setEnabled(enabled: Boolean) {
        super.setEnabled(enabled)
        if (built >= 0) restyle()
    }

    private fun shownViews(): List<View> = listOfNotNull(calendar, clock, wheel)

    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
        val offer = if (offered(widthMeasureSpec)) MeasureSpec.getSize(widthMeasureSpec) else -1
        var w = 0
        var h = 0
        val b = button
        if (b != null) {
            measureFree(b)
            measureFree(label)
            val natural = label.measuredWidth + px(this, 8.0) + b.measuredWidth
            w = if (offer >= 0) maxOf(natural, offer) else natural
            h = maxOf(b.measuredHeight, label.measuredHeight)
        } else {
            w = if (offer >= 0) offer else px(this, 320.0)
            val spec = MeasureSpec.makeMeasureSpec(w, MeasureSpec.AT_MOST)
            for (v in shownViews()) {
                v.measure(spec, MeasureSpec.makeMeasureSpec(0, MeasureSpec.UNSPECIFIED))
                h += v.measuredHeight
            }
            val hp = hours
            if (hp != null) {
                measureFree(hp)
                h += hp.measuredHeight
            }
        }
        if (MeasureSpec.getMode(widthMeasureSpec) == MeasureSpec.EXACTLY) w = MeasureSpec.getSize(widthMeasureSpec)
        if (MeasureSpec.getMode(heightMeasureSpec) == MeasureSpec.EXACTLY) h = MeasureSpec.getSize(heightMeasureSpec)
        setMeasuredDimension(w, h)
    }

    override fun onLayout(changed: Boolean, l: Int, t: Int, r: Int, b: Int) {
        val w = r - l
        val h = b - t
        val rtl = layoutDirection == LAYOUT_DIRECTION_RTL
        val bt = button
        if (bt != null) {
            measureFree(bt)
            val bw = minOf(bt.measuredWidth, w)
            place(bt, mirrored(w - bw, bw, w, rtl), 0, bw, h)
            val lw = maxOf(w - bw - px(this, 8.0), 0)
            place(label, mirrored(0, lw, w, rtl), 0, lw, h)
            return
        }
        var y = 0
        for (v in shownViews()) {
            val vh = minOf(v.measuredHeight, h - y)
            place(v, 0, y, w, vh)
            y += vh
        }
        val hp = hours
        val mp = minutes
        if (hp != null && mp != null) {
            val a = meridiem
            val n = if (a == null) 2 else 3
            val part = w / n
            // The columns in reading order: the marker, if it leads, the
            // hour and the minute, then the marker if it follows.
            var x = 0
            if (a != null && markerFirst) {
                place(a, mirrored(x, part, w, rtl), y, part, h - y)
                x += part
            }
            place(hp, mirrored(x, part, w, rtl), y, part, h - y)
            x += part
            val mw = if (a != null && !markerFirst) part else w - x
            place(mp, mirrored(x, mw, w, rtl), y, mw, h - y)
            x += mw
            if (a != null && !markerFirst) place(a, mirrored(x, w - x, w, rtl), y, w - x, h - y)
        }
    }
}

// Returns the drawable of the shared icon [name], or 0 when the app has
// none of that name.
internal fun iconId(context: Context, name: String): Int {
    if (name.isEmpty()) return 0
    return icons.getOrPut(name) {
        @Suppress("DiscouragedApi")
        context.resources.getIdentifier("vxi_$name", "drawable", context.packageName)
    }
}

private val icons = HashMap<String, Int>()
