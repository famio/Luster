pluginManagement {
    repositories {
        google()
        mavenCentral()
        gradlePluginPortal()
    }
}
dependencyResolutionManagement {
    repositories {
        google()
        mavenCentral()
    }
}

plugins {
    id("com.android.library") version "9.1.1" apply false
    id("com.android.application") version "9.1.1" apply false
    // Filament is built against Kotlin 2.4's standard library, which a compiler older than
    // 2.3 cannot read, so the Kotlin AGP brings (2.2) is raised to that.
    id("org.jetbrains.kotlin.android") version "2.3.21" apply false
    // The Compose compiler is Kotlin's own, so its version is Kotlin's.
    id("org.jetbrains.kotlin.plugin.compose") version "2.3.21" apply false
    id("com.vanniktech.maven.publish") version "0.37.0" apply false
}

rootProject.name = "Luster"
include(":luster", ":luster-compose", ":sample")
