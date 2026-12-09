// Tests of the resource names views report for their test ids, run on the
// JVM with no device: tools/check.sh compiles them with TestId.kt.
package org.vexlang.ui

private var failures = 0

private fun check(ok: Boolean, what: String) {
    if (!ok) {
        failures++
        System.err.println("FAIL $what")
    }
}

// A node's resource name and content description, as a view's
// accessibility node carries them.
private class Node(var resourceName: String? = null, var description: String? = null)

private fun reported(id: String, description: String? = null): Node {
    val node = Node(description = description)
    TestId.report(TestId.resourceName(id)) { node.resourceName = it }
    return node
}

fun main() {
    check(reported("login-signup").resourceName == "login-signup", "a test id is the node's resource name")
    check(reported("toggle-1").resourceName == "toggle-1", "the name is the id as written, with no package")
    check(reported("").resourceName == null, "an empty id reports no name")
    check(TestId.resourceName("") == null, "an empty id is none")
    val labelled = reported("add", description = "Add item")
    check(labelled.resourceName == "add" && labelled.description == "Add item", "the description screen readers speak is kept")

    if (failures > 0) kotlin.system.exitProcess(1)
    println("ok   test id")
}
