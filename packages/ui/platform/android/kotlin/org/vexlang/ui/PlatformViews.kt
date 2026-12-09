package org.vexlang.ui

import android.app.Activity
import android.content.Context
import android.graphics.Color
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.view.View
import java.io.ByteArrayOutputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder

// Makes and updates the native views of one kind of platform view. Values
// arrive as null for none, Boolean, Long, Double, String, an ARGB colour
// Int, ByteArray, List<Any?> and Map<String, Any?>. Every call is on the
// main thread.
interface PlatformViewFactory {
    // Returns a new view for [host], made with the creation properties
    // [creation].
    fun create(host: PlatformHost, creation: Map<String, Any?>): View

    // Sets the property [name] of [view]; null removes it.
    fun set(view: View, name: String, value: Any?)

    // Adds or replaces the item [key] of the collection [collection].
    fun setItem(view: View, collection: String, key: String, value: Any?) {}

    // Removes the item [key] of the collection [collection].
    fun removeItem(view: View, collection: String, key: String) {}

    // Releases what [view] holds, as it leaves the window for good.
    fun destroy(view: View) {}
}

// The activity's lifecycle as a platform view sees it, for views such as
// maps that must follow it.
interface PlatformLifecycle {
    fun onStart() {}

    fun onResume() {}

    fun onPause() {}

    fun onStop() {}

    fun onLowMemory() {}

    fun onSaveInstanceState(state: Bundle) {}
}

// What a platform view's factory is given with each view it makes: the way
// to send events, the window's settings and the activity's lifecycle.
class PlatformHost internal constructor(private val container: VexPlatform) {
    // The views' themed context.
    val context: Context get() = container.context

    // The activity that shows the view, when there is one.
    val activity: Activity? get() = PlatformViews.activity

    // Whether the window shows dark mode.
    val dark: Boolean get() = Backend.night

    // Whether the window lays out right to left.
    val rightToLeft: Boolean get() = container.layoutDirection == View.LAYOUT_DIRECTION_RTL

    // The user's text size, 1 for the platform's default.
    val textScale: Double get() = context.resources.configuration.fontScale.toDouble()

    // Sends the event [name] carrying [value], one of the values a property
    // takes, to the view's handler in Vex; dropped when no handler listens.
    fun emit(name: String, value: Any?) {
        if (!container.listening.contains(name)) return
        if (Backend.applying) {
            PlatformViews.main.post { emit(name, value) }
            return
        }
        val number = Backend.internNumber(name)
        if (number == 0 || Backend.view(container.vexId) !== container) return
        val bytes = PlatformValues.encode(value)
        val n = Native.putBytes(bytes)
        Backend.apply(Native.event(container.vexId, Event.PLATFORM, 0, 0, 0.0, 0.0, 0.0, 0.0, 0.0, 0, 0, number.toLong(), System.nanoTime(), n))
    }

    // Returns whether a handler in Vex listens for the event [name].
    fun isListening(name: String): Boolean = container.listening.contains(name)

    // Starts telling [observer] the activity's lifecycle, first calling
    // onStart and onResume as far as the activity has come.
    fun addLifecycleObserver(observer: PlatformLifecycle) {
        container.observers.add(observer)
        PlatformViews.observe(observer)
    }

    // Stops telling [observer] the activity's lifecycle.
    fun removeLifecycleObserver(observer: PlatformLifecycle) {
        container.observers.remove(observer)
        PlatformViews.unobserve(observer)
    }
}

// What a package with native Android code names in `register` of its
// `[native.android]` section: an object the app calls at launch, before it
// attaches, with the values of the package's own sections in the app's
// package.toml, by "section.key", the environment's where `env` names one.
interface PackageRegistrant {
    fun register(context: Context, settings: Map<String, String>)
}

// The factories packages register, and the activity's lifecycle passed on
// to their views.
object PlatformViews {
    private val factories = HashMap<String, PlatformViewFactory>()
    private val observers = ArrayList<PlatformLifecycle>()
    internal val main = Handler(Looper.getMainLooper())
    internal var activity: Activity? = null
        private set
    // How far the activity has come: 0 created, 1 started, 2 resumed.
    private var state = 0

    // Registers [factory] as the maker of the platform views of [kind],
    // `<package>.<view>`, replacing any before; called before the app
    // attaches.
    @JvmStatic
    fun register(kind: String, factory: PlatformViewFactory) {
        factories[kind] = factory
    }

    internal fun factory(kind: String): PlatformViewFactory? = factories[kind]

    internal fun observe(o: PlatformLifecycle) {
        observers.add(o)
        if (state >= 1) o.onStart()
        if (state >= 2) o.onResume()
    }

    internal fun unobserve(o: PlatformLifecycle) {
        observers.remove(o)
    }

    private fun each(f: (PlatformLifecycle) -> Unit) {
        for (o in observers.toTypedArray()) f(o)
    }

    internal fun created(a: Activity) {
        activity = a
        state = 0
    }

    internal fun started() {
        state = 1
        each { it.onStart() }
    }

    internal fun resumed() {
        state = 2
        each { it.onResume() }
    }

    internal fun paused() {
        state = 1
        each { it.onPause() }
    }

    internal fun stopped() {
        state = 0
        each { it.onStop() }
    }

    internal fun lowMemory() = each { it.onLowMemory() }

    internal fun saveState(out: Bundle) = each { it.onSaveInstanceState(out) }

    internal fun destroyed(a: Activity) {
        if (activity === a) activity = null
    }

    private val permissionCallbacks = HashMap<Int, () -> Unit>()
    private var nextRequest = 0x5600

    // Asks the user for the runtime [permissions] through the activity, and
    // calls [done] once they answered; false, calling nothing, without an
    // activity.
    @JvmStatic
    fun requestPermissions(permissions: Array<String>, done: () -> Unit): Boolean {
        val a = activity ?: return false
        val code = nextRequest++
        permissionCallbacks[code] = done
        a.requestPermissions(permissions, code)
        return true
    }

    internal fun permissionsAnswered(code: Int) {
        permissionCallbacks.remove(code)?.invoke()
    }

    // Calls the registrants of the app's native packages, which the Gradle
    // plugin generates as org.vexlang.ui.generated.VexPackages.
    internal fun registerPackages(context: Context) {
        val c = try {
            Class.forName("org.vexlang.ui.generated.VexPackages")
        } catch (_: ClassNotFoundException) {
            return
        }
        c.getMethod("register", Context::class.java).invoke(null, context)
    }
}

// The container of a platform view: the factory's view fills it, made once
// the creation properties are in.
internal class VexPlatform(context: Context, val kind: String) : VexContainer(context) {
    val factory = PlatformViews.factory(kind)
    val host = PlatformHost(this)
    var content: View? = null
    val creation = LinkedHashMap<String, Any?>()
    val props = LinkedHashMap<String, Any?>()
    val items = LinkedHashMap<String, LinkedHashMap<String, Any?>>()
    val listening = HashSet<String>()
    val observers = ArrayList<PlatformLifecycle>()

    // Has the factory make the view, with the creation properties.
    fun make() {
        val f = factory ?: return
        val v = f.create(host, HashMap(creation))
        content = v
        addView(v, Frame(0, 0, width, height))
    }

    fun set(name: String, value: Any?) {
        if (value == null) props.remove(name) else props[name] = value
        val v = content ?: return
        factory?.set(v, name, value)
    }

    fun setItem(collection: String, key: String, value: Any?) {
        items.getOrPut(collection) { LinkedHashMap() }[key] = value
        val v = content ?: return
        factory?.setItem(v, collection, key, value)
    }

    fun removeItem(collection: String, key: String) {
        val m = items[collection]
        m?.remove(key)
        if (m != null && m.isEmpty()) items.remove(collection)
        val v = content ?: return
        factory?.removeItem(v, collection, key)
    }

    fun destroy() {
        for (o in observers) PlatformViews.unobserve(o)
        observers.clear()
        val v = content ?: return
        factory?.destroy(v)
        removeView(v)
        content = null
    }

    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
        val w = MeasureSpec.getSize(widthMeasureSpec)
        val h = MeasureSpec.getSize(heightMeasureSpec)
        setMeasuredDimension(w, h)
        content?.measure(MeasureSpec.makeMeasureSpec(w, MeasureSpec.EXACTLY), MeasureSpec.makeMeasureSpec(h, MeasureSpec.EXACTLY))
    }

    override fun onLayout(changed: Boolean, l: Int, t: Int, r: Int, b: Int) {
        content?.layout(0, 0, r - l, b - t)
    }
}

// Platform values in their tagged encoding, read from patch records and
// written for events.
internal object PlatformValues {
    // Returns the value of the kind [value] whose payload starts at [at] in
    // [b], a patch buffer.
    fun read(b: ByteBuffer, value: Int, at: Int): Any? = when (value) {
        Value.NONE -> null
        Value.INT -> b.getLong(at)
        Value.FLOAT -> b.getDouble(at)
        Value.BOOL -> b.getLong(at) != 0L
        Value.STRING -> String(bytes(b, at + 4, b.getInt(at)), Charsets.UTF_8)
        Value.COLOR -> color(b, at)
        Value.BYTES -> bytes(b, at + 4, b.getInt(at))
        Value.LIST, Value.RECORD -> decode(ByteBuffer.wrap(bytes(b, at + 4, b.getInt(at))).order(ByteOrder.LITTLE_ENDIAN))
        else -> null
    }

    private fun bytes(b: ByteBuffer, at: Int, n: Int): ByteArray {
        val out = ByteArray(n)
        for (k in 0 until n) out[k] = b.get(at + k)
        return out
    }

    private fun color(b: ByteBuffer, at: Int): Int {
        val semantic = b.getInt(at + 16)
        val a = b.getFloat(at + 12)
        if (semantic != 0) {
            val c = Backend.semantic(semantic)
            return Color.argb((Color.alpha(c) * a).toInt().coerceIn(0, 255), Color.red(c), Color.green(c), Color.blue(c))
        }
        return Color.argb(unit(a), unit(b.getFloat(at)), unit(b.getFloat(at + 4)), unit(b.getFloat(at + 8)))
    }

    private fun unit(f: Float): Int = (f * 255f + 0.5f).toInt().coerceIn(0, 255)

    // Returns the one value [b] holds from its position.
    fun decode(b: ByteBuffer): Any? = when (val tag = b.get().toInt() and 0xff) {
        Value.NONE -> null
        Value.INT -> b.long
        Value.FLOAT -> b.double
        Value.BOOL -> b.get().toInt() != 0
        Value.STRING -> text(b)
        Value.COLOR -> {
            val r = b.float
            val g = b.float
            val bl = b.float
            val a = b.float
            b.int
            Color.argb(unit(a), unit(r), unit(g), unit(bl))
        }
        Value.BYTES -> ByteArray(b.int).also { b.get(it) }
        Value.LIST -> List(b.int) { decode(b) }
        Value.RECORD -> {
            val n = b.int
            val m = LinkedHashMap<String, Any?>()
            repeat(n) {
                val k = text(b)
                m[k] = decode(b)
            }
            m
        }
        else -> throw IllegalStateException("vxui android: platform value with tag $tag")
    }

    private fun text(b: ByteBuffer): String {
        val raw = ByteArray(b.int)
        b.get(raw)
        return String(raw, Charsets.UTF_8)
    }

    // Returns [value] in the tagged encoding.
    fun encode(value: Any?): ByteArray {
        val out = ByteArrayOutputStream()
        put(out, value)
        return out.toByteArray()
    }

    private fun put32(out: ByteArrayOutputStream, v: Int) {
        for (k in 0 until 4) out.write((v ushr (8 * k)) and 0xff)
    }

    private fun put64(out: ByteArrayOutputStream, v: Long) {
        for (k in 0 until 8) out.write(((v ushr (8 * k)) and 0xff).toInt())
    }

    private fun putText(out: ByteArrayOutputStream, s: String) {
        val raw = s.toByteArray(Charsets.UTF_8)
        put32(out, raw.size)
        out.write(raw)
    }

    private fun put(out: ByteArrayOutputStream, value: Any?) {
        when (value) {
            null -> out.write(Value.NONE)
            is Boolean -> {
                out.write(Value.BOOL)
                out.write(if (value) 1 else 0)
            }
            is Long -> {
                out.write(Value.INT)
                put64(out, value)
            }
            is Int -> {
                out.write(Value.COLOR)
                for (f in floatArrayOf(Color.red(value) / 255f, Color.green(value) / 255f, Color.blue(value) / 255f, Color.alpha(value) / 255f)) {
                    put32(out, java.lang.Float.floatToRawIntBits(f))
                }
                put32(out, 0)
            }
            is Number -> {
                out.write(Value.FLOAT)
                put64(out, java.lang.Double.doubleToRawLongBits(value.toDouble()))
            }
            is String -> {
                out.write(Value.STRING)
                putText(out, value)
            }
            is ByteArray -> {
                out.write(Value.BYTES)
                put32(out, value.size)
                out.write(value)
            }
            is List<*> -> {
                out.write(Value.LIST)
                put32(out, value.size)
                for (x in value) put(out, x)
            }
            is Map<*, *> -> {
                out.write(Value.RECORD)
                val keys = value.keys.map { it.toString() }.sorted()
                put32(out, keys.size)
                for (k in keys) {
                    putText(out, k)
                    put(out, value[k])
                }
            }
            else -> out.write(Value.NONE)
        }
    }

    // Returns [v] with no decimal point when it is whole, else in the fewest
    // digits that read back as [v].
    private fun number(v: Double): String {
        if (v == Math.floor(v) && Math.abs(v) < 1e15) return v.toLong().toString()
        for (digits in 1..17) {
            val s = String.format(java.util.Locale.ROOT, "%.${digits}g", v).let { trimG(it) }
            if (s.toDouble() == v) return s
        }
        return v.toString()
    }

    // Trims the zeros C's %g drops, which Java's keeps.
    private fun trimG(s: String): String {
        val e = s.indexOfFirst { it == 'e' || it == 'E' }
        val mantissa = if (e >= 0) s.substring(0, e) else s
        val exponent = if (e >= 0) s.substring(e) else ""
        val m = if (mantissa.contains('.')) mantissa.trimEnd('0').trimEnd('.') else mantissa
        return m + exponent
    }

    // Returns [value] in the printed form the headless backend gives it.
    fun printed(value: Any?): String = when (value) {
        null -> "none"
        is Boolean -> value.toString()
        is Long -> value.toString()
        is Int -> "rgba(${number(Color.red(value) / 255f.toDouble())},${number(Color.green(value) / 255f.toDouble())},${number(Color.blue(value) / 255f.toDouble())},${number(Color.alpha(value) / 255f.toDouble())})"
        is Number -> number(value.toDouble())
        is String -> "\"" + value.replace("\\", "\\\\").replace("\"", "\\\"").replace("\n", "\\n") + "\""
        is ByteArray -> "bytes(${value.size})"
        is List<*> -> value.joinToString(",", "[", "]") { printed(it) }
        is Map<*, *> -> value.keys.map { it.toString() }.sorted().joinToString(",", "{", "}") { "$it:${printed(value[it])}" }
        else -> "?"
    }
}

// The factory of `test.echo`, the platform view the view tests use: a plain
// view, whose properties and items the container keeps for the read-back.
internal object EchoFactory : PlatformViewFactory {
    override fun create(host: PlatformHost, creation: Map<String, Any?>): View = View(host.context)

    override fun set(view: View, name: String, value: Any?) {}
}
