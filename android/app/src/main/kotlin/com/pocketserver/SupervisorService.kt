package com.pocketserver

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.Service
import android.content.Intent
import android.os.Binder
import android.os.IBinder
import android.util.Log
import androidx.core.app.NotificationCompat
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicBoolean

/**
 * Foreground service that hosts the server supervisor.
 * T6: The supervisor runs in this service so servers survive app swipe.
 *
 * UI talks to this service via MethodChannel (pocket_server/supervisor).
 * Instance identity is tracked by instanceKey (the instance's rootDir).
 */
class SupervisorService : Service() {
    companion object {
        private const val CHANNEL_ID = "PocketServer_Supervisor"
        private const val NOTIFICATION_ID = 1001
        private const val CHANNEL_NAME = "PocketServer Supervisor"

        private const val METHOD_CHANNEL = "pocket_server/supervisor"

        private val TAG = "SupervisorService"

        // Singleton instance - set by MainActivity
        @Volatile
        private var INSTANCE: SupervisorService? = null

        fun getInstance(): SupervisorService? = INSTANCE

        fun setInstance(service: SupervisorService) {
            INSTANCE = service
        }
    }

    private val binder = LocalBinder()
    private val instanceStates = ConcurrentHashMap<String, ServerState>()
    private val instanceProcesses = ConcurrentHashMap<String, ProcessHolder>()
    private val running = AtomicBoolean(false)

    private lateinit var methodChannel: MethodChannel

    inner class LocalBinder : Binder() {
        fun getService(): SupervisorService = this@SupervisorService
    }

    override fun onCreate() {
        super.onCreate()
        Log.d(TAG, "onCreate")
        INSTANCE = this
        createNotificationChannel()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        Log.d(TAG, "onStartCommand: starting foreground service")
        startForeground(NOTIFICATION_ID, buildNotification())
        running.set(true)
        return START_NOT_STICKY
    }

    override fun onBind(intent: Intent): IBinder {
        Log.d(TAG, "onBind")
        return binder
    }

    override fun onDestroy() {
        Log.d(TAG, "onDestroy")
        running.set(false)
        stopAllInstances()
        INSTANCE = null
        super.onDestroy()
    }

    private fun createNotificationChannel() {
        if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                CHANNEL_ID,
                CHANNEL_NAME,
                NotificationManager.IMPORTANCE_LOW
            )
            val manager = getSystemService(NotificationManager::class.java)
            manager.createNotificationChannel(channel)
        }
    }

    private fun buildNotification(): Notification {
        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setContentTitle("PocketServer")
            .setContentText("Server running")
            .setSmallIcon(android.R.drawable.ic_dialog_info)
            .setOngoing(true)
            .build()
    }

    /**
     * Set up the MethodChannel for communication with Flutter UI.
     * Called by MainActivity after the Flutter engine is ready.
     */
    fun setupMethodChannel(flutterEngine: FlutterEngine) {
        val binaryMessenger = flutterEngine.dartExecutor.binaryMessenger
        methodChannel = MethodChannel(binaryMessenger, METHOD_CHANNEL)

        methodChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                "start" -> {
                    val args = call.arguments as? Map<*, *>
                    val instanceKey = args?.get("instanceKey") as? String
                    val command = args?.get("command") as? List<String>
                    val workingDir = args?.get("workingDir") as? String
                    val libraryDirs = args?.get("libraryDirs") as? List<String>

                    if (instanceKey != null && command != null && workingDir != null) {
                        startInstance(instanceKey, command, workingDir, libraryDirs ?: emptyList())
                        result.success(null)
                    } else {
                        result.error("INVALID_ARGS", "Missing required arguments", null)
                    }
                }
                "stop" -> {
                    val args = call.arguments as? Map<*, *>
                    val instanceKey = args?.get("instanceKey") as? String

                    if (instanceKey != null) {
                        stopInstance(instanceKey)
                        result.success(null)
                    } else {
                        result.error("INVALID_ARGS", "Missing instanceKey", null)
                    }
                }
                "sendCommand" -> {
                    val args = call.arguments as? Map<*, *>
                    val instanceKey = args?.get("instanceKey") as? String
                    val command = args?.get("command") as? String

                    if (instanceKey != null && command != null) {
                        sendCommand(instanceKey, command)
                        result.success(null)
                    } else {
                        result.error("INVALID_ARGS", "Missing required arguments", null)
                    }
                }
                "status" -> {
                    val args = call.arguments as? Map<*, *>
                    val instanceKey = args?.get("instanceKey") as? String

                    if (instanceKey != null) {
                        val state = instanceStates[instanceKey] ?: ServerState.STOPPED
                        val holder = instanceProcesses[instanceKey]
                        val exitCode = holder?.exitCode
                        val isRunning = holder?.process?.isAlive == true

                        result.success(
                            mapOf(
                                "state" to state.name.lowercase(),
                                "exitCode" to exitCode,
                                "isRunning" to isRunning
                            )
                        )
                    } else {
                        result.error("INVALID_ARGS", "Missing instanceKey", null)
                    }
                }
                "subscribeConsoleLines" -> {
                    // Return a result stream for console lines
                    // For simplicity, we'll use EventChannel in a full implementation
                    result.success(null)
                }
                "subscribeStateChanges" -> {
                    result.success(null)
                }
                else -> {
                    result.notImplemented()
                }
            }
        }

        // Update notification when state changes
        FlutterEngine.prototype().dartExecutor.executeDartEntrypoint(
            DartExecutor.defaultEntrypoint
        )
    }

    private fun startInstance(
        instanceKey: String,
        command: List<String>,
        workingDir: String,
        libraryDirs: List<String>
    ) {
        Log.d(TAG, "startInstance: $instanceKey")

        val currentState = instanceStates[instanceKey]
        if (currentState == ServerState.RUNNING || currentState == ServerState.STARTING) {
            Log.w(TAG, "Instance $instanceKey already running")
            return
        }

        // Verify server.jar exists
        val serverJar = File(workingDir, "server.jar")
        if (!serverJar.exists()) {
            Log.e(TAG, "server.jar not found at ${serverJar.absolutePath}")
            return
        }

        instanceStates[instanceKey] = ServerState.STARTING
        updateNotification()

        try {
            val env = mutableMapOf<String, String>()
            // Set LD_LIBRARY_PATH if libraryDirs provided
            if (libraryDirs.isNotEmpty()) {
                env["LD_LIBRARY_PATH"] = libraryDirs.join(":")
            }
            env["HOME"] = workingDir

            val processBuilder = ProcessBuilder(command)
                .directory(File(workingDir))
                .environment(env)

            val process = processBuilder.start()
            instanceProcesses[instanceKey] = ProcessHolder(process)

            // Read stdout/stderr
            Thread {
                process.inputStream.bufferedReader().useLines { lines ->
                    lines.forEach { line ->
                        Log.d("STDOUT[$instanceKey]", line)
                        // In a full implementation, push to EventChannel
                    }
                }
            }.start()

            Thread {
                process.errorStream.bufferedReader().useLines { lines ->
                    lines.forEach { line ->
                        Log.d("STDERR[$instanceKey]", line)
                        // In a full implementation, push to EventChannel
                    }
                }
            }.start()

            // Wait for process exit
            Thread {
                val exitCode = process.waitFor()
                instanceStates[instanceKey] =
                    if (exitCode == 0) ServerState.STOPPED else ServerState.CRASHED

                instanceProcesses.remove(instanceKey)
                Log.d(TAG, "Instance $instanceKey exited with code $exitCode")
            }.start()

            // Update notification
            updateNotification()

        } catch (e: Exception) {
            Log.e(TAG, "Failed to start instance $instanceKey", e)
            instanceStates[instanceKey] = ServerState.CRASHED
            instanceProcesses.remove(instanceKey)
        }
    }

    fun stopInstance(instanceKey: String) {
        Log.d(TAG, "stopInstance: $instanceKey")
        val holder = instanceProcesses[instanceKey] ?: return

        // Send 'stop' command to server
        try {
            holder.process.inputStream.writer().apply {
                write("stop\n")
                flush()
            }.close()
        } catch (e: Exception) {
            Log.w(TAG, "Failed to send stop command to $instanceKey", e)
        }
    }

    private fun sendCommand(instanceKey: String, command: String) {
        Log.d(TAG, "sendCommand to $instanceKey: $command")
        val holder = instanceProcesses[instanceKey] ?: return

        try {
            holder.process.inputStream.writer().apply {
                write("$command\n")
                flush()
            }.close()
        } catch (e: Exception) {
            Log.w(TAG, "Failed to send command to $instanceKey", e)
        }
    }

    private fun stopAllInstances() {
        Log.d(TAG, "stopAllInstances")
        instanceProcesses.keys.toList().forEach { instanceKey ->
            stopInstance(instanceKey)
        }
    }

    private fun updateNotification() {
        val runningCount = instanceProcesses.size
        val contentText = if (runningCount > 0) "Running $runningCount server(s)" else "Stopped"

        val notification = NotificationCompat.Builder(this, CHANNEL_ID)
            .setContentTitle("PocketServer")
            .setContentText(contentText)
            .setSmallIcon(android.R.drawable.ic_dialog_info)
            .setOngoing(runningCount > 0)
            .build()

        val manager = getSystemService(NotificationManager::class.java)
        manager.notify(NOTIFICATION_ID, notification)
    }

    /**
     * Check if any instance is running.
     */
    fun hasRunningInstances(): Boolean {
        return instanceProcesses.values.any { it.process.isAlive }
    }

    /**
     * Stop the foreground service if no instances are running.
     */
    fun stopIfIdle() {
        if (!hasRunningInstances() && running.get()) {
            stopForeground(STOP_FOREGROUND_REMOVE)
            stopSelf()
        }
    }
}

/**
 * Server state enum matching the Dart ServerState.
 */
enum class ServerState {
    STOPPED,
    STARTING,
    RUNNING,
    CRASHED
}

/**
 * Holder for process and its exit code.
 */
data class ProcessHolder(
    val process: Process,
    var exitCode: Int? = null
)