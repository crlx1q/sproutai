// Separate QA builds install beside the signed production application.
// Never load the original Firebase project into an unregistered application ID.
buildscript {
    if (System.getenv("SPROUT_ORIGINAL_ID") == "1") {
        repositories { google(); mavenCentral() }
        dependencies { classpath("com.google.gms:google-services:4.4.2") }
    }
}

plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val originalId = System.getenv("SPROUT_ORIGINAL_ID") == "1"
if (originalId) apply(plugin = "com.google.gms.google-services")

android {
    namespace = "com.crlx1q.sproutai"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = System.getenv("SPROUT_NDK_VERSION") ?: flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_11
        targetCompatibility = JavaVersion.VERSION_11
        isCoreLibraryDesugaringEnabled = true
    }

    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_11.toString()
    }

    defaultConfig {
        applicationId = if (originalId) "com.crlx1q.sproutai" else "com.crlx1q.sproutai.online"
        manifestPlaceholders["applicationLabel"] = if (originalId) "Sprout AI" else "Sprout AI Go"
        manifestPlaceholders["localHttp"] = (System.getenv("SPROUT_LOCAL_HTTP") == "1").toString()
        // The Flutter split task already declares its ABI. A second filter
        // conflicts with it; plain Gradle builds should package only built cores.
        if (project.findProperty("split-per-abi") != "true") {
            ndk { abiFilters += file("src/main/jniLibs").listFiles().orEmpty()
                .filter { it.resolve("libsprout_core.so").isFile }.map { it.name } }
        }
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = maxOf(24, flutter.minSdkVersion)
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    buildTypes {
        debug { manifestPlaceholders["localHttp"] = "true" }
        release {
            // QA is locally signed, never distribute it as an official release.
            if (!originalId) {
                signingConfig = signingConfigs.getByName("debug")
                isMinifyEnabled = false
                isShrinkResources = false
            }
        }
    }
}

flutter {
    source = "../.."
}

dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.5")
}
