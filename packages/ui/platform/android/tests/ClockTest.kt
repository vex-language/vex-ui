// Tests of the 12-hour clock the time wheel shows, run on the JVM with no
// device: tools/check.sh compiles them with Clock.kt.
package org.vexlang.ui

private var failures = 0

private fun check(ok: Boolean, what: String) {
    if (!ok) {
        failures++
        System.err.println("FAIL $what")
    }
}

fun main() {
    check(Clock.twelve(0) == 12 && !Clock.pm(0), "midnight is 12 AM")
    check(Clock.twelve(12) == 12 && Clock.pm(12), "noon is 12 PM")
    check(Clock.twelve(13) == 1 && Clock.twelve(23) == 11, "afternoon hours count from 1")
    for (h in 0 until 24) {
        check(Clock.hour(Clock.twelve(h), Clock.pm(h)) == h, "hour $h survives the 12-hour clock")
    }
    check(!Clock.markerFirst("h:mm a"), "the marker follows the hour in English")
    check(Clock.markerFirst("a h:mm"), "the marker leads the hour in Korean")
    check(Clock.markerFirst("aK:mm"), "the marker leads the hour in Japanese")
    check(!Clock.markerFirst("HH:mm"), "a 24-hour pattern has no marker")
    if (failures > 0) kotlin.system.exitProcess(1)
    println("ok   clock")
}
