// Tests the bookkeeping of a stack of screens: pushes and pops told apart,
// one change per commit, destroyed screens kept while a transition shows
// them, native pops and the moves that undo them, run on the JVM with no
// device: tools/check.sh compiles them with StackModel.kt.
package org.vexlang.ui

private var failures = 0

private fun check(ok: Boolean, what: String) {
    if (!ok) {
        failures++
        System.err.println("FAIL $what")
    }
}

private fun stack(vararg names: String): StackModel<String> {
    val m = StackModel<String>()
    for (n in names) m.insert(n, null)
    m.commit(true)
    return m
}

private fun firstCommitShowsTheTopWithoutATransition() {
    val m = stack("a", "b")
    check(m.top == "b", "the top after the first commit is b, not ${m.top}")
    check(!m.animating, "the first commit animates nothing")
    check(m.depth == 1 && m.canPop, "a stack of two can pop")
}

private fun pushGoesForwardAndAnimates() {
    val m = stack("a")
    m.insert("b", null)
    val p = m.commit(true)
    check(p.from == "a" && p.to == "b", "a push goes from a to b")
    check(p.forward && p.animate, "a push goes forward, animated")
    check(m.moving == listOf("a", "b"), "the push moves a and b, not ${m.moving}")
    check(m.transitionEnded().isEmpty(), "a push drops nothing")
}

private fun skipAnimationAppliesAtOnce() {
    val m = stack("a")
    m.insert("b", null)
    m.skip = true
    val p = m.commit(true)
    check(!p.animate && m.top == "b", "a skipped push shows b at once")
    m.insert("c", null)
    check(m.commit(true).animate, "the skip lasts one commit")
    check(!stack("a").also { it.insert("b", null) }.commit(false).animate, "no animations, no transition")
}

private fun popKeepsTheOutgoingScreenUntilTheEnd() {
    val m = stack("a", "b")
    m.remove("b")
    val p = m.commit(true)
    check(p.to == "a" && !p.forward && p.animate, "a destroy of the top pops back to a")
    check(p.drop.isEmpty() && m.children.contains("b"), "b stays while the pop shows it")
    check(m.transitionEnded() == listOf("b"), "b goes when the pop ends")
    check(m.children == listOf("a"), "only a is left, not ${m.children}")
}

private fun popToTheRootDropsCoveredScreensAtOnce() {
    val m = stack("a", "b", "c")
    m.remove("b")
    m.remove("c")
    val p = m.commit(true)
    check(p.to == "a" && !p.forward, "a pop to the root goes back to a")
    check(p.drop == listOf("b"), "the covered b goes at once, not ${p.drop}")
    check(m.transitionEnded() == listOf("c"), "c goes when the pop ends")
}

private fun replacingTheTopIsAPush() {
    val m = stack("a", "b")
    m.remove("b")
    m.insert("x", null)
    val p = m.commit(true)
    check(p.from == "b" && p.to == "x" && p.forward, "a replaced top is pushed")
    check(m.transitionEnded() == listOf("b"), "the replaced screen goes when the push ends")
}

private fun oneChangePerCommit() {
    val m = stack("a")
    m.insert("b", null)
    m.insert("c", null)
    val p = m.commit(true)
    check(p.from == "a" && p.to == "c", "two pushes in one buffer are one change, to c")
    check(m.children == listOf("a", "b", "c"), "b stays, covered")
}

private fun aNewChangeStopsTheRunningTransition() {
    val m = stack("a", "b")
    m.remove("b")
    m.commit(true)
    m.insert("c", null)
    val p = m.commit(true)
    check(p.cancel, "a change during a transition stops it")
    check(p.drop == listOf("b"), "the stopped pop's destroyed screen goes at once, not ${p.drop}")
    check(p.from == "a" && p.to == "c" && p.forward, "then a pushes c")
}

private fun nativePopThenItsDestroy() {
    val m = stack("a", "b", "c")
    val p = m.pop(1, true)!!
    check(p.from == "c" && p.to == "b" && !p.forward && p.animate, "a native pop goes back from c to b")
    check(m.top == "b" && m.depth == 1, "b shows after the native pop")
    check(m.children.contains("c"), "c stays until the core destroys it")
    // The core's destroy arrives while the transition runs.
    m.remove("c")
    val d = m.commit(true)
    check(d.from == "b" && d.to == "b" && !d.animate, "the destroy after a native pop changes nothing on screen")
    check(d.drop.isEmpty(), "c waits for the transition")
    check(m.transitionEnded() == listOf("c"), "c goes when the native pop ends")
    check(m.pop(1, true) == null, "nothing to pop to at depth 1 from depth 1")
}

private fun nativePopAfterTheTransitionEnded() {
    val m = stack("a", "b")
    m.pop(0, true)
    check(m.transitionEnded().isEmpty(), "a native pop drops nothing itself")
    m.remove("b")
    val d = m.commit(true)
    check(d.drop == listOf("b"), "a destroy after the native pop ended drops b at once")
    check(!m.canPop, "the root can't pop")
}

private fun refusedPopShowsTheScreensAgain() {
    val m = stack("a", "b", "c")
    m.pop(0, true)
    m.transitionEnded()
    m.move("b", null)
    m.move("c", null)
    val p = m.commit(true)
    check(p.from == "a" && p.to == "c" && p.forward && p.animate, "a refused pop pushes c back")
    check(m.depth == 2, "the stack is back at depth 2, not ${m.depth}")
}

private fun anotherCommitKeepsAPendingNativePop() {
    val m = stack("a", "b")
    m.pop(0, true)
    m.transitionEnded()
    val p = m.commit(true)
    check(p.to == "a" && p.from == "a", "a commit before the destroy keeps the popped screen hidden")
}

fun main() {
    firstCommitShowsTheTopWithoutATransition()
    pushGoesForwardAndAnimates()
    skipAnimationAppliesAtOnce()
    popKeepsTheOutgoingScreenUntilTheEnd()
    popToTheRootDropsCoveredScreensAtOnce()
    replacingTheTopIsAPush()
    oneChangePerCommit()
    aNewChangeStopsTheRunningTransition()
    nativePopThenItsDestroy()
    nativePopAfterTheTransitionEnded()
    refusedPopShowsTheScreensAgain()
    anotherCommitKeepsAPendingNativePop()
    if (failures > 0) kotlin.system.exitProcess(1)
    println("ok   stack model")
}
