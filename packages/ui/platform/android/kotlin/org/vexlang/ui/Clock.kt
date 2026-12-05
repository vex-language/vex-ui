package org.vexlang.ui

// The hour of a 12-hour clock, with no Android types, so it is tested on
// the JVM.
internal object Clock {
    // Returns the hour of the day [hour] on a 12-hour clock, 1 to 12.
    fun twelve(hour: Int): Int = if (hour % 12 == 0) 12 else hour % 12

    // Returns whether the hour of the day [hour] is after noon.
    fun pm(hour: Int): Boolean = hour >= 12

    // Returns the hour of the day shown as [twelve] on a 12-hour clock,
    // after noon when [pm].
    fun hour(twelve: Int, pm: Boolean): Int = twelve % 12 + if (pm) 12 else 0

    // Returns whether the locale's time pattern [pattern], as
    // `getBestDateTimePattern` gives it for "hm", puts the AM or PM marker
    // before the hour.
    fun markerFirst(pattern: String): Boolean {
        val marker = pattern.indexOf('a')
        val hour = pattern.indexOfFirst { it == 'h' || it == 'K' }
        return marker >= 0 && hour >= 0 && marker < hour
    }
}
