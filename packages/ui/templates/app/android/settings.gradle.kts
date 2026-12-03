// The framework's Gradle plugin comes with package:ui, whose folder vex
// writes into vex.properties for this machine.
pluginManagement {
    val vexUi = run {
        val properties = java.util.Properties()
        val file = file("vex.properties")
        require(file.exists()) { "android/vex.properties is missing: run vex build android once" }
        file.inputStream().use { properties.load(it) }
        requireNotNull(properties.getProperty("vex.ui")) { "vex.ui isn't set in android/vex.properties" }
    }
    includeBuild("$vexUi/platform/android/gradle")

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
