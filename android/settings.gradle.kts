pluginManagement {
    repositories {
        // The Kotlin plugins are on the Gradle plugin portal itself;
        // asked first, so a busy Maven Central (it answers 429 to busy
        // shared addresses) cannot fail the build. AGP is on Google's.
        gradlePluginPortal()
        google()
        mavenCentral()
    }
}
dependencyResolutionManagement {
    repositoriesMode.set(RepositoriesMode.FAIL_ON_PROJECT_REPOS)
    repositories {
        google()
        mavenCentral()
    }
}
rootProject.name = "snake"
include(":app")
