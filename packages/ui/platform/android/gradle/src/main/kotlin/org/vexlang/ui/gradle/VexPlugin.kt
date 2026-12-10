package org.vexlang.ui.gradle

import com.android.build.api.dsl.ApplicationExtension
import com.android.build.api.variant.ApplicationAndroidComponentsExtension
import org.gradle.api.DefaultTask
import org.gradle.api.GradleException
import org.gradle.api.Plugin
import org.gradle.api.Project
import org.gradle.api.file.ConfigurableFileCollection
import org.gradle.api.file.DirectoryProperty
import org.gradle.api.file.RegularFileProperty
import org.gradle.api.provider.ListProperty
import org.gradle.api.provider.Property
import org.gradle.api.tasks.Input
import org.gradle.api.tasks.InputFile
import org.gradle.api.tasks.InputFiles
import org.gradle.api.tasks.Internal
import org.gradle.api.tasks.OutputDirectory
import org.gradle.api.tasks.PathSensitive
import org.gradle.api.tasks.PathSensitivity
import org.gradle.api.tasks.TaskAction
import org.gradle.process.ExecOperations
import java.io.File
import java.util.Properties
import javax.inject.Inject

// The version and API levels of the app, which vex writes into
// android/vex.properties from package.toml and package:ui.
class VexExtension internal constructor(properties: Properties, file: File) {
    // The version name, such as 1.0.0 from version 1.0.0+1.
    val versionName: String = properties.required("version.name", file)

    // The version code, such as 1 from version 1.0.0+1.
    val versionCode: Int = properties.number("version.code", file)

    // The oldest API level the app runs on.
    val minSdkVersion: Int = properties.number("sdk.min", file)

    // The API level the app targets.
    val targetSdkVersion: Int = properties.number("sdk.target", file)

    // The API level the app compiles against.
    val compileSdkVersion: Int = properties.number("sdk.compile", file)

    internal val sdk = File(properties.required("vex.sdk", file))
    internal val ui = File(properties.required("vex.ui", file))
    internal val ndkVersion: String? = properties.getProperty("ndk.version")?.takeIf { it.isNotBlank() }

    // A folder of libapp.so for each ABI built already, such as a test
    // library, which the build packages in place of building the app's.
    internal val libs: String? = properties.getProperty("vex.libs")?.takeIf { it.isNotBlank() }
}

private fun Properties.required(key: String, file: File): String =
    getProperty(key)?.takeIf { it.isNotBlank() } ?: throw GradleException("$key isn't set in $file: run vex build --config-only again")

private fun Properties.number(key: String, file: File): Int =
    required(key, file).toIntOrNull() ?: throw GradleException("$key in $file isn't a number: run vex build --config-only again")

// The Android ABIs the plugin builds.
private val targets = listOf("arm64-v8a", "armeabi-v7a", "x86_64")

// Builds an app's Vex code into libapp.so for each ABI, adds package:ui's
// Kotlin host to the app, and offers the app's version and API levels as
// the `vex` extension.
class VexPlugin : Plugin<Project> {
    override fun apply(project: Project) {
        val file = File(project.rootDir, "vex.properties")
        if (!file.exists()) throw GradleException("android/vex.properties is missing: run vex build --config-only once")
        val properties = Properties()
        file.inputStream().use { properties.load(it) }
        val vex = VexExtension(properties, file)
        project.extensions.add(VexExtension::class.java, "vex", vex)

        project.pluginManager.withPlugin("com.android.application") {
            val android = project.extensions.getByType(ApplicationExtension::class.java)
            vex.ndkVersion?.let { android.ndkVersion = it }
            val rules = File(vex.ui, "platform/android/proguard-rules.pro")
            android.buildTypes.configureEach { proguardFile(rules) }

            val app = project.rootDir.parentFile
            val injected = (project.findProperty("android.injected.build.abi") as String?)
                ?.split(',')?.map { it.trim() }?.filter { it in targets }.orEmpty()
            val abis = injected.ifEmpty { targets }
            val host = File(vex.ui, "platform/android/kotlin").path

            val components = project.extensions.getByType(ApplicationAndroidComponentsExtension::class.java)
            components.onVariants { variant ->
                val minSdk = variant.minSdk.apiLevel
                if (minSdk < vex.minSdkVersion) {
                    throw GradleException("minSdk $minSdk is below ${vex.minSdkVersion}, the lowest API level package:ui supports")
                }
                val name = variant.name.replaceFirstChar { it.uppercase() }
                val task = project.tasks.register("vexBuild$name", VexBuildTask::class.java) {
                    description = "Builds the app's Vex code for the ${variant.name} variant."
                    this.vex.set(File(vex.sdk, "bin/vex").path)
                    this.app.set(app.path)
                    this.abis.set(abis)
                    this.minSdk.set(minSdk)
                    buildType.set(variant.buildType ?: "release")
                    prebuilt.set(vex.libs ?: "")
                }
                variant.sources.jniLibs?.addGeneratedSourceDirectory(task, VexBuildTask::outputDir)
                variant.sources.res?.let { res ->
                    val keep = project.tasks.register("vexKeep$name", VexKeepTask::class.java) {
                        description = "Lists the app's drawables for the resource shrinker of the ${variant.name} variant to keep."
                        resources.from(res.static)
                    }
                    res.addGeneratedSourceDirectory(keep, VexKeepTask::outputDir)
                    val icons = project.tasks.register("vexIcons$name", VexIconsTask::class.java) {
                        description = "Writes the drawables of the shared icon set for the ${variant.name} variant."
                        symbols.set(File(vex.ui, "platform/android/icons/symbols.txt"))
                    }
                    res.addGeneratedSourceDirectory(icons, VexIconsTask::outputDir)
                    val assets = project.tasks.register("vexAssets$name", VexAssetsTask::class.java) {
                        description = "Writes the drawables of the app's assets/images for the ${variant.name} variant."
                        images.from(File(app, "assets/images"))
                        manifest.set(File(app, "package.toml"))
                        this.vex.set(File(vex.sdk, "bin/vex").path)
                        this.app.set(app.path)
                    }
                    res.addGeneratedSourceDirectory(assets, VexAssetsTask::outputDir)
                    val settings = project.tasks.register("vexApp$name", VexAppTask::class.java) {
                        description = "Writes the [app] settings the framework reads at run time for the ${variant.name} variant."
                        manifest.set(File(app, "package.toml"))
                    }
                    res.addGeneratedSourceDirectory(settings, VexAppTask::outputDir)
                }
                (variant.sources.kotlin ?: variant.sources.java)?.addStaticSourceDirectory(host)
            }
        }
    }
}

// Builds libapp.so for each ABI with one vex build, which decides what is
// out of date and rewrites only the libraries that changed, so the task
// always runs.
abstract class VexBuildTask @Inject constructor(private val exec: ExecOperations) : DefaultTask() {
    @get:Input
    abstract val vex: Property<String>

    @get:Input
    abstract val app: Property<String>

    @get:Input
    abstract val abis: ListProperty<String>

    @get:Input
    abstract val minSdk: Property<Int>

    // The variant's build type; a name containing "debug" is a debug build.
    @get:Input
    abstract val buildType: Property<String>

    // The folder of libraries built already, or "" to build them.
    @get:Input
    abstract val prebuilt: Property<String>

    @get:OutputDirectory
    abstract val outputDir: DirectoryProperty

    init {
        outputs.upToDateWhen { false }
    }

    @TaskAction
    fun build() {
        val out = outputDir.get().asFile
        if (prebuilt.get().isEmpty()) {
            exec.exec {
                executable = vex.get()
                args(
                    "build", "--gradle", app.get(),
                    "-o", out.path,
                    "--abis", abis.get().joinToString(","),
                    "--min-os", minSdk.get().toString(),
                    "--build-type", buildType.get(),
                    "--lib-name", "app",
                )
            }
            return
        }
        for (abi in abis.get()) {
            val built = File(prebuilt.get(), "$abi/libapp.so")
            if (!built.exists()) throw GradleException("$built is missing")
            val dest = File(out, "$abi/libapp.so")
            if (!dest.exists() || !dest.readBytes().contentEquals(built.readBytes())) {
                dest.parentFile.mkdirs()
                built.copyTo(dest, overwrite = true)
            }
        }
        out.listFiles()?.filter { it.isDirectory && it.name !in abis.get() }?.forEach { it.deleteRecursively() }
    }
}

// Writes a resource keep file naming every drawable in the app's own
// resource folders. The backend finds an image's drawable by name, from
// the Vex code, which the resource shrinker can't see.
abstract class VexKeepTask : DefaultTask() {
    @get:InputFiles
    @get:PathSensitive(PathSensitivity.RELATIVE)
    abstract val resources: ConfigurableFileCollection

    @get:OutputDirectory
    abstract val outputDir: DirectoryProperty

    @TaskAction
    fun write() {
        val names = sortedSetOf<String>()
        for (dir in resources.files) {
            val folders = dir.listFiles { f -> f.isDirectory && (f.name == "drawable" || f.name.startsWith("drawable-")) }
            for (folder in folders.orEmpty()) {
                folder.listFiles { f -> f.isFile && !f.name.startsWith(".") }?.forEach { names += it.name.substringBefore('.') }
            }
        }
        val out = outputDir.get().asFile
        out.listFiles()?.forEach { it.deleteRecursively() }
        if (names.isEmpty()) return
        val keep = names.joinToString(",") { "@drawable/$it" }
        File(out, "raw").mkdirs()
        File(out, "raw/vex_keep.xml").writeText(
            """
            |<?xml version="1.0" encoding="utf-8"?>
            |<resources xmlns:tools="http://schemas.android.com/tools" tools:keep="$keep" />
            |""".trimMargin(),
        )
    }
}

// Writes the keys of package.toml's [app] table the framework reads at run
// time as string resources, vx_ and the key with underscores, and a keep
// file for the resource shrinker, since the backend finds them by name.
abstract class VexAppTask : DefaultTask() {
    @get:InputFile
    @get:PathSensitive(PathSensitivity.NONE)
    abstract val manifest: RegularFileProperty

    @get:OutputDirectory
    abstract val outputDir: DirectoryProperty

    @TaskAction
    fun write() {
        val out = outputDir.get().asFile
        out.listFiles()?.forEach { it.deleteRecursively() }
        val settings = appSettings(manifest.get().asFile.readLines())
        if (settings.isEmpty()) return
        val names = settings.keys.sorted().map { "vx_" + it.replace('-', '_') }
        File(out, "values").mkdirs()
        val items = settings.toSortedMap().entries.joinToString("\n") { (k, v) ->
            "    <string name=\"vx_${k.replace('-', '_')}\" translatable=\"false\">${xmlText(v)}</string>"
        }
        File(out, "values/vx_app.xml").writeText("<?xml version=\"1.0\" encoding=\"utf-8\"?>\n<resources>\n$items\n</resources>\n")
        File(out, "raw").mkdirs()
        File(out, "raw/vex_app_keep.xml").writeText(
            """
            |<?xml version="1.0" encoding="utf-8"?>
            |<resources xmlns:tools="http://schemas.android.com/tools" tools:keep="${names.joinToString(",") { "@string/$it" }}" />
            |""".trimMargin(),
        )
    }
}

// The keys of the [app] table the framework reads at run time.
private val runtimeKeys = setOf("status-bar-style", "navigation-bar-style")

// Returns the string values of [runtimeKeys] that the [app] table of the
// package.toml [lines] sets; vex has already checked the file's syntax.
internal fun appSettings(lines: List<String>): Map<String, String> {
    val out = HashMap<String, String>()
    var inApp = false
    for (raw in lines) {
        val line = raw.trim()
        if (line.startsWith("[")) {
            inApp = line == "[app]"
            continue
        }
        val eq = line.indexOf('=')
        if (!inApp || eq < 0) continue
        val key = line.substring(0, eq).trim().replace("\"", "")
        val value = line.substring(eq + 1).substringBefore(" #").trim()
        if (key in runtimeKeys && value.length >= 2 && value.startsWith("\"") && value.endsWith("\"")) {
            out[key] = value.substring(1, value.length - 1)
        }
    }
    return out
}

// Writes a vector drawable, vxi_<name>, for each icon of the shared set
// from its path data, and a keep file for the resource shrinker, since the
// backend finds them by name. Icons that point along the reading direction
// are mirrored in right-to-left layouts.
abstract class VexIconsTask : DefaultTask() {
    @get:InputFile
    @get:PathSensitive(PathSensitivity.NONE)
    abstract val symbols: RegularFileProperty

    @get:OutputDirectory
    abstract val outputDir: DirectoryProperty

    @TaskAction
    fun write() {
        val out = File(outputDir.get().asFile, "drawable")
        out.parentFile.listFiles()?.forEach { it.deleteRecursively() }
        out.mkdirs()
        val mirrored = setOf("arrow_back", "arrow_forward", "chevron_left", "chevron_right", "send", "send_fill")
        for (line in symbols.get().asFile.readLines()) {
            if (line.isBlank() || line.startsWith("#")) continue
            val name = line.substringBefore(' ')
            val path = line.substringAfter(' ').trim()
            File(out, "vxi_$name.xml").writeText(
                """
                |<?xml version="1.0" encoding="utf-8"?>
                |<vector xmlns:android="http://schemas.android.com/apk/res/android"
                |    android:width="24dp" android:height="24dp"
                |    android:viewportWidth="960" android:viewportHeight="960"
                |    android:autoMirrored="${name in mirrored}">
                |    <group android:translateY="960">
                |        <path android:fillColor="#FF000000" android:pathData="$path" />
                |    </group>
                |</vector>
                |""".trimMargin(),
            )
        }
        File(out.parentFile, "raw").mkdirs()
        File(out.parentFile, "raw/vex_icons_keep.xml").writeText(
            """
            |<?xml version="1.0" encoding="utf-8"?>
            |<resources xmlns:tools="http://schemas.android.com/tools" tools:keep="@drawable/vxi_*" />
            |""".trimMargin(),
        )
    }
}

// The density folder of each scale suffix of an image asset.
private val densities = mapOf("" to "drawable-mdpi", "@1x" to "drawable-mdpi", "@2x" to "drawable-xhdpi", "@3x" to "drawable-xxhdpi")

// The file types Android decodes as drawables.
private val drawableTypes = setOf("png", "jpg", "jpeg", "webp", "gif")

// Returns the resource name of the asset [name]: vx_ and the FNV-1a hash
// of its UTF-8 bytes in hex, as the backend computes it.
internal fun assetResourceName(name: String): String {
    var h = -0x340d631b7bdddcdbL
    for (b in name.toByteArray(Charsets.UTF_8)) {
        h = h xor (b.toLong() and 0xff)
        h *= 0x100000001b3L
    }
    return "vx_" + java.lang.Long.toHexString(h).padStart(16, '0')
}

// Writes a drawable for each density of each image under the app's
// assets/images, named by [assetResourceName] of its asset name, the
// names bundled as templates by package.toml's [assets] table, and a keep
// file for the resource shrinker, since the backend finds them by name.
abstract class VexAssetsTask @Inject constructor(private val exec: ExecOperations) : DefaultTask() {
    @get:InputFiles
    @get:PathSensitive(PathSensitivity.RELATIVE)
    abstract val images: ConfigurableFileCollection

    @get:InputFile
    @get:PathSensitive(PathSensitivity.NONE)
    abstract val manifest: RegularFileProperty

    @get:Internal
    abstract val vex: Property<String>

    @get:Internal
    abstract val app: Property<String>

    @get:OutputDirectory
    abstract val outputDir: DirectoryProperty

    @TaskAction
    fun write() {
        val out = outputDir.get().asFile
        out.listFiles()?.forEach { it.deleteRecursively() }
        val seen = HashMap<String, File>()
        var count = 0
        for (root in images.files.filter { it.isDirectory }) {
            for (f in root.walkTopDown().filter { it.isFile && !it.name.startsWith(".") }.sortedBy { it.path }) {
                val ext = f.extension.lowercase()
                val rel = f.relativeTo(root).invariantSeparatorsPath.substringBeforeLast('.')
                val suffix = Regex("@[123]x$").find(rel)?.value ?: ""
                val name = rel.removeSuffix(suffix)
                if (ext !in drawableTypes) {
                    logger.warn("vex: assets/images/${f.relativeTo(root).invariantSeparatorsPath} isn't bundled on Android: it takes PNG, JPEG, WebP and GIF images")
                    continue
                }
                val key = "$name$suffix".let { if (suffix == "@1x") name else it }
                seen[key]?.let { throw GradleException("assets/images has two images named $name at one density: ${it.name} and ${f.name}") }
                seen[key] = f
                val dir = File(out, densities.getValue(suffix))
                dir.mkdirs()
                f.copyTo(File(dir, "${assetResourceName(name)}.$ext"), overwrite = true)
                count++
            }
        }
        val templates = templateNames()
        if (count == 0 && templates.isEmpty()) return
        File(out, "raw").mkdirs()
        File(out, "raw/vex_assets_keep.xml").writeText(
            """
            |<?xml version="1.0" encoding="utf-8"?>
            |<resources xmlns:tools="http://schemas.android.com/tools" tools:keep="@drawable/vx_*,@array/vx_template_assets" />
            |""".trimMargin(),
        )
        if (templates.isEmpty()) return
        File(out, "values").mkdirs()
        val items = templates.sorted().joinToString("\n") { "        <item>${xmlText(it)}</item>" }
        File(out, "values/vx_assets.xml").writeText(
            """
            |<?xml version="1.0" encoding="utf-8"?>
            |<resources>
            |    <string-array name="vx_template_assets" translatable="false">
            |$items
            |    </string-array>
            |</resources>
            |""".trimMargin(),
        )
    }

    // Returns the image names package.toml's [assets] table bundles as
    // templates, read from vex's app info, which checks the table.
    private fun templateNames(): Set<String> {
        val toml = manifest.get().asFile
        if (!toml.isFile || toml.readLines().none { it.trim() == "[assets]" }) return emptySet()
        val output = java.io.ByteArrayOutputStream()
        exec.exec {
            executable = vex.get()
            args("build", "--print-app-info", "--json", app.get())
            standardOutput = output
        }
        val info = Json(output.toString(Charsets.UTF_8)).value() as? Map<*, *> ?: return emptySet()
        val values = ((info["sections"] as? Map<*, *>)?.get("assets") as? Map<*, *>)?.get("values") as? Map<*, *> ?: return emptySet()
        return values.entries.filter { (k, v) -> (k as String).startsWith("images/") && (v as? Map<*, *>)?.get("template") == true }
            .map { (k, _) -> (k as String).removePrefix("images/") }.toSet()
    }
}

private fun xmlText(s: String) = s.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;").replace("'", "\\'").replace("\"", "\\\"")

// A reader of the JSON vex prints: objects as maps, arrays as lists,
// strings, numbers as doubles, booleans and null.
private class Json(private val s: String) {
    private var i = 0

    fun value(): Any? {
        space()
        return when (val c = s[i]) {
            '{' -> {
                i++
                val m = LinkedHashMap<String, Any?>()
                space()
                if (s[i] == '}') i++ else while (true) {
                    space()
                    val k = string()
                    space()
                    i++ // ':'
                    m[k] = value()
                    space()
                    if (s[i++] == '}') break
                }
                m
            }
            '[' -> {
                i++
                val l = ArrayList<Any?>()
                space()
                if (s[i] == ']') i++ else while (true) {
                    l += value()
                    space()
                    if (s[i++] == ']') break
                }
                l
            }
            '"' -> string()
            't' -> { i += 4; true }
            'f' -> { i += 5; false }
            'n' -> { i += 4; null }
            else -> {
                val start = i
                while (i < s.length && (s[i].isDigit() || s[i] in "+-.eE")) i++
                if (start == i) throw GradleException("unexpected '$c' in vex's app info")
                s.substring(start, i).toDouble()
            }
        }
    }

    private fun space() {
        while (i < s.length && s[i].isWhitespace()) i++
    }

    private fun string(): String {
        val b = StringBuilder()
        i++
        while (s[i] != '"') {
            if (s[i] == '\\') {
                i++
                when (val e = s[i]) {
                    'n' -> b.append('\n')
                    't' -> b.append('\t')
                    'r' -> b.append('\r')
                    'b' -> b.append('\b')
                    'f' -> b.append('\u000c')
                    'u' -> {
                        b.append(s.substring(i + 1, i + 5).toInt(16).toChar())
                        i += 4
                    }
                    else -> b.append(e)
                }
            } else {
                b.append(s[i])
            }
            i++
        }
        i++
        return b.toString()
    }
}
