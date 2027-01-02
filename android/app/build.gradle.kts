plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.plugin.compose")
}

android {
    namespace = "com.ariuan.snake"
    compileSdk {
        version = release(37) {
            minorApiLevel = 2
        }
    }

    defaultConfig {
        applicationId = "com.ariuan.snake"
        // Android 12: wallpaper colours (Material You) and the
        // "best network" callback the VPN service follows.
        minSdk = 31
        targetSdk = 36
        // The build number. A published build gets it from
        // .github/workflows/android-apk.yml: Android refuses one with a lower
        // number than the installed app. The name comes from scripts/version.sh.
        versionCode = providers.gradleProperty("snakeVersionCode").orNull?.toInt() ?: 1
        versionName = "0.12.0"
    }

    // full: with the routing core (app/libs/snakecore.aar, built from
    //       snake-core by scripts/build-core.sh).
    // demo: sample data and no VPN, to look at the app without the core.
    flavorDimensions += "core"
    productFlavors {
        create("full") { dimension = "core" }
        create("demo") {
            dimension = "core"
            applicationIdSuffix = ".demo"
            versionNameSuffix = "-demo"
        }
    }

    buildFeatures { compose = true }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    testOptions {
        unitTests.isReturnDefaultValues = true
    }
}

dependencies {
    "fullImplementation"(files("libs/snakecore.aar"))

    implementation(platform("androidx.compose:compose-bom:2026.12.00"))
    implementation("androidx.compose.material3:material3")
    implementation("androidx.compose.material:material-icons-core")
    implementation("androidx.compose.ui:ui")
    implementation("androidx.compose.ui:ui-tooling-preview")
    debugImplementation("androidx.compose.ui:ui-tooling")
    implementation("androidx.activity:activity-compose:1.13.0")
    implementation("androidx.lifecycle:lifecycle-runtime-compose:2.11.1")
    implementation("androidx.lifecycle:lifecycle-viewmodel-compose:2.11.1")
    implementation("androidx.core:core-ktx:1.19.1")
    // QR codes of snakey servers (pairing): Google code scanner, which does the
    // camera work in Google Play services, so the app needs no camera permission.
    implementation("com.google.android.gms:play-services-code-scanner:16.1.0")

    // Not used by the app itself: a library asks for a Fragment so old that a
    // release build is refused (lint, InvalidFragmentVersionForActivityResult).
    implementation("androidx.fragment:fragment:1.9.2")

    // Draws the QR codes the pages of a managed computer show.
    implementation("com.google.zxing:core:3.6.0")

    testImplementation("junit:junit:4.13.2")
    // The unit tests run on the JVM, where Android's org.json is a stub.
    testImplementation("org.json:json:20261213")
}
