plugins {
    `kotlin-dsl`
}

// The Android Gradle plugin every app builds with: the newest stable
// release that Gradle 9.5 and the current Android Studio both support. Apps
// apply it without a version, so this is the only place it is pinned.
val androidGradlePlugin = "9.3.3"

dependencies {
    implementation("com.android.tools.build:gradle:$androidGradlePlugin")
}

gradlePlugin {
    plugins {
        create("vex") {
            id = "org.vexlang.ui"
            implementationClass = "org.vexlang.ui.gradle.VexPlugin"
        }
    }
}
