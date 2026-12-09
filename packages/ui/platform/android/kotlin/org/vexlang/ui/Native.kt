package org.vexlang.ui

import java.nio.ByteBuffer
import java.nio.ByteOrder

// The methods of the app library's native half, which it registers when it
// loads, the methods it calls back, and the two buffers both halves share:
// the patches committed during a call, and scratch space for environments,
// event text and measurements.
internal object Native {
    var patch: ByteBuffer = ByteBuffer.allocate(0)
        private set
    var scratch: ByteBuffer = ByteBuffer.allocate(0)
        private set

    // Starts the program once per process; returns its flags: [DEBUG] when
    // the library is a debug build, [TESTS] when it is a test library, whose
    // tests run in place of a program.
    @JvmStatic external fun start(abi: Int): Int

    const val DEBUG = 1
    const val TESTS = 2

    // Runs the tests of a test library on a thread of their own, with [args]
    // as their command line; the process ends when they finish.
    @JvmStatic external fun runTests(args: Array<String>)

    // Attaches the backend with the environment in [scratch]; returns the
    // patch bytes to apply.
    @JvmStatic external fun attach(): Int

    // Reports the environment in [scratch].
    @JvmStatic external fun environment()

    // Runs the requested frame; returns the patch bytes to apply.
    @JvmStatic external fun frame(timeNanos: Long): Int

    // Delivers an event, with [textLength] bytes of UTF-8 text at the start
    // of [scratch], or none when it is negative; returns the patch bytes to
    // apply.
    @JvmStatic external fun event(
        id: Int, kind: Int, phase: Int, flags: Int,
        x: Double, y: Double, dx: Double, dy: Double, value: Double,
        start: Long, end: Long, serial: Long, timeNanos: Long, textLength: Int,
    ): Int

    // Grows [scratch] to at least [size] bytes.
    @JvmStatic external fun reserve(size: Int)

    // Detaches the backend; the core keeps its tree.
    @JvmStatic external fun detach()

    // Collects garbage when the pause fits before [deadlineNanos], on
    // System.nanoTime's clock, and no frame is pending.
    @JvmStatic external fun collectIdle(deadlineNanos: Long)

    // The list cell callbacks below each leave the length of the patch
    // bytes to apply at the start of [scratch].

    // Returns the reuse group of the item [item] of [section] of the list
    // [list].
    @JvmStatic external fun listCellType(list: Int, section: Int, item: Int): Int

    // Binds the cell [cell], 0 for a new one, of the list [list] to the
    // item [item] of [section] laid out [width] dp wide; returns the row's
    // height.
    @JvmStatic external fun listBind(list: Int, cell: Int, section: Int, item: Int, width: Double): Double

    // Tells the core the cell [cell] of the list [list] left the screen.
    @JvmStatic external fun listUnbind(list: Int, cell: Int)

    // Reports the geometry, in dp, that the screen [id] gave itself in its
    // layout, with its bar [hidden]; [fresh] when it is the screen's first
    // report or its size or bar changed since the last. Returns whether it
    // reported, after which a frame lays the screen out again.
    @JvmStatic external fun screenChanged(
        id: Int, fresh: Boolean, hidden: Boolean,
        width: Double, height: Double, top: Double, left: Double, bottom: Double, right: Double,
    ): Boolean

    @JvmStatic
    fun setBuffers(patch: ByteBuffer, scratch: ByteBuffer) {
        this.patch = patch.order(ByteOrder.LITTLE_ENDIAN)
        this.scratch = scratch.order(ByteOrder.LITTLE_ENDIAN)
    }

    @JvmStatic
    fun apply(length: Int) = Backend.applyInCore(length)

    @JvmStatic
    fun requestFrame() = Backend.requestFrame()

    @JvmStatic
    fun measureText(length: Int) = Measure.text(length)

    @JvmStatic
    fun measureControl(kind: Int, length: Int, width: Double, height: Double) =
        Measure.control(kind, length, width, height)

    @JvmStatic
    fun release() = Backend.release()

    @JvmStatic
    fun testAttach() = TestHost.attach()

    @JvmStatic
    fun testEnvironment(keyboard: Double) = TestHost.environment(keyboard)

    @JvmStatic
    fun testTap(id: Int): Boolean = TestHost.tap(id)

    @JvmStatic
    fun testTapLink(id: Int, index: Int): Boolean = TestHost.tapLink(id, index)

    @JvmStatic
    fun testEnterText(id: Int, text: ByteArray): Boolean = TestHost.enterText(id, String(text, Charsets.UTF_8))

    @JvmStatic
    fun testChangeValue(id: Int, value: Double, phase: Int): Boolean = TestHost.changeValue(id, value, phase)

    @JvmStatic
    fun testFocus(id: Int): Boolean = TestHost.focus(id)

    @JvmStatic
    fun testSubmit(id: Int): Boolean = TestHost.submit(id)

    @JvmStatic
    fun testScroll(id: Int, x: Double, y: Double): Boolean = TestHost.scroll(id, x, y)

    @JvmStatic
    fun testChooseMenu(id: Int, index: Int): Boolean = TestHost.chooseMenu(id, index)

    @JvmStatic
    fun testEmit(id: Int, name: ByteArray, value: ByteArray): Boolean = TestHost.emit(id, String(name, Charsets.UTF_8), value)

    @JvmStatic
    fun testReadBack(): ByteArray = TestHost.readBack()

    @JvmStatic
    fun testPixel(x: Double, y: Double): Int = TestHost.pixel(x, y)

    @JvmStatic
    fun testOpenedUrls(): ByteArray = TestHost.openedUrls()

    @JvmStatic
    fun testImagesPending(): Int = imagesPending

    @JvmStatic
    fun testBack(): Boolean = Navigation.back()

    @JvmStatic
    fun testSwipeBack(completes: Boolean): Boolean = Navigation.swipeBack(completes)

    // Writes [text] as UTF-8 at the start of [scratch]; returns its length.
    // Writes [bytes] to the start of [scratch]; returns their count.
    fun putBytes(bytes: ByteArray): Int {
        if (bytes.size > scratch.capacity()) reserve(bytes.size)
        scratch.clear()
        scratch.put(bytes)
        return bytes.size
    }

    fun putText(text: CharSequence): Int {
        val bytes = text.toString().toByteArray(Charsets.UTF_8)
        if (bytes.size > scratch.capacity()) reserve(bytes.size)
        scratch.clear()
        scratch.put(bytes)
        return bytes.size
    }
}
