package org.vexlang.ui

import android.annotation.SuppressLint
import android.view.MotionEvent
import android.view.View

// The shared listeners that turn touches into events; each finds the id
// from the view it is given.
internal object Events {
    // Where the last touch went down, in dp inside its view.
    private var downX = 0.0
    private var downY = 0.0

    // Records where a touch goes down, never consuming it.
    @SuppressLint("ClickableViewAccessibility")
    private val touch = View.OnTouchListener { v, e ->
        if (e.actionMasked == MotionEvent.ACTION_DOWN) {
            val d = v.resources.displayMetrics.density
            downX = e.x / d.toDouble()
            downY = e.y / d.toDouble()
        }
        false
    }

    private val click = View.OnClickListener { v -> send(v, Event.TAP) }

    // Switches the listener of [event] on [v] of [kind] on or off.
    fun switch(v: View, kind: Int, event: Int, on: Boolean) {
        if (event != Event.TAP) return
        v.setOnClickListener(if (on) click else null)
        v.setOnTouchListener(if (on) touch else null)
        // Labels and images take touches only while a listener is on;
        // a button is clickable whether or not the app listens.
        v.isClickable = on || kind == Kind.BUTTON
    }

    // Sends a tap of the link span [index] of the label [v].
    fun link(v: View, index: Int) = send(v, Event.LINK, index.toLong())

    // Sets where the next tap without a touch, such as one from assistive
    // technologies or a test, lands: the middle of [v].
    fun aim(v: View, x: Float = v.width / 2f, y: Float = v.height / 2f) {
        val d = v.resources.displayMetrics.density
        downX = x / d.toDouble()
        downY = y / d.toDouble()
    }

    private fun send(v: View, kind: Int, serial: Long = 0) {
        if (Backend.applying) return
        val id = (v as? VexView)?.vexId ?: return
        if (Backend.view(id) !== v || !Backend.wants(id, kind)) return
        Backend.apply(Native.event(id, kind, 0, 0, downX, downY, 0.0, 0.0, 0.0, 0, 0, serial, System.nanoTime(), -1))
    }
}
