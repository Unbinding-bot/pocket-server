// lib/services/native_java_executor.dart
import 'package:flutter/services.dart';
import 'package:pocket_server/services/debug_logger.dart';
import 'package:pocket_server/services/file_system_service.dart';
import 'dart:io';

/// Native Java executor that bypasses noexec restrictions
/// Uses Android NDK to load Java as a library
class NativeJavaExecutor {
  static final NativeJavaExecutor _instance = NativeJavaExecutor._internal();
  factory NativeJavaExecutor() => _instance;
  NativeJavaExecutor._internal();

  static const _platform = MethodChannel('com.pocket_server/native_launcher');
  final _logger = DebugLogger();
  final _fs = FileSystemService();

  bool? _isAvailable;

  /// Execute Java with arguments using native launcher
  /// Returns ProcessResult-like object with stdout, stderr, exitCode
  Future<JavaExecutionResult> executeJava(List<String> args, {
    String? workingDirectory,
    Map<String, String>? environment,
  }) async {
    try {
      // Ensure file system is initialized
      if (!_fs.isInitialized) {
        await _fs.initialize();
      }

      final javaHome = _fs.getPath('java_jdk');
      _logger.info("Executing Java via native launcher");
      _logger.info("Java Home: $javaHome");
      _logger.info("Arguments: ${args.join(' ')}");

      if (workingDirectory != null) {
        _logger.info("Working directory: $workingDirectory");
      }

      final result = await _platform.invokeMethod('executeJava', {
        'javaHome': javaHome,
        'args': args,
        'workingDirectory': workingDirectory,
        'environment': environment ?? {},
      });

      final exitCode = result['exitCode'] as int;
      final stdout = result['stdout'] as String? ?? '';
      final stderr = result['stderr'] as String? ?? '';

      _logger.info("Java execution completed with exit code: $exitCode");
      
      if (stdout.isNotEmpty) {
        _logger.info("STDOUT: $stdout");
      }
      if (stderr.isNotEmpty) {
        _logger.info("STDERR: $stderr");
      }

      return JavaExecutionResult(
        exitCode: exitCode,
        stdout: stdout,
        stderr: stderr,
      );
    } catch (e) {
      _logger.error("Native Java execution failed: $e");
      rethrow;
    }
  }

  /// Get Java version using native launcher
  Future<String> getJavaVersion() async {
    try {
      if (!_fs.isInitialized) {
        await _fs.initialize();
      }

      final javaHome = _fs.getPath('java_jdk');
      
      final String version = await _platform.invokeMethod('getJavaVersion', {
        'javaHome': javaHome,
      });

      _logger.success("Java version: $version");
      return version;
    } catch (e) {
      _logger.error("Failed to get Java version: $e");
      
      // Fallback: try executing java -version
      try {
        final result = await executeJava(['-version']);
        if (result.exitCode == 0) {
          // Java prints version to stderr
          final versionLine = result.stderr.split('\n').first;
          return versionLine;
        }
      } catch (_) {}
      
      return "Unknown";
    }
  }

  /// Test if native launcher is available
  Future<bool> isAvailable() async {
    if (_isAvailable != null) {
      return _isAvailable!;
    }

    try {
      await _platform.invokeMethod('ping');
      _isAvailable = true;
      _logger.success("Native launcher is available");
      return true;
    } catch (e) {
      _isAvailable = false;
      _logger.warning("Native launcher not available: $e");
      return false;
    }
  }

  /// Execute Java and capture output in real-time
  /// Useful for long-running processes like Minecraft server
  Stream<String> executeJavaStreaming(List<String> args, {
    String? workingDirectory,
    Map<String, String>? environment,
  }) async* {
    try {
      if (!_fs.isInitialized) {
        await _fs.initialize();
      }

      final javaHome = _fs.getPath('java_jdk');
      
      // Use event channel for streaming output
      const eventChannel = EventChannel('com.pocket_server/java_output');
      
      // Start execution
      _platform.invokeMethod('executeJavaStreaming', {
        'javaHome': javaHome,
        'args': args,
        'workingDirectory': workingDirectory,
        'environment': environment ?? {},
      });

      // Stream output
      await for (var event in eventChannel.receiveBroadcastStream()) {
        yield event.toString();
      }
    } catch (e) {
      _logger.error("Streaming Java execution failed: $e");
      yield 'ERROR: $e';
    }
  }

  /// Stop a running Java process
  Future<bool> stopJava() async {
    try {
      await _platform.invokeMethod('stopJava');
      _logger.info("Java process stopped");
      return true;
    } catch (e) {
      _logger.error("Failed to stop Java: $e");
      return false;
    }
  }
}

/// Result of Java execution
class JavaExecutionResult {
  final int exitCode;
  final String stdout;
  final String stderr;

  JavaExecutionResult({
    required this.exitCode,
    required this.stdout,
    required this.stderr,
  });

  bool get success => exitCode == 0;

  @override
  String toString() {
    return 'JavaExecutionResult(exitCode: $exitCode, stdout: ${stdout.length} chars, stderr: ${stderr.length} chars)';
  }
}