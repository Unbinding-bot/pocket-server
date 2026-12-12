package com.pocketserver

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Intent
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import android.util.Log
import androidx.core.app.NotificationCompat
import androidx.core.app.ServiceCompat
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.BufferedWriter
import java.io.File
import java.io.IOException
import java.io.InputStream
import java.io.OutputStreamWriter
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicBoolean

/**
 * Foreground service hosting the server supervisor (T6, ADR-0007).
 *
 * The service runs in the app's main process so it shares the Flutter engine's
 * binary messenger: MainActivity hands it the supervisor MethodChannel and it
 * both serves the UI's calls and pushes console/state events back. Servers are
 * child processes (execve, ADR-0002), so they outlive activity swipes; the
 * foreground notification plus a wake lock keep the host alive while any
 * instance runs, and the service stops itself once the last child exits.
 *
 * Channel contract (pinned by test/supervisor_channel_test.dart):
 * - UI calls: start {instanceKey, command, workingDir, libraryDirs},
 *   stop {instanceKey}, sendCommand {instanceKey, command},
 *   status {instanceKey} -> {state, exitCode, isRunning},
 *   consoleHistory {instanceKey} -> [String].
 * - Pushes: consoleLine {instanceKey, line},
 *   stateChanged {instanceKey, state}, exit {instanceKey, exitCode}.
 */
class SupervisorService : Service() {
    companion object {
        private const val CHANNEL_ID = "PocketServer_Supervisor"
        private const val NOTIFICATION_ID = 1001
        private const val CHANNEL_NAME = "PocketServer Supervisor"
        private const val METHOD_CHANNEL = "pocket_server/supervisor"
        private const val TAG = "SupervisorService"

        /** Notification action: stop every running instance (the stop button). */
        const val ACTION_STOP_ALL = "com.pocketserver.action.STOP_ALL"

        /**
         * The vanilla server's ready line (GLOSSARY: lifecycle) — the same
         * pattern the Dart supervisor uses for ready detection.
         */
        private const val READY_REGEX = "Done \\(.+\\)! For help, type \"help\""

        /** Console lines kept per instance for the crash view and reconnect. */
        private const val CONSOLE_HISTORY_LIMIT = 200

        @Volatile
        private var INSTANCE: SupervisorService? = null

        /** The engine's supervisor channel, handed over by MainActivity; pushes go here. */
        @Volatile
        private var pushChannel: MethodChannel? = null

        fun getInstance(): SupervisorService? = INSTANCE

        fun setPushChannel(channel: MethodChannel?) {
            pushChannel = channel
        }
    }

    private val instanceStates = ConcurrentHashMap<String, ServerState>()
    private val instanceProcesses = ConcurrentHashMap<String, ProcessHolder>()
    private val instanceConsoleHistory = ConcurrentHashMap<String, MutableList<String>>()
    // Last observed exit code per instance, kept after the ProcessHolder is
    // removed so status queries for a finished instance still report it.
    private val lastExitCodes = ConcurrentHashMap<String, Int>()
    private val running = AtomicBoolean(false)
    private val mainHandler = Handler(Looper.getMainLooper())
    private val readyPattern = Regex(READY_REGEX)
    private var wakeLock: PowerManager.WakeLock? = null

    override fun onCreate() {
        super.onCreate()
        Log.d(TAG, "onCreate")
        INSTANCE = this
        createNotificationChannel()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_STOP_ALL) {
            if (instanceProcesses.isEmpty()) {
                // Stale notification tap after the service already went idle.
                ServiceCompat.stopForeground(this, ServiceCompat.STOP_FOREGROUND_REMOVE)
                stopSelf()
            } else {
                Log.d(TAG, "stop-all requested from the notification")
                stopAllInstances()
                // The exit listeners stop the service once the last child is gone.
            }
            return START_NOT_STICKY
        }
        Log.d(TAG, "onStartCommand: foreground start")
        startForeground(NOTIFICATION_ID, buildNotification())
        running.set(true)
        return START_NOT_STICKY
    }

    override fun onBind(intent: Intent): IBinder? = null

    override fun onDestroy() {
        Log.d(TAG, "onDestroy")
        running.set(false)
        stopAllInstances()
        releaseWakeLock()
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
            getSystemService(NotificationManager::class.java).createNotificationChannel(channel)
        }
    }

    private fun buildNotification(): Notification {
        val stopIntent = PendingIntent.getService(
            this,
            0,
            Intent(this, SupervisorService::class.java).setAction(ACTION_STOP_ALL),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setContentTitle("PocketServer")
            .setContentText(notificationText())
            .setSmallIcon(android.R.drawable.ic_dialog_info)
            .setOngoing(hasRunningInstances())
            .addAction(android.R.drawable.ic_menu_close_clear_cancel, "Stop all", stopIntent)
            .build()
    }

    private fun notificationText(): String {
        val names = instanceProcesses.keys.map { it.substringAfterLast('/') }.sorted()
        return when (names.size) {
            0 -> "No servers running"
            1 -> "Running ${names[0]}"
            else -> "Running ${names.size} servers: ${names.joinToString(", ")}"
        }
    }

    /**
     * Serve one supervisor-channel call from the UI. MainActivity's delegating
     * handler forwards here once this service exists (the readiness gate);
     * must run on the main thread so [MethodChannel.Result] is honored.
     */
    fun handleMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "start" -> {
                val args = call.arguments as? Map<*, *>
                val instanceKey = args?.get("instanceKey") as? String
                val command = (args?.get("command") as? List<*>)?.filterIsInstance<String>()
                val workingDir = args?.get("workingDir") as? String
                val libraryDirs = (args?.get("libraryDirs") as? List<*>)
                    ?.filterIsInstance<String>() ?: emptyList()

                if (instanceKey == null || command == null || workingDir == null) {
                    result.error("INVALID_ARGS", "start requires instanceKey, command, workingDir", null)
                    return
                }
                val failure = try {
                    startInstance(instanceKey, command, workingDir, libraryDirs)
                } catch (e: IOException) {
                    Log.e(TAG, "Failed to start instance $instanceKey", e)
                    "Failed to start the JVM process: ${e.message}"
                }
                if (failure == null) result.success(null) else result.error("START_FAILED", failure, null)
            }
            "stop" -> {
                val args = call.arguments as? Map<*, *>
                val instanceKey = args?.get("instanceKey") as? String
                if (instanceKey == null) {
                    result.error("INVALID_ARGS", "Missing instanceKey", null)
                    return
                }
                stopInstance(instanceKey)
                result.success(null)
            }
            "sendCommand" -> {
                val args = call.arguments as? Map<*, *>
                val instanceKey = args?.get("instanceKey") as? String
                val command = args?.get("command") as? String
                if (instanceKey == null || command == null) {
                    result.error("INVALID_ARGS", "sendCommand requires instanceKey and command", null)
                    return
                }
                sendCommand(instanceKey, command)
                result.success(null)
            }
            "status" -> {
                val args = call.arguments as? Map<*, *>
                val instanceKey = args?.get("instanceKey") as? String
                if (instanceKey == null) {
                    result.error("INVALID_ARGS", "Missing instanceKey", null)
                    return
                }
                val holder = instanceProcesses[instanceKey]
                result.success(
                    mapOf(
                        "state" to (instanceStates[instanceKey] ?: ServerState.STOPPED).name.lowercase(),
                        "exitCode" to (holder?.exitCode ?: lastExitCodes[instanceKey]),
                        "isRunning" to (holder?.process?.isAlive == true)
                    )
                )
            }
            "consoleHistory" -> {
                val args = call.arguments as? Map<*, *>
                val instanceKey = args?.get("instanceKey") as? String
                if (instanceKey == null) {
                    result.error("INVALID_ARGS", "Missing instanceKey", null)
                    return
                }
                val history = instanceConsoleHistory[instanceKey]
                result.success(
                    if (history == null) emptyList() else synchronized(history) { history.toList() }
                )
            }
            else -> result.notImplemented()
        }
    }

    /**
     * Spawn the child JVM. Returns null on a successful spawn, or the failure
     * reason for the UI (already running / missing server.jar). Spawn failures
     * mark the instance crashed and propagate as [IOException].
     */
    @Throws(IOException::class)
    private fun startInstance(
        instanceKey: String,
        command: List<String>,
        workingDir: String,
        libraryDirs: List<String>
    ): String? {
        Log.d(TAG, "startInstance: $instanceKey")
        val current = instanceStates[instanceKey]
        if (current == ServerState.RUNNING || current == ServerState.STARTING) {
            return "Instance already running"
        }
        if (!File(workingDir, "server.jar").exists()) {
            return "server.jar not present in $workingDir"
        }

        instanceConsoleHistory[instanceKey] = mutableListOf()
        setState(instanceKey, ServerState.STARTING)

        val process = try {
            val builder = ProcessBuilder(command).directory(File(workingDir))
            // Merge into the inherited environment (execve, ADR-0002): the
            // launcher needs the system PATH et al. plus our library path.
            val env = builder.environment()
            if (libraryDirs.isNotEmpty()) {
                env["LD_LIBRARY_PATH"] = libraryDirs.joinToString(":")
            }
            env["HOME"] = workingDir
            builder.start()
        } catch (e: IOException) {
            setState(instanceKey, ServerState.CRASHED)
            throw e
        }

        val holder = ProcessHolder(process)
        instanceProcesses[instanceKey] = holder
        acquireWakeLock()

        // Console pumps: stdout and stderr both feed the one console (the
        // vanilla server logs to stdout, exceptions go to stderr).
        Thread { pump(instanceKey, process.inputStream) }.start()
        Thread { pump(instanceKey, process.errorStream) }.start()

        // Exit bookkeeping: record the code, finalize state, then let the
        // service die if nothing else is running.
        Thread {
            val exitCode = process.waitFor()
            holder.exitCode = exitCode
            lastExitCodes[instanceKey] = exitCode
            runCatching { holder.stdin.close() }
            instanceProcesses.remove(instanceKey)
            Log.d(TAG, "Instance $instanceKey exited with code $exitCode")
            setState(instanceKey, if (exitCode == 0) ServerState.STOPPED else ServerState.CRASHED)
            onConsoleLine(instanceKey, "--- process exited with code $exitCode ---")
            push("exit", mapOf("instanceKey" to instanceKey, "exitCode" to exitCode))
            releaseWakeLockIfIdle()
            updateNotification()
            stopIfIdle()
        }.start()

        updateNotification()
        return null
    }

    private fun pump(instanceKey: String, stream: InputStream) {
        stream.bufferedReader().useLines { lines ->
            lines.forEach { line -> onConsoleLine(instanceKey, line) }
        }
    }

    private fun onConsoleLine(instanceKey: String, line: String) {
        val history = instanceConsoleHistory[instanceKey] ?: return
        synchronized(history) {
            history.add(line)
            if (history.size > CONSOLE_HISTORY_LIMIT) {
                history.subList(0, history.size - CONSOLE_HISTORY_LIMIT).clear()
            }
        }
        push("consoleLine", mapOf("instanceKey" to instanceKey, "line" to line))
        // Ready-line detection fires only while starting (mirrors the Dart
        // supervisor): matching lines after any state change are inert.
        if (instanceStates[instanceKey] == ServerState.STARTING &&
            readyPattern.containsMatchIn(line)
        ) {
            setState(instanceKey, ServerState.RUNNING)
            updateNotification()
        }
    }

    private fun setState(instanceKey: String, state: ServerState) {
        instanceStates[instanceKey] = state
        push(
            "stateChanged",
            mapOf("instanceKey" to instanceKey, "state" to state.name.lowercase())
        )
    }

    /** Push one event to the Dart UI. Must run on the app's main thread. */
    private fun push(method: String, args: Map<String, Any?>) {
        mainHandler.post {
            try {
                pushChannel?.invokeMethod(method, args)
            } catch (e: Exception) {
                // A dead engine (app swiped) simply drops the push; the UI
                // resyncs through status/consoleHistory when it reconnects.
                Log.w(TAG, "push $method failed", e)
            }
        }
    }

    fun stopInstance(instanceKey: String) {
        Log.d(TAG, "stopInstance: $instanceKey")
        writeStdin(instanceKey, "stop")
    }

    private fun sendCommand(instanceKey: String, command: String) {
        Log.d(TAG, "sendCommand to $instanceKey: $command")
        writeStdin(instanceKey, command)
    }

    /**
     * Write one command line to the child's stdin. The writer stays open for
     * the process's lifetime on [ProcessHolder.stdin] — each command is a
     * write+flush, never a reopen. A write to an already-dead child (broken
     * pipe) is swallowed: the exit listener owns the failure report.
     */
    private fun writeStdin(instanceKey: String, payload: String) {
        val holder = instanceProcesses[instanceKey] ?: return
        try {
            holder.stdin.write(payload)
            holder.stdin.write("\n")
            holder.stdin.flush()
        } catch (e: IOException) {
            Log.w(TAG, "stdin write to $instanceKey failed", e)
        }
    }

    private fun stopAllInstances() {
        Log.d(TAG, "stopAllInstances")
        instanceProcesses.keys.toList().forEach { stopInstance(it) }
    }

    private fun updateNotification() {
        val notification = buildNotification()
        getSystemService(NotificationManager::class.java).notify(NOTIFICATION_ID, notification)
    }

    private fun acquireWakeLock() {
        if (wakeLock == null) {
            wakeLock = getSystemService(PowerManager::class.java)
                .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "PocketServer:supervisor")
                ?.apply {
                    setReferenceCounted(false)
                    acquire()
                }
        }
    }

    private fun releaseWakeLockIfIdle() {
        if (instanceProcesses.isEmpty()) releaseWakeLock()
    }

    private fun releaseWakeLock() {
        wakeLock?.let { if (it.isHeld) it.release() }
        wakeLock = null
    }

    /**
     * True while any child is alive (starting or running); holders are removed
     * at exit, so an empty map means idle.
     */
    fun hasRunningInstances(): Boolean = instanceProcesses.isNotEmpty()

    /**
     * Stop the foreground service once the last child is gone — "stop the last
     * instance stops the service (removing the notification)". Called after
     * every instance exit.
     */
    fun stopIfIdle() {
        if (hasRunningInstances() || !running.get()) return
        ServiceCompat.stopForeground(this, ServiceCompat.STOP_FOREGROUND_REMOVE)
        stopSelf()
    }
}

/**
 * Server state enum matching the Dart ServerState (GLOSSARY: lifecycle —
 * stopped / starting / running / crashed); crosses the channel lowercased.
 */
enum class ServerState {
    STOPPED,
    STARTING,
    RUNNING,
    CRASHED
}

/**
 * One supervised child process and its console stdin. The stdin writer stays
 * open for the process's lifetime — each command is a write+flush, not a
 * reopen (the child's stdin closes only when it exits).
 */
class ProcessHolder(val process: Process) {
    val stdin: BufferedWriter = BufferedWriter(OutputStreamWriter(process.outputStream))

    @Volatile
    var exitCode: Int? = null
}
