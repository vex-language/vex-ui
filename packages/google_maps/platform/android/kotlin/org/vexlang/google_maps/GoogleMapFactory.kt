package org.vexlang.google_maps

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Color
import android.graphics.Point
import android.os.Bundle
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.widget.FrameLayout
import android.widget.TextView
import com.google.android.gms.common.ConnectionResult
import com.google.android.gms.common.GoogleApiAvailability
import com.google.android.gms.maps.CameraUpdate
import com.google.android.gms.maps.CameraUpdateFactory
import com.google.android.gms.maps.GoogleMap
import com.google.android.gms.maps.GoogleMapOptions
import com.google.android.gms.maps.MapView
import com.google.android.gms.maps.MapsInitializer
import com.google.android.gms.maps.model.BitmapDescriptor
import com.google.android.gms.maps.model.BitmapDescriptorFactory
import com.google.android.gms.maps.model.ButtCap
import com.google.android.gms.maps.model.CameraPosition
import com.google.android.gms.maps.model.Cap
import com.google.android.gms.maps.model.Circle
import com.google.android.gms.maps.model.CircleOptions
import com.google.android.gms.maps.model.Dash
import com.google.android.gms.maps.model.Dot
import com.google.android.gms.maps.model.Gap
import com.google.android.gms.maps.model.JointType
import com.google.android.gms.maps.model.LatLng
import com.google.android.gms.maps.model.LatLngBounds
import com.google.android.gms.maps.model.MapColorScheme
import com.google.android.gms.maps.model.MapStyleOptions
import com.google.android.gms.maps.model.Marker
import com.google.android.gms.maps.model.MarkerOptions
import com.google.android.gms.maps.model.PatternItem
import com.google.android.gms.maps.model.Polygon
import com.google.android.gms.maps.model.PolygonOptions
import com.google.android.gms.maps.model.Polyline
import com.google.android.gms.maps.model.PolylineOptions
import com.google.android.gms.maps.model.RoundCap
import com.google.android.gms.maps.model.SquareCap
import org.vexlang.ui.PackageRegistrant
import org.vexlang.ui.PlatformHost
import org.vexlang.ui.PlatformLifecycle
import org.vexlang.ui.PlatformViewFactory
import org.vexlang.ui.PlatformViews
import java.io.ByteArrayOutputStream

// Registers the google_maps.map platform view at launch, with the app's
// settings, among them the geocoding key.
object Registrant : PackageRegistrant {
    override fun register(context: Context, settings: Map<String, String>) {
        MapsNative.settings = settings
        MapsNative.context = context.applicationContext
        MapsNative.init()
        MapsInitializer.initialize(context, MapsInitializer.Renderer.LATEST) {}
        PlatformViews.register("google_maps.map", GoogleMapFactory)
    }
}

private fun number(v: Any?): Double = (v as? Number)?.toDouble() ?: 0.0

private fun flag(v: Any?): Boolean = v == true

private fun latLng(v: Any?): LatLng? {
    val l = v as? List<*> ?: return null
    return if (l.size == 2) LatLng(number(l[0]), number(l[1])) else null
}

private fun pair(p: LatLng): List<Double> = listOf(p.latitude, p.longitude)

private fun points(v: Any?): List<LatLng> = (v as? List<*>).orEmpty().mapNotNull { latLng(it) }

private fun color(v: Any?): Int = v as? Int ?: Color.BLACK

private fun cap(v: Any?): Cap = when (v) {
    "round" -> RoundCap()
    "square" -> SquareCap()
    else -> ButtCap()
}

// The view a GoogleMap shows: a MapView following the activity's
// lifecycle, and in debug builds a banner when the key is missing.
internal class GoogleMapView(context: Context, val host: PlatformHost, options: GoogleMapOptions) : FrameLayout(context), PlatformLifecycle {
    val mapView = MapView(context, options)
    var map: GoogleMap? = null
    // What arrived before the map was ready, applied once it is.
    private val waiting = ArrayList<(GoogleMap) -> Unit>()
    private var banner: TextView? = null
    val markers = HashMap<String, Marker>()
    val shapes = HashMap<String, HashMap<String, Any>>()
    private val icons = HashMap<String, BitmapDescriptor>()
    var styleError: String? = null
    private val density = context.resources.displayMetrics.density

    init {
        mapView.contentDescription = "google-map"
        addView(mapView, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT))
        mapView.onCreate(null)
        host.addLifecycleObserver(this)
        mapView.getMapAsync { m ->
            map = m
            listen(m)
            for (f in waiting) f(m)
            waiting.clear()
        }
    }

    fun whenReady(f: (GoogleMap) -> Unit) {
        val m = map
        if (m != null) f(m) else waiting.add(f)
    }

    override fun onStart() = mapView.onStart()

    override fun onResume() = mapView.onResume()

    override fun onPause() = mapView.onPause()

    override fun onStop() = mapView.onStop()

    override fun onLowMemory() = mapView.onLowMemory()

    override fun onSaveInstanceState(state: Bundle) = mapView.onSaveInstanceState(state)

    fun destroy() {
        host.removeLifecycleObserver(this)
        map?.clear()
        mapView.onPause()
        mapView.onStop()
        mapView.onDestroy()
    }

    fun showBanner(debug: Boolean) {
        if (!debug || !MapsNative.missingKey) {
            banner?.let { removeView(it) }
            banner = null
            return
        }
        if (banner != null) return
        val t = TextView(context)
        t.text = "Google Maps: no Android key. Set [google_maps] android-key or VEX_GOOGLE_MAPS_ANDROID_KEY."
        t.setTextColor(Color.WHITE)
        t.setTextSize(TypedValue.COMPLEX_UNIT_SP, 12f)
        t.setBackgroundColor(Color.argb(230, 191, 26, 26))
        t.gravity = Gravity.CENTER
        t.contentDescription = "google-maps-missing-key"
        val pad = (8 * density).toInt()
        t.setPadding(pad, pad, pad, pad)
        banner = t
        addView(t, LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT, Gravity.TOP))
    }

    private fun cameraValue(p: CameraPosition) = mapOf("target" to pair(p.target), "zoom" to p.zoom.toDouble(), "tilt" to p.tilt.toDouble(), "bearing" to p.bearing.toDouble())

    private fun listen(m: GoogleMap) {
        m.setOnCameraMoveStartedListener { reason ->
            val r = when (reason) {
                GoogleMap.OnCameraMoveStartedListener.REASON_GESTURE -> "gesture"
                GoogleMap.OnCameraMoveStartedListener.REASON_API_ANIMATION -> "animation"
                else -> "code"
            }
            host.emit("cameraMoveStart", mapOf("reason" to r))
        }
        m.setOnCameraMoveListener { if (host.isListening("cameraMove")) host.emit("cameraMove", cameraValue(m.cameraPosition)) }
        m.setOnCameraIdleListener { host.emit("camera", cameraValue(m.cameraPosition)) }
        m.setOnMapClickListener { host.emit("tap", pair(it)) }
        m.setOnMapLongClickListener { host.emit("longPress", pair(it)) }
        m.setOnMarkerClickListener { marker ->
            host.emit("markerTap", mapOf("id" to (marker.tag as? String ?: "")))
            false
        }
        m.setOnInfoWindowClickListener { host.emit("infoWindowTap", mapOf("id" to (it.tag as? String ?: ""))) }
        m.setOnMarkerDragListener(object : GoogleMap.OnMarkerDragListener {
            override fun onMarkerDragStart(marker: Marker) = drag(marker, "start")

            override fun onMarkerDrag(marker: Marker) = drag(marker, "drag")

            override fun onMarkerDragEnd(marker: Marker) = drag(marker, "end")
        })
        m.setOnPolylineClickListener { shapeTap(it.tag) }
        m.setOnPolygonClickListener { shapeTap(it.tag) }
        m.setOnCircleClickListener { shapeTap(it.tag) }
    }

    private fun drag(marker: Marker, phase: String) {
        host.emit("markerDrag", mapOf("id" to (marker.tag as? String ?: ""), "phase" to phase, "target" to pair(marker.position)))
    }

    private fun shapeTap(tag: Any?) {
        val t = tag as? List<*> ?: return
        host.emit("shapeTap", mapOf("collection" to t[0], "id" to t[1]))
    }

    fun move(m: GoogleMap, update: CameraUpdate, ms: Double) {
        when {
            ms == 0.0 -> m.moveCamera(update)
            ms > 0 -> m.animateCamera(update, ms.toInt(), null)
            else -> m.animateCamera(update)
        }
    }

    fun setCamera(m: GoogleMap, c: Map<*, *>) {
        val target = latLng(c["target"]) ?: return
        val now = m.cameraPosition
        val zoom = number(c["zoom"]).toFloat()
        val tilt = number(c["tilt"]).toFloat()
        val bearing = number(c["bearing"]).toFloat()
        // A value the map already shows, such as the one its own idle wrote,
        // moves nothing.
        if (Math.abs(now.target.latitude - target.latitude) < 1e-7 && Math.abs(now.target.longitude - target.longitude) < 1e-7 &&
            Math.abs(now.zoom - zoom) < 1e-4 && Math.abs(now.tilt - tilt) < 1e-4 && Math.abs(now.bearing - bearing) < 1e-4
        ) {
            return
        }
        move(m, CameraUpdateFactory.newCameraPosition(CameraPosition(target, zoom, tilt, bearing)), number(c["animation"]))
    }

    fun set(m: GoogleMap, name: String, v: Any?) {
        val s = m.uiSettings
        when (name) {
            "camera" -> (v as? Map<*, *>)?.let { setCamera(m, it) }
            "mapType" -> m.mapType = when (v) {
                "satellite" -> GoogleMap.MAP_TYPE_SATELLITE
                "hybrid" -> GoogleMap.MAP_TYPE_HYBRID
                "terrain" -> GoogleMap.MAP_TYPE_TERRAIN
                "none" -> GoogleMap.MAP_TYPE_NONE
                else -> GoogleMap.MAP_TYPE_NORMAL
            }
            "style" -> {
                val ok = m.setMapStyle((v as? String)?.let { MapStyleOptions(it) })
                styleError = if (ok || v == null) null else "the map style was rejected"
            }
            "colorScheme" -> m.mapColorScheme = when (v) {
                "light" -> MapColorScheme.LIGHT
                "dark" -> MapColorScheme.DARK
                else -> MapColorScheme.FOLLOW_SYSTEM
            }
            "gestures" -> (v as? Map<*, *>)?.let {
                s.isScrollGesturesEnabled = flag(it["scroll"])
                s.isZoomGesturesEnabled = flag(it["zoom"])
                s.isRotateGesturesEnabled = flag(it["rotate"])
                s.isTiltGesturesEnabled = flag(it["tilt"])
            }
            "controls" -> (v as? Map<*, *>)?.let {
                s.isCompassEnabled = flag(it["compass"])
                s.isMyLocationButtonEnabled = flag(it["myLocationButton"])
                s.isZoomControlsEnabled = flag(it["zoomButtons"])
                s.isMapToolbarEnabled = flag(it["toolbar"])
                s.isIndoorLevelPickerEnabled = flag(it["indoorPicker"])
            }
            "layers" -> (v as? Map<*, *>)?.let {
                m.isTrafficEnabled = flag(it["traffic"])
                m.isBuildingsEnabled = flag(it["buildings"])
                m.isIndoorEnabled = flag(it["indoor"])
            }
            "myLocation" -> try {
                m.isMyLocationEnabled = flag(v)
            } catch (_: SecurityException) {
                // Without permission there is no dot to show.
            }
            "padding" -> (v as? List<*>)?.takeIf { it.size == 4 }?.let {
                val rtl = host.rightToLeft
                val leading = (number(it[1]) * density).toInt()
                val trailing = (number(it[3]) * density).toInt()
                m.setPadding(if (rtl) trailing else leading, (number(it[0]) * density).toInt(), if (rtl) leading else trailing, (number(it[2]) * density).toInt())
            }
            "zoomRange" -> {
                val r = v as? List<*>
                if (r != null && r.size == 2) {
                    m.setMinZoomPreference(number(r[0]).toFloat())
                    m.setMaxZoomPreference(number(r[1]).toFloat())
                } else {
                    m.resetMinMaxZoomPreference()
                }
            }
            "bounds" -> {
                val b = v as? List<*>
                val sw = latLng(b?.getOrNull(0))
                val ne = latLng(b?.getOrNull(1))
                m.setLatLngBoundsForCameraTarget(if (sw != null && ne != null) LatLngBounds(sw, ne) else null)
            }
            "debug" -> showBanner(flag(v))
        }
    }

    private fun icon(i: Map<*, *>?): BitmapDescriptor? {
        val kind = i?.get("kind") as? String ?: return null
        val key = when (kind) {
            "hue" -> "hue:${number(i["hue"])}"
            "asset" -> "asset:${i["name"]}:${number(i["width"])}:${number(i["height"])}"
            "bytes" -> "bytes:${(i["data"] as? ByteArray)?.contentHashCode()}:${number(i["scale"])}"
            else -> return null
        }
        icons[key]?.let { return it }
        val d: BitmapDescriptor? = when (kind) {
            "hue" -> BitmapDescriptorFactory.defaultMarker((number(i["hue"]) % 360).toFloat())
            "asset" -> assetBitmap(i["name"] as? String ?: "", number(i["width"]), number(i["height"]))?.let { BitmapDescriptorFactory.fromBitmap(it) }
            else -> (i["data"] as? ByteArray)?.let { data ->
                BitmapFactory.decodeByteArray(data, 0, data.size)?.let { b ->
                    val scale = density / Math.max(number(i["scale"]), 1.0).toFloat()
                    BitmapDescriptorFactory.fromBitmap(Bitmap.createScaledBitmap(b, (b.width * scale).toInt().coerceAtLeast(1), (b.height * scale).toInt().coerceAtLeast(1), true))
                }
            }
        }
        if (d != null) icons[key] = d
        return d
    }

    // Returns the drawable package:ui bundles for the asset [name], at
    // [width] by [height] points when they aren't 0.
    private fun assetBitmap(name: String, width: Double, height: Double): Bitmap? {
        var h = -0x340d631b7bdddcdbL
        for (b in name.toByteArray(Charsets.UTF_8)) {
            h = h xor (b.toLong() and 0xff)
            h *= 0x100000001b3L
        }
        val res = "vx_" + java.lang.Long.toHexString(h).padStart(16, '0')
        val id = context.resources.getIdentifier(res, "drawable", context.packageName)
        if (id == 0) return null
        val b = BitmapFactory.decodeResource(context.resources, id) ?: return null
        if (width <= 0 || height <= 0) return b
        return Bitmap.createScaledBitmap(b, (width * density).toInt(), (height * density).toInt(), true)
    }

    fun setMarker(m: GoogleMap, key: String, v: Map<*, *>) {
        val position = latLng(v["position"]) ?: return
        val anchor = v["anchor"] as? List<*>
        val info = v["infoWindowAnchor"] as? List<*>
        var marker = markers[key]
        if (marker == null) {
            marker = m.addMarker(MarkerOptions().position(position).contentDescription("marker-$key")) ?: return
            marker.tag = key
            markers[key] = marker
        }
        marker.position = position
        marker.setIcon(icon(v["icon"] as? Map<*, *>) ?: BitmapDescriptorFactory.defaultMarker())
        marker.setAnchor(number(anchor?.getOrNull(0)).toFloat(), number(anchor?.getOrNull(1)).toFloat())
        marker.setInfoWindowAnchor(number(info?.getOrNull(0)).toFloat(), number(info?.getOrNull(1)).toFloat())
        marker.title = v["title"] as? String
        marker.snippet = v["snippet"] as? String
        marker.alpha = number(v["alpha"]).toFloat()
        marker.rotation = number(v["rotation"]).toFloat()
        marker.isFlat = flag(v["flat"])
        marker.isDraggable = flag(v["draggable"])
        marker.isVisible = flag(v["visible"])
        marker.zIndex = number(v["zIndex"]).toFloat()
    }

    fun setShape(m: GoogleMap, collection: String, key: String, v: Map<*, *>) {
        val shapes = shapes.getOrPut(collection) { HashMap() }
        shapes.remove(key)?.let { remove(it) }
        val tag = listOf(collection, key)
        val shape: Any? = when (collection) {
            "polylines" -> m.addPolyline(
                PolylineOptions().addAll(points(v["points"])).color(color(v["color"])).width(number(v["width"]).toFloat() * density)
                    .startCap(cap(v["startCap"])).endCap(cap(v["endCap"]))
                    .jointType(when (v["joint"]) { "bevel" -> JointType.BEVEL; "round" -> JointType.ROUND; else -> JointType.DEFAULT })
                    .pattern(pattern(v["pattern"])).geodesic(flag(v["geodesic"])).visible(flag(v["visible"]))
                    .zIndex(number(v["zIndex"]).toFloat()).clickable(flag(v["tappable"])),
            )
            "polygons" -> m.addPolygon(
                PolygonOptions().addAll(points(v["points"])).apply { for (h in (v["holes"] as? List<*>).orEmpty()) addHole(points(h)) }
                    .fillColor(color(v["fillColor"])).strokeColor(color(v["strokeColor"])).strokeWidth(number(v["strokeWidth"]).toFloat() * density)
                    .geodesic(flag(v["geodesic"])).visible(flag(v["visible"])).zIndex(number(v["zIndex"]).toFloat()).clickable(flag(v["tappable"])),
            )
            else -> latLng(v["center"])?.let { center ->
                m.addCircle(
                    CircleOptions().center(center).radius(number(v["radius"])).fillColor(color(v["fillColor"])).strokeColor(color(v["strokeColor"]))
                        .strokeWidth(number(v["strokeWidth"]).toFloat() * density).visible(flag(v["visible"])).zIndex(number(v["zIndex"]).toFloat())
                        .clickable(flag(v["tappable"])),
                )
            }
        }
        when (shape) {
            is Polyline -> shape.tag = tag
            is Polygon -> shape.tag = tag
            is Circle -> shape.tag = tag
        }
        if (shape != null) shapes[key] = shape
    }

    private fun pattern(v: Any?): List<PatternItem>? {
        val items = (v as? List<*>).orEmpty().mapNotNull { p ->
            val l = p as? List<*> ?: return@mapNotNull null
            when (l.getOrNull(0)) {
                "dash" -> Dash(number(l.getOrNull(1)).toFloat() * density)
                "gap" -> Gap(number(l.getOrNull(1)).toFloat() * density)
                "dot" -> Dot()
                else -> null
            }
        }
        return items.ifEmpty { null }
    }

    fun remove(shape: Any) {
        when (shape) {
            is Polyline -> shape.remove()
            is Polygon -> shape.remove()
            is Circle -> shape.remove()
        }
    }

    fun run(m: GoogleMap, key: String, c: Map<*, *>) {
        val ms = number(c["animation"])
        val p = m.projection
        var answer: Any? = null
        when (c["op"]) {
            "fit" -> {
                val b = c["bounds"] as? List<*>
                val sw = latLng(b?.getOrNull(0))
                val ne = latLng(b?.getOrNull(1))
                if (sw != null && ne != null) move(m, CameraUpdateFactory.newLatLngBounds(LatLngBounds(sw, ne), (number(c["padding"]) * density).toInt()), ms)
            }
            "zoomBy" -> {
                val f = c["focus"] as? List<*>
                val u = if (f != null) {
                    CameraUpdateFactory.zoomBy(number(c["amount"]).toFloat(), Point((number(f[0]) * density).toInt(), (number(f[1]) * density).toInt()))
                } else {
                    CameraUpdateFactory.zoomBy(number(c["amount"]).toFloat())
                }
                move(m, u, ms)
            }
            "scrollBy" -> {
                val o = c["offset"] as? List<*>
                move(m, CameraUpdateFactory.scrollBy(number(o?.getOrNull(0)).toFloat() * density, number(o?.getOrNull(1)).toFloat() * density), ms)
            }
            "visibleRegion" -> {
                val b = p.visibleRegion.latLngBounds
                answer = listOf(pair(b.southwest), pair(b.northeast))
            }
            "screenPoint" -> latLng(c["position"])?.let {
                val s = p.toScreenLocation(it)
                answer = listOf(s.x / density.toDouble(), s.y / density.toDouble())
            }
            "position" -> (c["point"] as? List<*>)?.let {
                answer = pair(p.fromScreenLocation(Point((number(it[0]) * density).toInt(), (number(it[1]) * density).toInt())))
            }
            "showInfoWindow" -> markers[c["id"]]?.showInfoWindow()
            "hideInfoWindow" -> markers[c["id"]]?.hideInfoWindow()
            "isInfoWindowShown" -> answer = markers[c["id"]]?.isInfoWindowShown == true
            "snapshot" -> {
                m.snapshot { b ->
                    val out = ByteArrayOutputStream()
                    b?.compress(Bitmap.CompressFormat.PNG, 100, out)
                    host.emit("reply", mapOf("id" to key, "value" to if (b != null) out.toByteArray() else null))
                }
                return
            }
            "styleError" -> answer = styleError
        }
        host.emit("reply", mapOf("id" to key, "value" to answer))
    }
}

// Makes the native views of GoogleMap.
internal object GoogleMapFactory : PlatformViewFactory {
    override fun create(host: PlatformHost, creation: Map<String, Any?>): View {
        val options = GoogleMapOptions()
        (creation["mapId"] as? String)?.let { options.mapId(it) }
        if (creation["liteMode"] == true) options.liteMode(true)
        return GoogleMapView(host.context, host, options)
    }

    override fun set(view: View, name: String, value: Any?) {
        val v = view as GoogleMapView
        v.whenReady { v.set(it, name, value) }
    }

    override fun setItem(view: View, collection: String, key: String, value: Any?) {
        val v = view as GoogleMapView
        val m = value as? Map<*, *> ?: return
        v.whenReady { map ->
            when (collection) {
                "markers" -> v.setMarker(map, key, m)
                "commands" -> v.run(map, key, m)
                else -> v.setShape(map, collection, key, m)
            }
        }
    }

    override fun removeItem(view: View, collection: String, key: String) {
        val v = view as GoogleMapView
        v.whenReady {
            when (collection) {
                "markers" -> v.markers.remove(key)?.remove()
                "commands" -> {}
                else -> v.shapes[collection]?.remove(key)?.let { s -> v.remove(s) }
            }
        }
    }

    override fun destroy(view: View) = (view as GoogleMapView).destroy()
}

// The calls the package's C makes: settings, Play services and HTTPS
// requests for the geocoder, answered through its native callback.
object MapsNative {
    internal var settings: Map<String, String> = emptyMap()
    internal var context: Context? = null

    internal val missingKey: Boolean get() = settings["google_maps.android-key"].isNullOrEmpty()

    @JvmStatic external fun init()

    @JvmStatic external fun fetched(token: Long, status: Int, body: String)

    @JvmStatic
    fun setting(name: String): String = settings[name] ?: ""

    @JvmStatic
    fun available(): Boolean {
        val c = context ?: return false
        return GoogleApiAvailability.getInstance().isGooglePlayServicesAvailable(c) == ConnectionResult.SUCCESS
    }

    @JvmStatic
    fun fetch(url: String, token: Long) {
        Thread {
            var status = 0
            val body = try {
                val conn = java.net.URL(url).openConnection() as java.net.HttpURLConnection
                conn.connectTimeout = 15000
                conn.readTimeout = 15000
                status = conn.responseCode
                val stream = if (status in 200..299) conn.inputStream else conn.errorStream
                stream?.bufferedReader()?.use { it.readText() } ?: ""
            } catch (e: java.io.IOException) {
                status = 0
                e.message ?: "the request failed"
            }
            android.os.Handler(android.os.Looper.getMainLooper()).post { fetched(token, status, body) }
        }.start()
    }
}
