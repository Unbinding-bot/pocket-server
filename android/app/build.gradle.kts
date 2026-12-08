plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    // It applies kotlin-android itself (android.builtInKotlin=false).
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "com.pocketserver"
    // Plugin requirements: file_picker's flutter_plugin_android_lifecycle demands
    // consumers compile against API 36+ (a build-time API surface only — the
    // ADR-0001 targetSdk 28 pin below is untouched and unaffected).
    compileSdk = 34

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.PocketServer"
        // ADR-0001: sideload-only distribution. targetSdk is pinned at 28 so the
        // untrusted_app_27 SELinux domain keeps exec permission on app-writable
        // storage — the whole architecture depends on it. Do not raise without
        // superseding ADR-0001.
        minSdk = flutter.minSdkVersion
        targetSdk = 28
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    buildTypes {
        release {
            // TODO: Add your own signing config for the release build.
            // Signing with the debug keys for now, so `flutter run --release` works.
            signingConfig = signingConfigs.getByName("debug")
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}
