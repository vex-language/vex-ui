// What the system bars draw, worked out from the cases of the statusBarStyle
// and navBarStyle properties with no Android types, so it is tested on the
// JVM.
package org.vexlang.ui

internal object BarStyle {
    // The cases, as ops.inc numbers them.
    const val APP = 0
    const val AUTOMATIC = 1
    const val LIGHT = 2
    const val DARK = 3

    // Returns whether a bar of [style] draws dark icons, which the platform
    // calls a light bar: [app] stands in for the app case, and automatic
    // follows [night].
    fun lightBar(style: Int, app: Int, night: Boolean): Boolean {
        val s = if (style == APP) app else style
        return when (s) {
            LIGHT -> false
            DARK -> true
            else -> !night
        }
    }

    // Returns the case of an [app] table value: auto, light or dark.
    fun parse(value: String?): Int = when (value) {
        "light" -> LIGHT
        "dark" -> DARK
        else -> AUTOMATIC
    }
}
