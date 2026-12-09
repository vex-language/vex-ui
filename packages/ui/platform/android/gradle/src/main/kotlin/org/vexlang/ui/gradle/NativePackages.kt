package org.vexlang.ui.gradle

import com.android.build.api.dsl.ApplicationExtension
import com.android.build.api.variant.ApplicationVariant
import org.gradle.api.GradleException
import org.gradle.api.Project
import java.io.File

// A package of the app's build with a [native.android] section, as
// `vex build --print-app-info --json` lists it.
internal class NativePackage(
    val name: String,
    val folder: File,
    val owns: List<String>,
    val android: Map<*, *>,
) {
    fun strings(key: String): List<String> = (android[key] as? List<*>).orEmpty().mapNotNull { it as? String }

    val manifest: Map<*, *> get() = android["manifest"] as? Map<*, *> ?: emptyMap<String, Any>()
}

// The native code of the app's packages: Kotlin sources, Maven libraries
// with strict versions, keep rules, manifest entries and placeholders, and
// the registrant VexActivity calls at launch.
internal class NativePackages(private val info: Map<*, *>, val packages: List<NativePackage>) {
    companion object {
        // Reads the packages from the app info of the app in [app].
        fun read(project: Project, vex: String, app: File): NativePackages {
            val out = project.providers.exec {
                commandLine(vex, "build", "--print-app-info", "--json", app.path)
            }.standardOutput.asText.get()
            val info = Json(out).value() as? Map<*, *> ?: throw GradleException("vex build --print-app-info printed no object")
            val packages = (info["packages"] as? List<*>).orEmpty().mapNotNull { p ->
                val m = p as? Map<*, *> ?: return@mapNotNull null
                val android = (m["native"] as? Map<*, *>)?.get("android") as? Map<*, *> ?: return@mapNotNull null
                NativePackage(
                    m["name"] as? String ?: "",
                    File(m["folder"] as? String ?: ""),
                    (m["owns"] as? List<*>).orEmpty().mapNotNull { it as? String },
                    android,
                )
            }
            return NativePackages(info, packages)
        }
    }

    // Returns the app's value of [ref], `section.key`, or null.
    private fun sectionValue(ref: String): String? {
        val dot = ref.indexOf('.')
        if (dot <= 0) return null
        val section = (info["sections"] as? Map<*, *>)?.get(ref.substring(0, dot)) as? Map<*, *> ?: return null
        val v = (section["values"] as? Map<*, *>)?.get(ref.substring(dot + 1)) ?: return null
        return if (v is Double && v == Math.floor(v)) v.toLong().toString() else v.toString()
    }

    // Returns the settings of [p]: the app's values of the sections it
    // owns, by `section.key`, each replaced by the environment variable its
    // `env` maps onto it when that is set.
    fun settings(p: NativePackage, getenv: (String) -> String? = System::getenv): Map<String, String> {
        val out = LinkedHashMap<String, String>()
        val sections = info["sections"] as? Map<*, *> ?: emptyMap<String, Any>()
        for (section in p.owns) {
            val values = (sections[section] as? Map<*, *>)?.get("values") as? Map<*, *> ?: continue
            for (key in values.keys) sectionValue("$section.$key")?.let { out["$section.$key"] = it }
        }
        for ((name, ref) in (p.android["env"] as? Map<*, *>).orEmpty()) {
            val v = getenv(name as String)
            if (!v.isNullOrEmpty()) out[ref as String] = v
        }
        return out
    }

    // Returns the value of the placeholder source [source], `section.key`
    // or `$VARIABLE`, or null when unset.
    fun placeholder(source: String, settings: Map<String, String>, getenv: (String) -> String? = System::getenv): String? =
        if (source.startsWith("$")) getenv(source.substring(1))?.takeIf { it.isNotEmpty() } else settings[source]

    // Adds the packages' libraries, keep rules and placeholders to the
    // app's configuration.
    fun configure(project: Project, android: ApplicationExtension) {
        var locked = false
        for (p in packages) {
            for (d in (p.android["dependencies"] as? List<*>).orEmpty()) {
                val m = d as? Map<*, *> ?: continue
                val coordinate = m["coordinate"] as? String ?: continue
                val version = m["version"] as? String ?: continue
                project.dependencies.add("implementation", coordinate)
                project.dependencies.constraints.add("implementation", coordinate) { version { strictly(version) } }
                locked = true
            }
            for (rule in p.strings("proguard")) {
                val file = File(p.folder, rule)
                android.buildTypes.configureEach { proguardFile(file) }
            }
            val s = settings(p)
            for ((name, source) in (p.android["placeholders"] as? Map<*, *>).orEmpty()) {
                val value = placeholder(source as String, s)
                if (value == null) {
                    project.logger.warn("vex: the ${p.name} package's placeholder $name has no value: " + hint(source))
                }
                android.defaultConfig.manifestPlaceholders[name as String] = value ?: ""
            }
        }
        if (locked) project.dependencyLocking { lockAllConfigurations() }
    }

    private fun hint(source: String) =
        if (source.startsWith("$")) "set the environment variable ${source.substring(1)}" else "set $source in the app's package.toml"

    // Adds the packages' Kotlin sources, manifests and registrant to
    // [variant], writing the generated files under [out].
    fun addTo(variant: ApplicationVariant, out: File) {
        val kotlin = variant.sources.kotlin ?: variant.sources.java
        for (p in packages) {
            for (pattern in p.strings("sources")) kotlin?.addStaticSourceDirectory(sourceRoot(p.folder, pattern).path)
            manifest(p, File(out, "manifests/${p.name}/AndroidManifest.xml"))?.let { variant.sources.manifests.addStaticManifestFile(it.path) }
        }
        val registrant = File(out, "kotlin/org/vexlang/ui/generated/VexPackages.kt")
        registrant.parentFile.mkdirs()
        writeIfChanged(registrant, registrantSource())
        kotlin?.addStaticSourceDirectory(File(out, "kotlin").path)
    }

    // Returns the source folder [pattern] names in [folder]: a folder, or
    // the folder before a glob's first wildcard.
    private fun sourceRoot(folder: File, pattern: String): File {
        val parts = pattern.split('/')
        val fixed = parts.takeWhile { !it.contains('*') }
        val root = File(folder, fixed.joinToString("/"))
        return if (fixed.size == parts.size && root.isFile) root.parentFile else root
    }

    // Writes the manifest of [p]'s permissions, features and meta-data to
    // [file]; returns it, or null when [p] has none.
    fun manifest(p: NativePackage, file: File): File? {
        val m = p.manifest
        val permissions = (m["permissions"] as? List<*>).orEmpty().mapNotNull { it as? String }
        val features = (m["features"] as? List<*>).orEmpty().mapNotNull { it as? String }
        val meta = (m["meta-data"] as? Map<*, *>).orEmpty()
        if (permissions.isEmpty() && features.isEmpty() && meta.isEmpty()) return null
        val lines = ArrayList<String>()
        lines += "<?xml version=\"1.0\" encoding=\"utf-8\"?>"
        lines += "<!-- Written by Vex UI from the ${p.name} package's [native.android.manifest]. -->"
        lines += "<manifest xmlns:android=\"http://schemas.android.com/apk/res/android\">"
        for (perm in permissions) lines += "    <uses-permission android:name=\"${xml(perm)}\" />"
        for (f in features) lines += "    <uses-feature android:name=\"${xml(f)}\" android:required=\"false\" />"
        if (meta.isNotEmpty()) {
            lines += "    <application>"
            for ((k, v) in meta) {
                val value = if (v is Double && v == Math.floor(v)) v.toLong().toString() else v.toString()
                lines += "        <meta-data android:name=\"${xml(k as String)}\" android:value=\"${xml(value)}\" />"
            }
            lines += "    </application>"
        }
        lines += "</manifest>"
        file.parentFile.mkdirs()
        writeIfChanged(file, lines.joinToString("\n", postfix = "\n"))
        return file
    }

    // Returns the source of org.vexlang.ui.generated.VexPackages, which
    // calls each package's registrant with its settings.
    fun registrantSource(): String {
        val calls = packages.mapNotNull { p ->
            val r = p.android["register"] as? String ?: return@mapNotNull null
            val pairs = settings(p).entries.joinToString(", ") { (k, v) -> "${kotlinString(k)} to ${kotlinString(v)}" }
            "        $r.register(context, mapOf($pairs))"
        }
        return buildString {
            append("// Written by Vex UI from the [native.android] sections of the app's packages; never edit it.\n")
            append("package org.vexlang.ui.generated\n\n")
            append("object VexPackages {\n")
            append("    @JvmStatic\n")
            append("    fun register(context: android.content.Context) {\n")
            for (c in calls) append(c).append('\n')
            append("    }\n")
            append("}\n")
        }
    }

    private fun xml(s: String) = s.replace("&", "&amp;").replace("<", "&lt;").replace("\"", "&quot;")

    private fun kotlinString(s: String) = "\"" + s.replace("\\", "\\\\").replace("\"", "\\\"").replace("$", "\\$").replace("\n", "\\n") + "\""

    private fun writeIfChanged(file: File, text: String) {
        if (!file.isFile || file.readText() != text) file.writeText(text)
    }
}
