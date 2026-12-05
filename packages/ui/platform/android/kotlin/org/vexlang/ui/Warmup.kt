package org.vexlang.ui

import android.graphics.Canvas
import android.graphics.HardwareRenderer
import android.graphics.PixelFormat
import android.graphics.RenderNode
import android.hardware.HardwareBuffer
import android.media.ImageReader
import android.os.Build
import android.text.TextPaint
import android.view.View
import android.view.ViewGroup
import android.widget.TextView
import kotlin.math.ceil

// The text size, in pixels, above which glyphs are drawn as paths rather
// than from the glyph atlas, and the GPU's first draw of them is slow.
private const val PATH_GLYPH_PX = 256f

// Whether the glyphs have been warmed in this process.
private var warmed = false

// Draws each glyph the large labels under [root] can show, once, into a
// surface nobody sees, on the render thread the window shares, so the
// first frame that changes such a label doesn't wait for the GPU to
// prepare those glyphs. Numeric labels get every digit; others get their
// own characters.
internal fun warmGlyphs(root: View) {
    if (warmed || Build.VERSION.SDK_INT < Build.VERSION_CODES.Q || !root.isHardwareAccelerated) return
    warmed = true
    val labels = ArrayList<TextView>()
    collectLarge(root, labels)
    if (labels.isEmpty()) return
    val paints = labels.map { TextPaint(it.paint) }
    val glyphs = labels.map { glyphSet(it.text.toString()) }
    var w = 1
    var h = 1
    for (i in paints.indices) {
        val p = paints[i]
        for (c in glyphs[i]) w = maxOf(w, ceil(p.measureText(c.toString())).toInt())
        h = maxOf(h, ceil(p.descent() - p.ascent()).toInt())
    }
    drawUnseen(root, minOf(w, 2048), minOf(h, 2048)) { canvas ->
        for (i in paints.indices) {
            val p = paints[i]
            for (c in glyphs[i]) canvas.drawText(c.toString(), 0f, -p.ascent(), p)
        }
    }
}

// Shows the scroll bars of the lists and vertical scroll views under [v]
// once, as they appear, so the GPU prepares the thumb's rounded shape now
// rather than in the first frame of a scroll, where it takes longer than a
// frame at 120 Hz.
internal fun warmScrollBars(v: View) {
    when (v) {
        is VexListView -> v.flashScrollBar()
        is VexVScroll -> v.flashScrollBar()
        is ViewGroup -> for (i in 0 until v.childCount) warmScrollBars(v.getChildAt(i))
    }
}

// Draws what [draw] records into a [w] by [h] surface nobody sees, on the
// render thread the window shares, so the pipelines it needs are ready for
// the window's frames.
private fun drawUnseen(root: View, w: Int, h: Int, draw: (Canvas) -> Unit) {
    val node = RenderNode("warm-up")
    node.setPosition(0, 0, w, h)
    draw(node.beginRecording())
    node.endRecording()
    val reader = ImageReader.newInstance(w, h, PixelFormat.RGBA_8888, 1,
        HardwareBuffer.USAGE_GPU_COLOR_OUTPUT or HardwareBuffer.USAGE_GPU_SAMPLED_IMAGE)
    val renderer = HardwareRenderer()
    renderer.setSurface(reader.surface)
    renderer.setContentRoot(node)
    renderer.createRenderRequest().setWaitForPresent(false).syncAndDraw()
    // Released once the render thread is surely done with the one frame.
    root.postDelayed({
        renderer.destroy()
        reader.close()
    }, 1000)
}

// Runs a button's release fade once, unseen, so the first press doesn't
// wait for the animation code to load.
internal fun warmPress(root: View) {
    val b = firstButton(root) ?: return
    b.animate().alpha(b.alpha).setDuration(1)
}

// Returns the first button under [v], or null.
private fun firstButton(v: View): VexButton? {
    if (v is VexButton) return v
    if (v is ViewGroup) for (i in 0 until v.childCount) firstButton(v.getChildAt(i))?.let { return it }
    return null
}

// Adds the text views under [v] whose glyphs are drawn as paths to [out].
private fun collectLarge(v: View, out: ArrayList<TextView>) {
    if (v is TextView && v.paint.textSize * maxOf(1f, v.scaleX, v.scaleY) > PATH_GLYPH_PX) out.add(v)
    if (v is ViewGroup) for (i in 0 until v.childCount) collectLarge(v.getChildAt(i), out)
}

// Returns the characters to draw for a label showing [text]: every digit
// as well when it shows a number.
private fun glyphSet(text: String): Set<Char> {
    val set = LinkedHashSet<Char>()
    if (text.any { it.isDigit() }) "0123456789".forEach { set.add(it) }
    text.forEach { if (!it.isWhitespace()) set.add(it) }
    return set
}
