// Tests of what a code field keeps and how it draws its boxes, run on the
// JVM with no device: tools/check.sh compiles them with CodeModel.kt.
package org.vexlang.ui

private var failures = 0

private fun check(ok: Boolean, what: String) {
    if (!ok) {
        failures++
        System.err.println("FAIL $what")
    }
}

fun main() {
    check(CodeModel.kept("1a2-3 456", 4, true) == "1234", "letters and dashes are dropped and the code cut")
    check(CodeModel.kept("ab12cd", 4, false) == "ab12", "another keyboard keeps letters")
    check(CodeModel.kept("12", 6, true) == "12", "a short code is kept whole")
    check(CodeModel.kept("éxyz", 2, false) == "éx", "a character is counted as the user sees it")

    val m = CodeModel
    check(m.boxState(2, 2, 4, focused = true, error = false, enabled = true) == m.FOCUSED, "the next box is focused")
    check(m.boxState(1, 2, 4, focused = true, error = false, enabled = true) == m.FILLED, "a box before it is filled")
    check(m.boxState(3, 2, 4, focused = true, error = false, enabled = true) == m.IDLE, "a box after it is idle")
    check(m.boxState(2, 2, 4, focused = false, error = false, enabled = true) == m.IDLE, "nothing is focused without the focus")
    check(m.boxState(3, 4, 4, focused = true, error = false, enabled = true) == m.FOCUSED, "complete, the last box keeps the focus")
    check(m.boxState(0, 2, 4, focused = true, error = true, enabled = true) == m.ERROR, "the error state covers every box")
    check(m.boxState(0, 2, 4, focused = true, error = true, enabled = false) == m.DISABLED, "disabled comes before the error")

    check(m.cursorBox(2, 4, focused = true, enabled = true, shown = true) == 2, "the cursor is in the next box")
    check(m.cursorBox(4, 4, focused = true, enabled = true, shown = true) == -1, "complete, the cursor hides")
    check(m.cursorBox(1, 4, focused = false, enabled = true, shown = true) == -1, "without the focus, the cursor hides")
    check(m.cursorBox(1, 4, focused = true, enabled = false, shown = true) == -1, "disabled, the cursor hides")
    check(m.cursorBox(1, 4, focused = true, enabled = true, shown = false) == -1, "no cursor is drawn when none is asked for")

    check(m.hint(6, 3) == "6 digits, 3 entered", "the count is read as a hint")
    check(m.completes("123", "1234", 4), "the edit filling the last box completes")
    check(!m.completes("1234", "1234", 4), "the same code doesn't complete again")
    check(!m.completes("12", "123", 4), "a short code doesn't complete")

    if (failures > 0) kotlin.system.exitProcess(1)
    println("ok   code model")
}
