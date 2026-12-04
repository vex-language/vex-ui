plugins {
    `kotlin-dsl`
}

// The Android Gradle plugin version of the app template, whose public API
// the plugin is compiled against; the app supplies the plugin itself.
val androidGradlePlugin = "9.3.1"

dependencies {
    compileOnly("com.android.tools.build:gradle-api:$androidGradlePlugin")
}

gradlePlugin {
    plugins {
        create("vex") {
            id = "org.vexlang.ui"
            implementationClass = "org.vexlang.ui.gradle.VexPlugin"
        }
    }
}
