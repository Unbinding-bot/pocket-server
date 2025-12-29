// android/app/src/main/kotlin/com/PocketServer/NativeLauncher.kt
package com.PocketServer

object NativeLauncher {
    init {
        System.loadLibrary("native_launcher")
    }

    /**
     * Execute Java using native launcher
     * @param javaHome Path to JDK (e.g., /data/data/com.PocketServer/files/bin/jdk)
     * @param args Command line arguments for Java
     * @return Exit code
     */
    external fun executeJava(javaHome: String, args: Array<String>): Int

    /**
     * Get Java version string
     * @param javaHome Path to JDK
     * @return Version string
     */
    external fun getJavaVersion(javaHome: String): String
}