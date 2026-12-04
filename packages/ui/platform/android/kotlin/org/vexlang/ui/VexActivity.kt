package org.vexlang.ui

import android.animation.ValueAnimator
import android.app.UiModeManager
import android.content.res.Configuration
import android.os.Build
import android.os.Bundle
import android.util.TypedValue
import android.view.View
import android.view.ViewTreeObserver
import androidx.activity.ComponentActivity
import androidx.activity.enableEdgeToEdge
import androidx.core.graphics.Insets
import androidx.core.view.ViewCompat
import androidx.core.view.WindowInsetsCompat

// The activity that runs the app's Vex program and shows its views; an
// app's MainActivity subclasses it and adds nothing.
open class VexActivity : ComponentActivity() {
    private companion object {
        init {
            System.loadLibrary("app")
        }

        // The activity whose window the backend is attached to: the core has
        // one window, which the newest activity to show takes over.
        val attachment = Attachment<VexActivity> { Native.detach() }
    }

    private lateinit var root: VexRootView
    private val attached get() = attachment.holds(this)
    // Whether the root has been laid out with insets, so it can attach.
    private var ready = false
    private var safe = Insets.NONE
    private var ime = Insets.NONE
    // Active 0, inactive 1, background 2.
    private var phase = 1
    private var night = false
    private var reported: ByteArray? = null
    // The root's size in pixels, from its latest measure, which its width
    // and height catch up with only at layout.
    private var width = 0
    private var height = 0

    override fun onCreate(savedInstanceState: Bundle?) {
        enableEdgeToEdge()
        super.onCreate(savedInstanceState)
        Backend.debug = Native.start(ABI) and 1 != 0
        night = isNight(resources.configuration)
        root = VexRootView(this)
        root.onResize = { w, h ->
            width = w
            height = h
            // Inside the traversal, so the new frames are laid out in it.
            if (attached && report()) Backend.apply(Native.frame(System.nanoTime()))
        }
        ViewCompat.setOnApplyWindowInsetsListener(root) { _, insets ->
            safe = insets.getInsets(WindowInsetsCompat.Type.systemBars() or WindowInsetsCompat.Type.displayCutout())
            ime = insets.getInsets(WindowInsetsCompat.Type.ime())
            report()
            insets
        }
        setContentView(root)
        // The splash stays until the first draw, which already holds the
        // first frame's views, and then goes at once rather than fading
        // over them.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) splashScreen.setOnExitAnimationListener { it.remove() }
        // Attaches before the first draw, once the window has a size and
        // insets, and draws again with the first frame's views.
        root.viewTreeObserver.addOnPreDrawListener(object : ViewTreeObserver.OnPreDrawListener {
            override fun onPreDraw(): Boolean {
                root.viewTreeObserver.removeOnPreDrawListener(this)
                ready = true
                attach()
                return false
            }
        })
    }

    override fun onResume() {
        super.onResume()
        phase = 0
        // An activity shown again after a newer one took the window takes
        // it back.
        if (ready && !attached) attach() else report()
    }

    override fun onPause() {
        super.onPause()
        phase = 1
        report()
    }

    override fun onStop() {
        super.onStop()
        phase = 2
        report()
    }

    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        val n = isNight(newConfig)
        if (n != night) {
            night = n
            Backend.configurationChanged(this)
        }
        report()
    }

    // An activity Android recreates still calls this after the new one took
    // the window, so only the owner detaches.
    override fun onDestroy() {
        attachment.release(this)
        super.onDestroy()
    }

    // Attaches the backend to this activity's root, detaching the activity
    // that had it first; the core replays the tree it kept into the new
    // root, so the app's state carries on.
    private fun attach() {
        attachment.take(this)
        Backend.attachRoot(this, root)
        reported = null
        writeEnvironment()
        Backend.apply(Native.attach())
    }

    private fun isNight(c: Configuration) =
        c.uiMode and Configuration.UI_MODE_NIGHT_MASK == Configuration.UI_MODE_NIGHT_YES

    // Reports the environment when it differs from the last report; returns
    // whether it did.
    private fun report(): Boolean {
        if (!attached) return false
        if (!writeEnvironment()) return false
        Native.environment()
        return true
    }

    // Writes the environment and locale into the scratch buffer, in the
    // native half's layout; returns whether they differ from the last ones.
    private fun writeEnvironment(): Boolean {
        val c = resources.configuration
        val metrics = resources.displayMetrics
        val d = metrics.density
        val locale = c.locales[0].toLanguageTag().toByteArray(Charsets.UTF_8)
        if (Native.scratch.capacity() < 84 + locale.size) Native.reserve(84 + locale.size)
        val s = Native.scratch
        s.putDouble(0, width / d.toDouble())
        s.putDouble(8, height / d.toDouble())
        s.putDouble(16, d.toDouble())
        s.putDouble(24, safe.top / d.toDouble())
        s.putDouble(32, safe.left / d.toDouble())
        s.putDouble(40, safe.bottom / d.toDouble())
        s.putDouble(48, safe.right / d.toDouble())
        s.putDouble(56, (ime.bottom - safe.bottom).coerceAtLeast(0) / d.toDouble())
        s.putDouble(64, TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_SP, 16f, metrics) / (16.0 * d))
        s.put(72, (if (isNight(c)) 1 else 0).toByte())
        s.put(73, (if (highContrast()) 1 else 0).toByte())
        s.put(74, (if (c.layoutDirection == View.LAYOUT_DIRECTION_RTL) 1 else 0).toByte())
        s.put(75, phase.toByte())
        var flags = 0
        if (!ValueAnimator.areAnimatorsEnabled()) flags = flags or 1
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S && c.fontWeightAdjustment > 0) flags = flags or 2
        s.putInt(76, flags)
        s.putInt(80, locale.size)
        for (k in locale.indices) s.put(84 + k, locale[k])
        val bytes = ByteArray(84 + locale.size)
        for (k in bytes.indices) bytes[k] = s.get(k)
        if (bytes.contentEquals(reported)) return false
        reported = bytes
        return true
    }

    private fun highContrast(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.UPSIDE_DOWN_CAKE) return false
        val m = getSystemService(UiModeManager::class.java) ?: return false
        return m.contrast > 0.5f
    }
}
