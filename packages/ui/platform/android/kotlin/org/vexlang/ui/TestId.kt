package org.vexlang.ui

// The resource names views report for their test ids, which uiautomator
// matches with By.res and prints as resource-id. Free of Android types, so
// it is tested on the JVM.
internal object TestId {
    // Returns the resource name a view with the test id [id] reports, or
    // null when it has none.
    fun resourceName(id: String): String? = id.ifEmpty { null }

    // Gives the node of a view with the test id [id] its resource name
    // through [setName], leaving what screen readers speak alone.
    fun report(id: String?, setName: (String) -> Unit) {
        if (id != null) setName(id)
    }
}
