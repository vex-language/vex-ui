package org.vexlang.ui

import android.os.Build
import android.view.View
import android.view.Window
import android.view.WindowInsets
import android.view.WindowInsetsController

// The status and navigation bars of the window, drawn as the visible screen
// asks: the top screen of the stack in front, or the app's defaults from
// its [app] table outside any stack. The bars stay transparent over the
// edge-to-edge window, so only their icons' colour and the status bar's
// visibility change.
internal object SystemBars {
    // The window the bars belong to, set by the activity.
    var window: Window? = null
    // Whether the system is in dark mode.
    var night = false
    // The app's default statusBarStyle and navBarStyle cases.
    private var appStatus = BarStyle.AUTOMATIC
    private var appNav = BarStyle.AUTOMATIC
    // What was last applied, so an unchanged state sets nothing; -1 before
    // the first.
    private var applied = -1

    // Takes [w] and reads the app's defaults from the resources the build
    // writes from the [app] table.
    fun attach(w: Window) {
        window = w
        val c = w.context
        fun setting(name: String): String? {
            val id = c.resources.getIdentifier(name, "string", c.packageName)
            return if (id == 0) null else c.getString(id)
        }
        appStatus = BarStyle.parse(setting("vx_status_bar_style"))
        appNav = BarStyle.parse(setting("vx_navigation_bar_style"))
        applied = -1
        update()
    }

    // Applies the visible screen's bars to the window when they changed.
    @Suppress("DEPRECATION")
    fun update() {
        val w = window ?: return
        val s = Backend.view(0)?.let { visible(it) }
        val lightStatus = BarStyle.lightBar(s?.statusStyle ?: BarStyle.APP, appStatus, night)
        val lightNav = BarStyle.lightBar(s?.navStyle ?: BarStyle.APP, appNav, night)
        val hidden = s?.statusHidden ?: false
        val state = (if (lightStatus) 1 else 0) or (if (lightNav) 2 else 0) or (if (hidden) 4 else 0)
        if (state == applied) return
        val was = applied
        applied = state
        val decor = w.decorView
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            // From the decor view, which this creates: before setContentView
            // the window's own controller has no decor and throws.
            val c = decor.windowInsetsController ?: return
            val mask = WindowInsetsController.APPEARANCE_LIGHT_STATUS_BARS or WindowInsetsController.APPEARANCE_LIGHT_NAVIGATION_BARS
            var flags = 0
            if (lightStatus) flags = flags or WindowInsetsController.APPEARANCE_LIGHT_STATUS_BARS
            if (lightNav) flags = flags or WindowInsetsController.APPEARANCE_LIGHT_NAVIGATION_BARS
            c.setSystemBarsAppearance(flags, mask)
            if (was < 0 || (was and 4 != 0) != hidden) {
                if (hidden) {
                    c.systemBarsBehavior = WindowInsetsController.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
                    c.hide(WindowInsets.Type.statusBars())
                } else {
                    c.show(WindowInsets.Type.statusBars())
                }
            }
        } else {
            var flags = View.SYSTEM_UI_FLAG_LAYOUT_STABLE or View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN or
                View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION
            if (lightStatus) flags = flags or View.SYSTEM_UI_FLAG_LIGHT_STATUS_BAR
            if (lightNav) flags = flags or View.SYSTEM_UI_FLAG_LIGHT_NAVIGATION_BAR
            if (hidden) flags = flags or View.SYSTEM_UI_FLAG_FULLSCREEN
            decor.systemUiVisibility = flags
        }
    }

    // Returns the screen in front under [v]: the top one of the last stack
    // in tree order on screen, outside covered screens.
    private fun visible(v: View): VexScreen? {
        if (v.visibility != View.VISIBLE) return null
        if (v is VexStack) {
            val top = v.model.top ?: return null
            return visible(top.content) ?: top
        }
        val host = Backend.hostOf(v) ?: return null
        var found: VexScreen? = null
        for (i in 0 until host.childCount) visible(host.getChildAt(i))?.let { found = it }
        return found
    }

    fun release() {
        window = null
        applied = -1
    }
}
