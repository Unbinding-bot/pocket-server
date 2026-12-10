allprojects {
    repositories {
        google()
        mavenCentral()
    }
}

val newBuildDir: Directory = rootProject.layout.buildDirectory.dir("../../build").get()
rootProject.layout.buildDirectory.value(newBuildDir)

subprojects {
    val newSubprojectBuildDir: Directory = newBuildDir.dir(project.name)
    project.layout.buildDirectory.value(newSubprojectBuildDir)
}
subprojects {
    project.evaluationDependsOn(":app")
}

// Some plugin subprojects hardcode a stale compileSdk (file_picker pins 34)
// while their own dependencies' AAR metadata demands more
// (flutter_plugin_android_lifecycle 2.0.35 requires 36). Raise any Android
// library subproject to the app module's compileSdk floor. This is a
// build-time API surface only: runtime behavior (and ADR-0001's targetSdk 28
// pin, which lives in the app module) is unaffected.
// afterEvaluate is required: plugins.withId fires at plugin application, which
// is BEFORE the plugin's own android { compileSdk = 34 } block executes and
// would overwrite the raise back down. afterEvaluate runs after that block, so
// our floor wins. Exception: the evaluationDependsOn(":app") above forces :app
// to be evaluated eagerly during root configuration, and Gradle forbids
// afterEvaluate on an already-evaluated project — for those (only :app, which
// already sets compileSdk 36 itself) apply the floor directly or skip.
subprojects {
    if (state.executed) {
        val lib = extensions.findByType(com.android.build.gradle.LibraryExtension::class.java)
        if (lib != null && (lib.compileSdk ?: 0) < 36) {
            lib.compileSdk = 36
        }
    } else {
        afterEvaluate {
            if (plugins.hasPlugin("com.android.library")) {
                val lib = extensions.getByType(com.android.build.gradle.LibraryExtension::class.java)
                if ((lib.compileSdk ?: 0) < 36) {
                    lib.compileSdk = 36
                }
            }
        }
    }
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
