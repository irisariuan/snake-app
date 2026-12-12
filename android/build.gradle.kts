// Kotlin itself comes with the Android Gradle plugin (built-in Kotlin,
// AGP 9); the Compose compiler plugin's version chooses the Kotlin
// version.
plugins {
    id("com.android.application") version "9.5.0" apply false
    id("org.jetbrains.kotlin.plugin.compose") version "2.4.21" apply false
}
