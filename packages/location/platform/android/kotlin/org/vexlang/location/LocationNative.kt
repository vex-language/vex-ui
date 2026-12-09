package org.vexlang.location

import android.Manifest
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.location.Location
import android.location.LocationManager
import android.net.Uri
import android.os.Build
import android.os.CancellationSignal
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import org.vexlang.ui.PackageRegistrant
import org.vexlang.ui.PlatformViews

// Registers the location package at launch: it keeps the context the
// location calls use.
object Registrant : PackageRegistrant {
    override fun register(context: Context, settings: Map<String, String>) {
        LocationNative.context = context.applicationContext
        LocationNative.init()
    }
}

// The location calls the package's C makes, answered through its native
// callbacks, all on the main thread.
object LocationNative {
    internal var context: Context? = null
    private val main = Handler(Looper.getMainLooper())

    @JvmStatic external fun init()

    @JvmStatic external fun permissionResult(token: Long, status: Int)

    @JvmStatic external fun locationResult(
        token: Long, status: Int, latitude: Double, longitude: Double, radius: Double,
        altitude: Double, speed: Double, heading: Double, unix: Double, message: String,
    )

    private fun granted(permission: String): Boolean =
        context?.checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED

    // Returns the permission as the module numbers it: 0 not determined,
    // 1 denied, 3 while in use, 4 always. Android can't tell a permission
    // never asked from one denied without asking, so a denial the activity
    // would still show the prompt for counts as not determined.
    @JvmStatic
    fun permission(): Int {
        if (granted(Manifest.permission.ACCESS_FINE_LOCATION) || granted(Manifest.permission.ACCESS_COARSE_LOCATION)) {
            return if (granted(Manifest.permission.ACCESS_BACKGROUND_LOCATION)) 4 else 3
        }
        val a = PlatformViews.activity ?: return 0
        return if (asked && !a.shouldShowRequestPermissionRationale(Manifest.permission.ACCESS_FINE_LOCATION)) 1 else 0
    }

    private var asked = false

    @JvmStatic
    fun accuracy(): Int = if (granted(Manifest.permission.ACCESS_FINE_LOCATION)) 1 else 0

    @JvmStatic
    fun requestPermission(always: Boolean, token: Long) {
        val now = permission()
        if (now == 4 || (now == 3 && !always)) return permissionResult(token, now)
        val perms = if (now == 3) {
            arrayOf(Manifest.permission.ACCESS_BACKGROUND_LOCATION)
        } else {
            arrayOf(Manifest.permission.ACCESS_FINE_LOCATION, Manifest.permission.ACCESS_COARSE_LOCATION)
        }
        asked = true
        if (!PlatformViews.requestPermissions(perms) { permissionResult(token, permission()) }) permissionResult(token, permission())
    }

    @JvmStatic
    fun requestPrecise(token: Long) {
        if (accuracy() == 1) return permissionResult(token, 1)
        val perms = arrayOf(Manifest.permission.ACCESS_FINE_LOCATION, Manifest.permission.ACCESS_COARSE_LOCATION)
        if (!PlatformViews.requestPermissions(perms) { permissionResult(token, accuracy()) }) permissionResult(token, accuracy())
    }

    @JvmStatic
    fun current(precise: Boolean, timeout: Double, token: Long) {
        val c = context
        val manager = c?.getSystemService(LocationManager::class.java)
        if (manager == null || permission() < 3) return fail(token, 1, "")
        if (!manager.isLocationEnabled) return fail(token, 2, "")
        val provider = when {
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.S && manager.hasProvider(LocationManager.FUSED_PROVIDER) -> LocationManager.FUSED_PROVIDER
            precise && accuracy() == 1 && manager.isProviderEnabled(LocationManager.GPS_PROVIDER) -> LocationManager.GPS_PROVIDER
            else -> LocationManager.NETWORK_PROVIDER
        }
        var done = false
        val cancel = CancellationSignal()
        val timer = Runnable {
            if (!done) {
                done = true
                cancel.cancel()
                fail(token, 3, "")
            }
        }
        main.postDelayed(timer, (timeout * 1000).toLong())
        try {
            manager.getCurrentLocation(provider, cancel, c.mainExecutor) { l: Location? ->
                if (done) return@getCurrentLocation
                done = true
                main.removeCallbacks(timer)
                if (l == null) fail(token, 4, "no position from $provider") else deliver(token, l)
            }
        } catch (e: SecurityException) {
            done = true
            main.removeCallbacks(timer)
            fail(token, 1, "")
        } catch (e: IllegalArgumentException) {
            done = true
            main.removeCallbacks(timer)
            fail(token, 4, e.message ?: "no provider $provider")
        }
    }

    private fun deliver(token: Long, l: Location) {
        locationResult(
            token, 0, l.latitude, l.longitude, l.accuracy.toDouble(),
            if (l.hasAltitude()) l.altitude else Double.NaN,
            if (l.hasSpeed()) l.speed.toDouble() else Double.NaN,
            if (l.hasBearing()) l.bearing.toDouble() else Double.NaN,
            l.time / 1000.0, "",
        )
    }

    private fun fail(token: Long, status: Int, message: String) {
        locationResult(token, status, 0.0, 0.0, 0.0, Double.NaN, Double.NaN, Double.NaN, 0.0, message)
    }

    @JvmStatic
    fun openSettings() {
        val c = context ?: return
        val intent = Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.fromParts("package", c.packageName, null))
        c.startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    }
}
