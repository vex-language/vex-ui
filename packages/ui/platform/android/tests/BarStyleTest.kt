// Tests of the system bars' icon colour, run on the JVM with no device:
// tools/check.sh compiles them with BarStyle.kt.
package org.vexlang.ui

private var failures = 0

private fun check(ok: Boolean, what: String) {
    if (!ok) {
        failures++
        System.err.println("FAIL $what")
    }
}

fun main() {
    check(!BarStyle.lightBar(BarStyle.LIGHT, BarStyle.AUTOMATIC, false), "light content is not a light bar")
    check(BarStyle.lightBar(BarStyle.DARK, BarStyle.AUTOMATIC, true), "dark content is a light bar, even at night")
    check(BarStyle.lightBar(BarStyle.AUTOMATIC, BarStyle.LIGHT, false), "automatic draws dark icons by day")
    check(!BarStyle.lightBar(BarStyle.AUTOMATIC, BarStyle.DARK, true), "automatic draws light icons at night")
    check(BarStyle.lightBar(BarStyle.APP, BarStyle.DARK, true), "the app case takes the app's default")
    check(!BarStyle.lightBar(BarStyle.APP, BarStyle.AUTOMATIC, true), "an automatic app default follows the night")
    check(BarStyle.parse("light") == BarStyle.LIGHT && BarStyle.parse("dark") == BarStyle.DARK, "light and dark parse")
    check(BarStyle.parse("auto") == BarStyle.AUTOMATIC && BarStyle.parse(null) == BarStyle.AUTOMATIC, "anything else is automatic")

    if (failures > 0) kotlin.system.exitProcess(1)
    println("ok   bar style")
}
