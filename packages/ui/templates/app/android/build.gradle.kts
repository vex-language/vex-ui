plugins {
    alias(libs.plugins.android.application) apply false
}

// Gradle's outputs go under the app's build/android, so android/ holds only
// the project's own files.
val vexBuildDir: Directory = rootProject.layout.buildDirectory.dir("../../build/android").get()
rootProject.layout.buildDirectory.value(vexBuildDir)
subprojects {
    project.layout.buildDirectory.value(vexBuildDir.dir(project.name))
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
