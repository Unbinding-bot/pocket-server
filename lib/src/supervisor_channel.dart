import 'dart:async';
import 'dart:developer' as developer;

import 'package:flutter/services.dart';
import 'package:pocket_server/src/supervisor.dart';

/// Channel name for supervisor service communication.
const String supervisorChannelName = 'pocket_server/supervisor';

/// Channel name for service lifecycle (main activity <-> service).
const String serviceChannelName = 'pocket_server/service';

/// One event pushed by the native supervisor over the supervisor channel.
///
/// The service sends `consoleLine` {instanceKey, line}, `stateChanged`
/// {instanceKey, state} and `exit` {instanceKey, exitCode} (the contract
/// pinned by test/supervisor_channel_test.dart).
sealed class SupervisorEvent {
  final String instanceKey;
  SupervisorEvent({required this.instanceKey});
}

/// One console line from the supervised server process.
class ConsoleLineEvent extends SupervisorEvent {
  final String line;
  ConsoleLineEvent({required super.instanceKey, required this.line});
}

/// A lifecycle transition (stopped / starting / running / crashed).
class StateChangedEvent extends SupervisorEvent {
  final ServerState state;
  StateChangedEvent({required super.instanceKey, required this.state});
}

/// The process ended with the given exit code (emitted after the matching
/// stateChanged to stopped/crashed).
class ExitEvent extends SupervisorEvent {
  final int exitCode;
  ExitEvent({required super.instanceKey, required this.exitCode});
}

/// Channel communication wrapper for the foreground service supervisor.
/// T6: The supervisor runs in a foreground service (same process, ADR-0007);
/// the UI talks to it via MethodChannel. This class provides a typed client
/// interface plus broadcast streams for the service's push events.
class SupervisorChannelClient {
  final MethodChannel _channel;
  final MethodChannel _serviceChannel;
  final StreamController<ServiceState> _serviceStateController;
  final StreamController<SupervisorEvent> _eventController;
  bool _disposed = false;

  SupervisorChannelClient({
    required MethodChannel channel,
    required MethodChannel serviceChannel,
    StreamController<ServiceState>? serviceStateController,
    StreamController<SupervisorEvent>? eventController,
  }) : _channel = channel,
       _serviceChannel = serviceChannel,
       _serviceStateController =
           serviceStateController ?? StreamController.broadcast(),
       _eventController = eventController ?? StreamController.broadcast() {
    // Set up handlers for push events from the service.
    _channel.setMethodCallHandler(_handleMethodCall);
    _setupServiceStateListener();
  }

  void _setupServiceStateListener() {
    _serviceChannel.setMethodCallHandler((call) async {
      try {
        if (call.method == 'serviceState') {
          final isRunning = call.arguments as bool;
          _serviceStateController.add(
            isRunning ? ServiceState.running : ServiceState.stopped,
          );
        }
      } catch (e, stack) {
        // Channel error - service may be disconnected. Log but don't crash.
        developer.log('Service state listener error: $e', stackTrace: stack);
      }
      return null;
    });
  }

  /// Stream of service running state.
  Stream<ServiceState> serviceState() => _serviceStateController.stream;

  /// All push events from the supervisor (console lines, state changes,
  /// exits), regardless of instance. Filter by [SupervisorEvent.instanceKey]
  /// for a per-instance view.
  Stream<SupervisorEvent> get events => _eventController.stream;

  /// Stream of console lines pushed from the service for [instanceKey].
  Stream<String> consoleLines(String instanceKey) {
    return events
        .where(
          (event) =>
              event is ConsoleLineEvent && event.instanceKey == instanceKey,
        )
        .cast<ConsoleLineEvent>()
        .map((event) => event.line);
  }

  /// Stream of state changes pushed from the service for [instanceKey].
  Stream<ServerState> stateChanges(String instanceKey) {
    return events
        .where(
          (event) =>
              event is StateChangedEvent && event.instanceKey == instanceKey,
        )
        .cast<StateChangedEvent>()
        .map((event) => event.state);
  }

  /// Parse state name from native code, returning null for unknown values.
  ServerState? _parseState(String stateName) {
    try {
      return ServerState.values.byName(stateName);
    } catch (e) {
      return null;
    }
  }

  Future<dynamic> _handleMethodCall(MethodCall call) async {
    switch (call.method) {
      case 'consoleLine':
        final args = call.arguments as Map<Object?, Object?>?;
        final instanceKey = args?['instanceKey'] as String?;
        final line = args?['line'] as String?;
        if (instanceKey != null && line != null) {
          _eventController.add(
            ConsoleLineEvent(instanceKey: instanceKey, line: line),
          );
        }
      case 'stateChanged':
        final args = call.arguments as Map<Object?, Object?>?;
        final instanceKey = args?['instanceKey'] as String?;
        final stateName = args?['state'] as String?;
        if (instanceKey != null && stateName != null) {
          try {
            final state = ServerState.values.byName(stateName);
            _eventController.add(
              StateChangedEvent(instanceKey: instanceKey, state: state),
            );
          } catch (e) {
            // Unknown state from native code - log and skip
            // (should never happen if native code is correct)
          }
        }
      case 'exit':
        final args = call.arguments as Map<Object?, Object?>?;
        final instanceKey = args?['instanceKey'] as String?;
        final exitCode = args?['exitCode'] as int?;
        if (instanceKey != null && exitCode != null) {
          _eventController.add(
            ExitEvent(instanceKey: instanceKey, exitCode: exitCode),
          );
        }
    }
    return null;
  }

  /// Start an instance through the supervisor service.
  Future<void> startInstance({
    required String instanceKey,
    required List<String> command,
    required String workingDir,
    List<String> libraryDirs = const [],
  }) async {
    // Ensure service is running before starting instance.
    await startForegroundService();
    await _channel.invokeMethod('start', {
      'instanceKey': instanceKey,
      'command': command,
      'workingDir': workingDir,
      'libraryDirs': libraryDirs,
    });
  }

  /// Stop an instance through the supervisor service.
  Future<void> stopInstance(String instanceKey) async {
    await _channel.invokeMethod('stop', {'instanceKey': instanceKey});
  }

  /// Send a command to a running instance.
  Future<void> sendCommand({
    required String instanceKey,
    required String command,
  }) async {
    await _channel.invokeMethod('sendCommand', {
      'instanceKey': instanceKey,
      'command': command,
    });
  }

  /// Get the current status of an instance.
  Future<InstanceStatus> getStatus(String instanceKey) async {
    final result = await _channel.invokeMethod<Map<String, dynamic>>('status', {
      'instanceKey': instanceKey,
    });
    return InstanceStatus(
      state: _parseState(result!['state'] as String) ?? ServerState.stopped,
      exitCode: result['exitCode'] as int?,
      isRunning: result['isRunning'] as bool,
    );
  }

  /// Fetch the service-side console history for [instanceKey] (kept natively
  /// so a reopened UI can catch up on lines pushed while it was away).
  Future<List<String>> consoleHistory(String instanceKey) async {
    final result = await _channel.invokeMethod<List<dynamic>>(
      'consoleHistory',
      {'instanceKey': instanceKey},
    );
    return result?.cast<String>() ?? const <String>[];
  }

  /// Start the foreground service via Activity.
  Future<void> startForegroundService() async {
    try {
      await _serviceChannel.invokeMethod('startService');
    } catch (e) {
      // Service might already be running
    }
  }

  /// Stop the foreground service via Activity.
  Future<void> stopForegroundService() async {
    try {
      await _serviceChannel.invokeMethod('stopService');
    } catch (e) {
      // Service might already be stopped
    }
  }

  /// Detach from both channels and close the event controllers. Idempotent:
  /// closing an already-closed controller would throw on a second call.
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _channel.setMethodCallHandler(null);
    _serviceChannel.setMethodCallHandler(null);
    _serviceStateController.close();
    _eventController.close();
  }
}

/// Service running state.
enum ServiceState { stopped, running }

/// Status result from the supervisor service.
class InstanceStatus {
  final ServerState state;
  final int? exitCode;
  final bool isRunning;

  InstanceStatus({
    required this.state,
    required this.exitCode,
    required this.isRunning,
  });
}
