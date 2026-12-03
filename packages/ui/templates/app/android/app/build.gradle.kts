plugins {
    alias(libs.plugins.android.application)
    // Builds the Vex library for each ABI and sets compileSdk, targetSdk and
    // the version from package:ui and package.toml.
    id("org.vexlang.ui")
}

android {
    namespace = "{{id}}"
    compileSdk = 36

    defaultConfig {
        applicationId = "{{id}}"
        minSdk = 29
        targetSdk = 36
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    buildTypes {
        release {
            isMinifyEnabled = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
        }
    }
}

kotlin {
    jvmToolchain(17)
}
