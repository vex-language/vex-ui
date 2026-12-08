package org.vexlang.ui

import kotlin.math.abs
import kotlin.math.ceil
import kotlin.math.floor
import kotlin.math.roundToLong

// The release speed, in dp a second, above which a snapping view moves on
// to the next snap point rather than back.
internal const val SNAP_FLING_DP = 300.0

// Where snapping scroll views and lists come to rest. Offsets are in pixels
// from the content's place at rest; a velocity is in pixels a second,
// positive as the offset grows. Free of Android types, so it is tested on
// the JVM.
internal object Snap {
    // Returns the offset among the first [n] of [offsets], ascending, at
    // which content released at [velocity] from [current] rests, given it
    // would stop at [natural]: the nearest to [natural], or the next one on
    // when a release faster than [fling] would otherwise go back.
    fun pick(offsets: LongArray, n: Int, current: Long, natural: Long, velocity: Int, fling: Int): Long {
        if (n == 0) return natural
        var best = offsets[0]
        for (k in 1 until n) if (abs(offsets[k] - natural) < abs(best - natural)) best = offsets[k]
        if (velocity > fling && best <= current) {
            for (k in 0 until n) if (offsets[k] > current) return offsets[k]
        } else if (velocity < -fling && best >= current) {
            for (k in n - 1 downTo 0) if (offsets[k] < current) return offsets[k]
        }
        return best
    }

    // Returns the offset of the page, [page] pixels long, at which content
    // released at [velocity] from [current] rests: the next page on for a
    // release faster than [fling], else the nearest; at most [most].
    fun page(current: Long, velocity: Int, fling: Int, page: Int, most: Long): Long {
        if (page <= 0) return current
        val at = current.toDouble() / page
        val index = when {
            velocity > fling -> floor(at + 0.001) + 1
            velocity < -fling -> ceil(at - 0.001) - 1
            else -> Math.round(at).toDouble()
        }
        return (index * page).roundToLong().coerceIn(0L, maxOf(0L, most))
    }
}
