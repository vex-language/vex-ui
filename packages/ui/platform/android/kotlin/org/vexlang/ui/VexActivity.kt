package org.vexlang.ui

import android.animation.ValueAnimator
import android.app.Activity
import android.app.UiModeManager
import android.content.res.Configuration
import android.graphics.Color
import android.graphics.Insets
import android.os.Build
import android.os.Bundle
import android.os.Looper
import android.util.TypedValue
import android.view.View
import android.view.ViewTreeObserver
import android.view.WindowInsets
import android.view.WindowInsetsController
import android.view.WindowManager
import android.window.OnBackInvokedCallback
import android.window.OnBackInvokedDispatcher

// The activity that runs the app's Vex program and shows its views; an
// app's MainActivity subclasses it and adds nothing.
open class VexActivity : Activity() {
    private companion object {
        init {
            System.loadLibrary("app")
        }

        // The activity whose window the backend is attached to: the core has
        // one window, which the newest activity to show takes over.
        val attachment = Attachment<VexActivity> { Native.detach() }

        // Whether the native packages' registrants ran, once per process.
        var packagesRegistered = false

        // The platform's default size of each text style in sp: display,
        // headline, title, subtitle, body, callout, label, footnote and
        // caption, scaled for the user's text size as the platform scales sp.
        val textStyleSizes = floatArrayOf(36f, 24f, 22f, 16f, 16f, 14f, 14f, 12f, 11f)

        // Where the locale's length is in an environment in the scratch buffer.
        const val ENV_LOCALE = 80 + 8 * 9

        // How long the keyboard takes to move, as the platform animates it.
        const val KEYBOARD_SECONDS = 0.25
    }

    private lateinit var root: VexRootView
    private val attached get() = attachment.holds(this)
    // Whether the library is a test library, whose tests drive the views in
    // place of the app.
    private var testing = false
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
    // The callback that takes system back on API 33 and later while a stack
    // can pop, and whether it is registered.
    private var backCallback: Any? = null
    private var backRegistered = false

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        PlatformViews.created(this)
        if (!packagesRegistered) {
            packagesRegistered = true
            PlatformViews.registerPackages(applicationContext)
        }
        val flags = Native.start(ABI)
        Backend.debug = flags and Native.DEBUG != 0
        testing = flags and Native.TESTS != 0
        night = isNight(resources.configuration)
        drawBehindBars()
        root = VexRootView(this)
        root.onResize = { w, h ->
            width = w
            height = h
            // Inside the traversal, so the new frames are laid out in it.
            if (attached && report()) Backend.apply(Native.frame(System.nanoTime()))
        }
        root.setOnApplyWindowInsetsListener { _, insets ->
            val before = keyboardHeight()
            readInsets(insets)
            val after = keyboardHeight()
            // The keyboard is reported as it moves, then the environment.
            if (attached && !testing && after != before) {
                val phase = if (before == 0.0) Phase.BEGAN else if (after == 0.0) Phase.ENDED else Phase.CHANGED
                Backend.apply(Native.event(0, Event.KEYBOARD, phase, 0, 0.0, 0.0, KEYBOARD_SECONDS, 0.0, after, 0, 0, 0, System.nanoTime(), -1))
            }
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
                if (testing) {
                    android.system.Os.setenv("VEX_UI_SNAPSHOTS", "$filesDir/snapshots", true)
                    TestHost.start(this@VexActivity, root, testArguments())
                    return true
                }
                attach()
                return false
            }
        })
    }

    override fun onStart() {
        super.onStart()
        PlatformViews.started()
    }

    override fun onResume() {
        super.onResume()
        PlatformViews.resumed()
        phase = 0
        // An activity shown again after a newer one took the window takes
        // it back.
        if (testing) return
        if (ready && !attached) attach() else report()
    }

    override fun onPause() {
        super.onPause()
        PlatformViews.paused()
        phase = 1
        report()
    }

    override fun onStop() {
        super.onStop()
        PlatformViews.stopped()
        phase = 2
        report()
    }

    @Deprecated("Deprecated in Java")
    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        @Suppress("DEPRECATION")
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        PlatformViews.permissionsAnswered(requestCode)
    }

    override fun onLowMemory() {
        super.onLowMemory()
        PlatformViews.lowMemory()
    }

    override fun onSaveInstanceState(outState: Bundle) {
        super.onSaveInstanceState(outState)
        PlatformViews.saveState(outState)
    }

    @Suppress("DEPRECATION")
    override fun onTrimMemory(level: Int) {
        super.onTrimMemory(level)
        if (level >= TRIM_MEMORY_RUNNING_LOW) UrlImages.trim()
    }

    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        val n = isNight(newConfig)
        if (n != night) {
            night = n
            barAppearance()
            Backend.configurationChanged(this)
        }
        report()
    }

    // An activity Android recreates still calls this after the new one took
    // the window, so only the owner detaches.
    override fun onDestroy() {
        backChanged(false)
        attachment.release(this)
        PlatformViews.destroyed(this)
        super.onDestroy()
    }

    // Pops the stack in front before API 33, when system back comes here;
    // with nothing to pop, the platform does its default.
    @Deprecated("Deprecated in Java")
    override fun onBackPressed() {
        if (attached && Navigation.back()) return
        @Suppress("DEPRECATION")
        super.onBackPressed()
    }

    // Registers the back callback while a stack on screen can pop, so system
    // back does the platform's default otherwise, as it does before API 33
    // through [onBackPressed].
    private fun backChanged(can: Boolean) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU || can == backRegistered) return
        val callback = (backCallback ?: OnBackInvokedCallback { Navigation.back() }.also { backCallback = it }) as OnBackInvokedCallback
        if (can) {
            onBackInvokedDispatcher.registerOnBackInvokedCallback(OnBackInvokedDispatcher.PRIORITY_DEFAULT, callback)
        } else {
            onBackInvokedDispatcher.unregisterOnBackInvokedCallback(callback)
        }
        backRegistered = can
    }

    // Attaches the backend to this activity's root, detaching the activity
    // that had it first; the core replays the tree it kept into the new
    // root, so the app's state carries on.
    private fun attach() {
        attachment.take(this)
        Backend.attachRoot(this, root)
        Navigation.onCanGoBack = { backChanged(it) }
        reported = null
        writeEnvironment()
        Backend.apply(Native.attach())
        // Once the first frame is on screen, when the thread has nothing
        // else to do.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            root.viewTreeObserver.registerFrameCommitCallback {
                Looper.myQueue().addIdleHandler {
                    warmPress(root)
                    warmGlyphs(root)
                    warmScrollBars(root)
                    false
                }
            }
        }
    }

    // Lays the window out behind the status and navigation bars, which are
    // left transparent, and behind display cutouts.
    @Suppress("DEPRECATION")
    private fun drawBehindBars() {
        val w = window
        w.statusBarColor = Color.TRANSPARENT
        w.navigationBarColor = Color.TRANSPARENT
        w.isStatusBarContrastEnforced = false
        w.isNavigationBarContrastEnforced = false
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) w.setDecorFitsSystemWindows(false)
        w.attributes = w.attributes.apply {
            layoutInDisplayCutoutMode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_ALWAYS
            } else {
                WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
            }
        }
        barAppearance()
    }

    // Draws the bars' icons dark in light mode and light in dark mode.
    @Suppress("DEPRECATION")
    private fun barAppearance() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            val light = WindowInsetsController.APPEARANCE_LIGHT_STATUS_BARS or WindowInsetsController.APPEARANCE_LIGHT_NAVIGATION_BARS
            // From the decor view, which this creates: before setContentView the
            // window's own controller has no decor and throws.
            window.decorView.windowInsetsController?.setSystemBarsAppearance(if (night) 0 else light, light)
        } else {
            var flags = View.SYSTEM_UI_FLAG_LAYOUT_STABLE or View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN or
                View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION
            if (!night) flags = flags or View.SYSTEM_UI_FLAG_LIGHT_STATUS_BAR or View.SYSTEM_UI_FLAG_LIGHT_NAVIGATION_BAR
            window.decorView.systemUiVisibility = flags
        }
    }

    // Reads the safe area (bars and cutouts) and the keyboard's overlap
    // from [insets]; before API 30 the system window insets hold the
    // keyboard and the stable ones don't.
    @Suppress("DEPRECATION")
    private fun readInsets(insets: WindowInsets) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            safe = insets.getInsets(WindowInsets.Type.systemBars() or WindowInsets.Type.displayCutout())
            ime = insets.getInsets(WindowInsets.Type.ime())
        } else {
            val cutout = insets.displayCutout
            val bars = insets.stableInsets
            safe = if (cutout == null) {
                bars
            } else {
                Insets.max(bars, Insets.of(cutout.safeInsetLeft, cutout.safeInsetTop, cutout.safeInsetRight, cutout.safeInsetBottom))
            }
            ime = Insets.of(0, 0, 0, insets.systemWindowInsets.bottom.coerceAtLeast(safe.bottom))
        }
    }

    private fun isNight(c: Configuration) =
        c.uiMode and Configuration.UI_MODE_NIGHT_MASK == Configuration.UI_MODE_NIGHT_YES

    // Returns the command line of the tests: the program's name, then the
    // filter and timeout the run passed as extras.
    private fun testArguments(): Array<String> {
        val args = arrayListOf("tests")
        intent.getStringExtra("vex.filter")?.let { args += listOf("-filter", it) }
        val timeout = intent.getIntExtra("vex.timeout", 0)
        if (timeout > 0) args += listOf("-timeout", "$timeout")
        return args.toTypedArray()
    }

    // Returns how far the keyboard overlaps the window above the safe area's
    // bottom, in dp.
    private fun keyboardHeight(): Double =
        (ime.bottom - safe.bottom).coerceAtLeast(0) / resources.displayMetrics.density.toDouble()

    // Returns the safe area in dp: top, left, bottom and right.
    internal fun safeArea(): DoubleArray {
        val d = resources.displayMetrics.density.toDouble()
        return doubleArrayOf(safe.top / d, safe.left / d, safe.bottom / d, safe.right / d)
    }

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
    internal fun writeEnvironment(): Boolean {
        val c = resources.configuration
        val metrics = resources.displayMetrics
        val d = metrics.density
        val locale = c.locales[0].toLanguageTag().toByteArray(Charsets.UTF_8)
        if (Native.scratch.capacity() < ENV_LOCALE + 4 + locale.size) Native.reserve(ENV_LOCALE + 4 + locale.size)
        val s = Native.scratch
        s.putDouble(0, width / d.toDouble())
        s.putDouble(8, height / d.toDouble())
        s.putDouble(16, d.toDouble())
        s.putDouble(24, safe.top / d.toDouble())
        s.putDouble(32, safe.left / d.toDouble())
        s.putDouble(40, safe.bottom / d.toDouble())
        s.putDouble(48, safe.right / d.toDouble())
        s.putDouble(56, if (testing) TestHost.keyboard else keyboardHeight())
        Navigation.windowWidth = width / d.toDouble()
        Navigation.windowHeight = height / d.toDouble()
        for (k in 0 until 4) Navigation.safe[k] = s.getDouble(24 + 8 * k)
        Navigation.keyboard = s.getDouble(56)
        s.putDouble(64, TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_SP, 16f, metrics) / (16.0 * d))
        s.put(72, (if (isNight(c)) 1 else 0).toByte())
        s.put(73, (if (highContrast()) 1 else 0).toByte())
        s.put(74, (if (c.layoutDirection == View.LAYOUT_DIRECTION_RTL) 1 else 0).toByte())
        s.put(75, phase.toByte())
        var flags = 0
        if (!ValueAnimator.areAnimatorsEnabled()) flags = flags or 1
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S && c.fontWeightAdjustment > 0) flags = flags or 2
        s.putInt(76, flags)
        for (k in textStyleSizes.indices) {
            s.putDouble(80 + 8 * k, TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_SP, textStyleSizes[k], metrics) / d.toDouble())
        }
        s.putInt(ENV_LOCALE, locale.size)
        for (k in locale.indices) s.put(ENV_LOCALE + 4 + k, locale[k])
        val bytes = ByteArray(ENV_LOCALE + 4 + locale.size)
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
