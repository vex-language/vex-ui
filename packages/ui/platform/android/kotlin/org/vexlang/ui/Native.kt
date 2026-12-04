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

    // Starts the program once per process; returns 1 when the library is a
    // debug build.
    @JvmStatic external fun start(abi: Int): Int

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

    @JvmStatic
    fun setBuffers(patch: ByteBuffer, scratch: ByteBuffer) {
        this.patch = patch.order(ByteOrder.LITTLE_ENDIAN)
        this.scratch = scratch.order(ByteOrder.LITTLE_ENDIAN)
    }

    @JvmStatic
    fun apply(length: Int) = Backend.apply(length)

    @JvmStatic
    fun requestFrame() = Backend.requestFrame()

    @JvmStatic
    fun measureText(length: Int) = Measure.text(length)

    @JvmStatic
    fun measureControl(kind: Int, length: Int, width: Double, height: Double) =
        Measure.control(kind, length, width, height)

    @JvmStatic
    fun release() = Backend.release()

    // Writes [text] as UTF-8 at the start of [scratch]; returns its length.
    fun putText(text: CharSequence): Int {
        val bytes = text.toString().toByteArray(Charsets.UTF_8)
        if (bytes.size > scratch.capacity()) reserve(bytes.size)
        scratch.clear()
        scratch.put(bytes)
        return bytes.size
    }
}
