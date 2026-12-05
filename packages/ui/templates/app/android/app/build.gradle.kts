plugins {
    id("com.android.application")
    // Builds the Vex library for each ABI. Its `vex` extension reads
    // vex.properties: the version from package.toml and the API levels from
    // the SDK. Replace any of them below with a literal to set it yourself.
    id("org.vexlang.ui")
}

android {
    namespace = "{{id}}"
    compileSdk = vex.compileSdkVersion

    defaultConfig {
        applicationId = "{{id}}"
        minSdk = vex.minSdkVersion
        targetSdk = vex.targetSdkVersion
        versionCode = vex.versionCode
        versionName = vex.versionName
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    buildTypes {
        release {
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
        }
    }
}

kotlin {
    jvmToolchain(17)
}
