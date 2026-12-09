package org.vexlang.ui

// The rules of a code field that need no view: what it keeps of an edit,
// which state each box is drawn in, and what assistive technologies read.
internal object CodeModel {
    // The box states, in the order of the boxes' properties.
    const val IDLE = 0
    const val FOCUSED = 1
    const val FILLED = 2
    const val ERROR = 3
    const val DISABLED = 4
    const val STATES = 5

    // The character sets, as the codeCharacters cases number them.
    const val DIGITS = 0
    const val ALPHANUMERIC = 1
    const val CUSTOM = 2

    // Returns the characters of [text] as the user sees them, each a
    // code point with the combining marks after it.
    fun characters(text: String): List<String> {
        val out = ArrayList<String>()
        var i = 0
        while (i < text.length) {
            var j = text.offsetByCodePoints(i, 1)
            while (j < text.length) {
                val type = Character.getType(text.codePointAt(j))
                val joins = type == Character.NON_SPACING_MARK.toInt() || type == Character.ENCLOSING_MARK.toInt() ||
                    type == Character.COMBINING_SPACING_MARK.toInt() || text.codePointAt(j) == 0x200d ||
                    text.codePointAt(j) in 0xfe00..0xfe0f
                if (!joins) break
                j = text.offsetByCodePoints(j, 1)
            }
            out.add(text.substring(i, j))
            i = j
        }
        return out
    }

    // Returns whether the character [c] is in the set [set], a
    // codeCharacters case: digits, ASCII letters and digits, or the
    // characters of [custom].
    fun allows(c: String, set: Int, custom: String): Boolean {
        val one = if (c.length == 1) c[0] else ' '
        val digit = c.length == 1 && one in '0'..'9'
        return when (set) {
            DIGITS -> digit
            ALPHANUMERIC -> digit || (c.length == 1 && (one in 'a'..'z' || one in 'A'..'Z'))
            else -> c in characters(custom)
        }
    }

    // Returns [text] as a field of [length] boxes keeps it: the characters
    // of [set] (and [custom]), cut to its boxes.
    fun kept(text: String, length: Int, set: Int, custom: String): String {
        val out = StringBuilder()
        var n = 0
        for (c in characters(text)) {
            if (n >= length) break
            if (!allows(c, set, custom)) continue
            out.append(c)
            n++
        }
        return out.toString()
    }

    // Returns the left edge of the box [i] of [length], [width] wide with
    // [spacing] between, in the same units; mirrored when [rtl], so the
    // first box is the rightmost.
    fun boxLeft(i: Int, length: Int, width: Double, spacing: Double, rtl: Boolean): Double {
        val at = if (rtl) length - 1 - i else i
        return at * (width + spacing)
    }

    // Returns the state the box [index] is drawn in, with [count] of
    // [length] boxes filled: disabled, then error, then the box taking the
    // next character while [focused] (the last one once all are filled),
    // then filled, else idle.
    fun boxState(index: Int, count: Int, length: Int, focused: Boolean, error: Boolean, enabled: Boolean): Int = when {
        !enabled -> DISABLED
        error -> ERROR
        focused && index == minOf(count, length - 1) -> FOCUSED
        index < count -> FILLED
        else -> IDLE
    }

    // Returns the box the cursor is in, or -1 when it is hidden: shown only
    // while the field is [focused] and [enabled] and a box is empty.
    fun cursorBox(count: Int, length: Int, focused: Boolean, enabled: Boolean, shown: Boolean): Int =
        if (shown && focused && enabled && count < length) count else -1

    // Returns what assistive technologies read after the label.
    fun hint(length: Int, count: Int): String = "$length digits, $count entered"

    // Returns whether an edit from [was] to [now] fills the last of
    // [length] boxes.
    fun completes(was: String, now: String, length: Int): Boolean =
        was != now && characters(now).size == length
}
