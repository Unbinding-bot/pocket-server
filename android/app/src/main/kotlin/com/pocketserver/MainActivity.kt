package com.pocketserver

import android.content.Intent
import android.os.Bundle
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * The Flutter entry activity (ADR-0007): owns both channels while the engine
 * lives and forwards supervisor calls to the running [SupervisorService].
 *
 * The service runs in this app's main process precisely so it can share the
 * engine's binary messenger — MainActivity hands the service the supervisor
 * channel as its push target and delegates every UI call to the service
 * singleton. Until the service has been started (and its `onCreate` has run),
 * calls arrive here with no singleton to answer: the gate starts the service
 * and reports not-yet-ready rather than pretending success.
 */
class MainActivity : FlutterActivity() {
    private val SERVICE_CHANNEL = "pocket_server/service"
    private val SUPERVISOR_CHANNEL = "pocket_server/supervisor"

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        // Start/stop the foreground service on the activity's request.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, SERVICE_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "startService" -> {
                        startSupervisorService()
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

        // The supervisor channel is dual-direction: UI calls delegate to the
        // service singleton; pushes from the service go back over this same
        // channel, so the service needs it as soon as the engine exists.
        val supervisorChannel =
            MethodChannel(flutterEngine.dartExecutor.binaryMessenger, SUPERVISOR_CHANNEL)
        SupervisorService.setPushChannel(supervisorChannel)
        supervisorChannel.setMethodCallHandler { call, result ->
            val service = SupervisorService.getInstance()
            if (service == null) {
                // Readiness gate: the service hasn't bound to this process yet
                // (first start is still in flight). Kick it off so the next
                // call lands, and tell the UI to retry rather than lying with
                // a success that started nothing.
                startSupervisorService()
                result.error("SERVICE_NOT_READY", "Supervisor service is starting; retry", null)
            } else {
                service.handleMethodCall(call, result)
            }
        }
    }

    override fun onDestroy() {
        // The engine is going away: the service must not push into a dead
        // messenger (and must not keep serving channel calls for it).
        SupervisorService.setPushChannel(null)
        super.onDestroy()
    }

    private fun startSupervisorService() {
        val intent = Intent(this, SupervisorService::class.java)
        // ContextCompat for foreground-service start rules on Android 12+.
        ContextCompat.startForegroundService(this, intent)
    }
}
