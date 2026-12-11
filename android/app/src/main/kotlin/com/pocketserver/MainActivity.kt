package com.pocketserver

import android.content.Intent
import android.os.Bundle
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val SERVICE_CHANNEL = "pocket_server/service"
    private val SUPERVISOR_CHANNEL = "pocket_server/supervisor"

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        // Set up MethodChannel to start/stop the foreground service
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, SERVICE_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "startService" -> {
                        val intent = Intent(this, SupervisorService::class.java)
                        // Use ContextCompat for compatibility with Android 12+
                        ContextCompat.startForegroundService(this, intent)
                        result.success(null)
                    }
                    "stopService" -> {
                        val intent = Intent(this, SupervisorService::class.java)
                        stopService(intent)
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }

        // Set up supervisor channel for service-to-UI communication
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, SUPERVISOR_CHANNEL)
            .setMethodCallHandler { call, result ->
                // Handle responses from the supervisor service
                result.success(null)
            }

        // Keep reference to FlutterEngine for service setup
        flutterEngine.dartExecutor.binaryMessenger
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)

        // Start the SupervisorService on app launch if not already running
        // The service is a foreground service, so it will survive app swipe
        // It will be stopped when no instances are running
        val intent = Intent(this, SupervisorService::class.java)
        ContextCompat.startForegroundService(this, intent)
    }
}