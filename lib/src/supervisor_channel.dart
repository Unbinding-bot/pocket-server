import 'dart:async';

import 'package:flutter/services.dart';
import 'package:pocket_server/src/instance.dart';
import 'package:pocket_server/src/supervisor.dart';

/// Channel name for supervisor service communication.
const String supervisorChannelName = 'pocket_server/supervisor';

/// Channel name for service lifecycle (main activity <-> service).
const String serviceChannelName = 'pocket_server/service';

/// Channel communication wrapper for the foreground service supervisor.
/// T6: The supervisor runs in a foreground service; the UI talks to it via
/// MethodChannel. This class provides a typed client interface.
class SupervisorChannelClient {
  final MethodChannel _channel;
  final MethodChannel _serviceChannel;
  final StreamController<ServiceState> _serviceStateController;

  SupervisorChannelClient({
    required MethodChannel channel,
    required MethodChannel serviceChannel,
    StreamController<ServiceState>? serviceStateController,
  }) : _channel = channel,
       _serviceChannel = serviceChannel,
       _serviceStateController =
           serviceStateController ?? StreamController.broadcast(),
       super() {
    // Set up handler for service state push events from the service
    _channel.setMethodCallHandler(_handleMethodCall);
    _setupServiceStateListener();
  }

  void _setupServiceStateListener() {
    _serviceChannel.setMethodCallHandler((call) async {
      if (call.method == 'serviceState') {
        final isRunning = call.arguments as bool;
        _serviceStateController.add(
          isRunning ? ServiceState.running : ServiceState.stopped,
        );
      }
      return null;
    });
  }

  /// Stream of service running state.
  Stream<ServiceState> serviceState() => _serviceStateController.stream;

  /// Stream of console lines pushed from the service.
  /// TODO: Implement when EventChannel is added
  Stream<String> consoleLines(String instanceKey) {
    // For now, return an empty stream - push events will be handled via EventChannel in a future update
    return const Stream<String>.empty();
  }

  /// Stream of state changes pushed from the service.
  /// TODO: Implement when EventChannel is added
  Stream<ServerState> stateChanges(String instanceKey) {
    // For now, return an empty stream - push events will be handled via EventChannel in a future update
    return const Stream<ServerState>.empty();
  }

  Future<dynamic> _handleMethodCall(MethodCall call) async {
    // Handle responses from the service (push events)
    // For now, just acknowledge - EventChannel will be used for streaming data
    return null;
  }

  /// Start an instance through the supervisor service.
  Future<void> startInstance({
    required String instanceKey,
    required List<String> command,
    required String workingDir,
    List<String> libraryDirs = const [],
  }) async {
    // Ensure service is running before starting instance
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
      state: ServerState.values.byName(result!['state'] as String),
      exitCode: result['exitCode'] as int?,
      isRunning: result['isRunning'] as bool,
    );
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

  void dispose() {
    _serviceStateController.close();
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

/// Extension on ServerInstance for channel communication.
extension ServerInstanceChannelExtension on ServerInstance {
  /// Build the command for the JVM process.
  List<String> buildJvmCommand(String javaBinary) {
    return jvmArguments(javaBinary: javaBinary);
  }
}
