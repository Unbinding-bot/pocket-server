// android/app/src/main/kotlin/com/PocketServer/MainActivity.kt
package com.PocketServer

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import android.util.Log
import java.io.ByteArrayOutputStream
import java.io.PrintStream

class MainActivity: FlutterActivity() {
    private val CHANNEL = "com.PocketServer/native_launcher"
    private val TAG = "MainActivity"

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "executeJava" -> {
                    val javaHome = call.argument<String>("javaHome")
                    val args = call.argument<ArrayList<String>>("args")
                    val workingDir = call.argument<String>("workingDirectory")
                    val environment = call.argument<HashMap<String, String>>("environment")
                    
                    if (javaHome == null || args == null) {
                        result.error("INVALID_ARGS", "javaHome and args are required", null)
                        return@setMethodCallHandler
                    }
                    
                    try {
                        Log.i(TAG, "Executing Java: javaHome=$javaHome, args=$args")
                        
                        // Capture stdout and stderr
                        val stdout = ByteArrayOutputStream()
                        val stderr = ByteArrayOutputStream()
                        val originalOut = System.out
                        val originalErr = System.err
                        
                        System.setOut(PrintStream(stdout))
                        System.setErr(PrintStream(stderr))
                        
                        val exitCode = try {
                            NativeLauncher.executeJava(javaHome, args.toTypedArray())
                        } finally {
                            System.setOut(originalOut)
                            System.setErr(originalErr)
                        }
                        
                        val resultMap = hashMapOf(
                            "exitCode" to exitCode,
                            "stdout" to stdout.toString("UTF-8"),
                            "stderr" to stderr.toString("UTF-8")
                        )
                        
                        Log.i(TAG, "Java execution completed: exitCode=$exitCode")
                        result.success(resultMap)
                    } catch (e: Exception) {
                        Log.e(TAG, "Java execution failed", e)
                        result.error("EXECUTION_FAILED", e.message, null)
                    }
                }
                
                "getJavaVersion" -> {
                    val javaHome = call.argument<String>("javaHome")
                    
                    if (javaHome == null) {
                        result.error("INVALID_ARGS", "javaHome is required", null)
                        return@setMethodCallHandler
                    }
                    
                    try {
                        val version = NativeLauncher.getJavaVersion(javaHome)
                        result.success(version)
                    } catch (e: Exception) {
                        Log.e(TAG, "Failed to get Java version", e)
                        result.error("VERSION_FAILED", e.message, null)
                    }
                }
                
                "ping" -> {
                    result.success("pong")
                }
                
                else -> {
                    result.notImplemented()
                }
            }
        }
    }
}