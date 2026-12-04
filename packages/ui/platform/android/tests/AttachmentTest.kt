// Tests of the activity lifecycle's hold on the core's one window, run on
// the JVM with no device: tools/check.sh compiles them with Attachment.kt.
package org.vexlang.ui

private var failures = 0

private fun check(ok: Boolean, what: String) {
    if (!ok) {
        failures++
        System.err.println("FAIL $what")
    }
}

// A host activity as the lifecycle sees it, with the app state the core
// keeps across windows.
private class Host(val name: String)

private class Core {
    var attached: Host? = null
    var detaches = 0
    var count = 0
}

fun main() {
    val core = Core()
    val window = Attachment<Host> {
        core.attached = null
        core.detaches++
    }
    fun create(h: Host) {
        window.take(h)
        core.attached = h
    }

    val a = Host("a")
    val b = Host("b")
    create(a)
    core.count = 3
    check(window.holds(a) && core.attached === a, "a is attached")

    // A relaunch: Android creates the new activity before it destroys the
    // old one.
    create(b)
    check(core.detaches == 1, "b's attach detaches a first")
    check(!window.release(a), "a's late destroy is not the owner's")
    check(window.holds(b) && core.attached === b, "b stays attached after a's destroy")
    check(core.detaches == 1, "a's late destroy detaches nothing")
    check(core.count == 3, "the app state is kept")

    // a shown again, as when b finishes and a is still alive, takes the
    // window back.
    create(a)
    check(window.holds(a) && core.detaches == 2, "a takes the window back")
    check(!window.release(b), "b's destroy leaves a attached")
    check(window.release(a) && core.attached == null && core.detaches == 3, "a's destroy detaches")
    check(!window.release(a) && core.detaches == 3, "a second destroy does nothing")

    if (failures > 0) {
        System.err.println("$failures failed")
        kotlin.system.exitProcess(1)
    }
    println("ok   attachment")
}
