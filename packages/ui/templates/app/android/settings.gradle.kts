// The framework's Gradle plugin comes with package:ui, whose folder vex
// writes into vex.properties for this machine. Its sources are copied under
// the app's build/android and built there, so a build never writes into
// package:ui's folder.
pluginManagement {
    val plugin = run {
        val properties = java.util.Properties()
        val file = file("vex.properties")
        require(file.exists()) { "android/vex.properties is missing: run vex build --config-only once" }
        file.inputStream().use { properties.load(it) }
        val ui = requireNotNull(properties.getProperty("vex.ui")) { "vex.ui isn't set in android/vex.properties" }
        val from = file("$ui/platform/android/gradle")
        val to = file("../build/android/vex-gradle")
        val sources = from.walkTopDown()
            .onEnter { it == from || it.relativeTo(from).invariantSeparatorsPath.startsWith("src") }
            .filter { it.isFile && (it.parentFile != from || it.name.endsWith(".gradle.kts")) }
            .associateBy { it.relativeTo(from).invariantSeparatorsPath }
        require(sources.isNotEmpty()) { "package:ui's Gradle plugin isn't in $from" }
        for ((path, source) in sources) {
            val copy = to.resolve(path)
            if (!copy.isFile || !copy.readBytes().contentEquals(source.readBytes())) {
                copy.parentFile.mkdirs()
                copy.writeBytes(source.readBytes())
            }
        }
        to.resolve("src").walkBottomUp()
            .filter { it.isFile && it.relativeTo(to).invariantSeparatorsPath !in sources }
            .forEach { it.delete() }
        to
    }
    includeBuild(plugin)

    repositories {
        google()
        mavenCentral()
        gradlePluginPortal()
    }
}

dependencyResolutionManagement {
    repositoriesMode.set(RepositoriesMode.FAIL_ON_PROJECT_REPOS)
    repositories {
        google()
        mavenCentral()
    }
}

rootProject.name = "{{name}}"
include(":app")
