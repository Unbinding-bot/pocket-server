import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:pocket_server/src/instance.dart';

/// Lifecycle state of a supervised server instance (GLOSSARY: lifecycle —
/// stopped / starting / running / crashed).
enum ServerState { stopped, starting, running, crashed }

/// The app's supervisor role (GLOSSARY/ADR-0002): starts the bionic JVM as a
/// child process — execve, never dlopen — streams its console output, feeds
/// it commands over stdin, and records its exit.
///
/// Console lines arrive on [output] (a broadcast stream; merged stdout+stderr,
/// since the vanilla server logs to both). State transitions arrive on
/// [stateChanged]. `stop` is the clean-shutdown command: sent to stdin, then
/// awaited on the process exit.
class ServerSupervisor {
  ServerSupervisor({
    required this.instance,
    this.onLine,
    this.readyPattern,
    this.consoleHistoryLimit = 200,
  });

  final ServerInstance instance;

  /// Called for every console line the server emits (stdout ∪ stderr, in
  /// arrival order). Runs on the UI isolate; keep subscribers fast.
  final void Function(String line)? onLine;

  /// Console line marking the ready line (GLOSSARY: lifecycle). When a line
  /// matches while the instance is [ServerState.starting], it transitions to
  /// [ServerState.running]; matching lines after any state change are inert.
  /// Null (default): no ready detection — the instance stays `starting` until
  /// it exits, which is right for stand-ins that have no meaningful ready
  /// line but wrong for the real server.
  final RegExp? readyPattern;

  /// How many recent console lines [recentConsoleLines] keeps. The crash view
  /// renders these as instance state (T5); the full stream stays on [output].
  final int consoleHistoryLimit;

  Process? _process;
  ServerState _state = ServerState.stopped;
  int? _exitCode;
  final List<String> _consoleHistory = <String>[];

  final _outputController = StreamController<String>.broadcast();
  final _stateController = StreamController<ServerState>.broadcast();

  ServerState get state => _state;

  /// Exit code of the last run: null while running/never-run; the value the
  /// JVM exited with otherwise (0 on clean `stop`, non-zero on crash).
  int? get exitCode => _exitCode;

  /// The most recent [consoleHistoryLimit] console lines, oldest first.
  /// Unmodifiable: the crash view renders this as instance state (T5 — crash
  /// captures exit code and the last console lines, not a hidden log).
  List<String> get recentConsoleLines => List.unmodifiable(
    _consoleHistory.length <= consoleHistoryLimit
        ? _consoleHistory
        : _consoleHistory.sublist(_consoleHistory.length - consoleHistoryLimit),
  );

  /// All console output, broadcast so UI and future log persistence can both
  /// subscribe without stealing from each other.
  Stream<String> get output => _outputController.stream;

  /// State-change notifications (stopped → starting → running → stopped|crashed).
  Stream<ServerState> get stateChanged => _stateController.stream;

  /// True while the child JVM is alive (starting or running).
  bool get isRunning => _process != null;

  /// Start the child process. Throws [StateError] if already running.
  ///
  /// [command] is the full argv, element 0 the executable — for the real
  /// server that is [ServerInstance.jvmArguments] (the bionic launcher plus
  /// JVM flags, ADR-0002: execve, never dlopen); tests may pass any stand-in.
  /// [workingDir] is the instance directory the server runs in;
  /// [libraryDirs] become LD_LIBRARY_PATH so the launcher finds libjvm.so
  /// across JDK generations.
  Future<void> start({
    required List<String> command,
    required String workingDir,
    List<String> libraryDirs = const [],
  }) async {
    if (isRunning) throw StateError('Instance is already running');
    if (!await File(instance.serverJarPath).exists()) {
      throw StateError('server.jar not present in ${instance.rootDir}');
    }

    _exitCode = null;
    _consoleHistory.clear();
    _setState(ServerState.starting);

    try {
      final process = await Process.start(
        command.first,
        command.sublist(1),
        workingDirectory: workingDir,
        environment: {
          'LD_LIBRARY_PATH': libraryDirs.join(':'),
          'HOME': workingDir,
        },
        // Console streams are piped (default), stdin is writable: the command
        // feed. There is no terminal emulation — the vanilla server doesn't
        // need one with `nogui`.
        mode: ProcessStartMode.normal,
      );
      _process = process;
    } on ProcessException {
      _setState(ServerState.crashed);
      rethrow;
    }

    final process = _process!;

    // stdout and stderr merged in arrival order — the vanilla server writes
    // its log to stdout but exceptions to stderr, and both belong in the one
    // console view.
    unawaited(_pump(process.stdout));
    unawaited(_pump(process.stderr));

    // Record the exit whenever it comes. A clean `stop` gives 0; anything
    // else surfaces as crashed with the code preserved for the UI.
    unawaited(
      process.exitCode.then((code) {
        _process = null;
        _exitCode = code;
        _setState(code == 0 ? ServerState.stopped : ServerState.crashed);
        _onLine('--- process exited with code $code ---');
      }),
    );
  }

  /// Feed one command line to the server's stdin (e.g. `stop`, `say hi`).
  /// Silently ignored when nothing is running — the UI can call this from any
  /// button without a state precheck. A write to an already-dead child (broken
  /// pipe) is swallowed: the exit listener reports the crash, and the write
  /// failure carries no extra information.
  Future<void> sendCommand(String command) async {
    final process = _process;
    if (process == null) return;
    try {
      process.stdin.writeln(command);
      await process.stdin.flush();
    } on SocketException {
      // Child died between the null-check and the write; exit listener owns
      // the failure report.
    }
  }

  /// Clean shutdown: send `stop` and wait for the child to exit. Resolves
  /// with the exit code. Safe to call when not running (returns null).
  Future<int?> stop() async {
    final process = _process;
    if (process == null) return _exitCode;
    await sendCommand('stop');
    // The exit listener finalizes state; we only await its completion here.
    return process.exitCode;
  }

  /// Force-kill for pathological cases (e.g. `stop` ignored for too long).
  /// v1 UI does not expose this; kept for the foreground service's watchdog.
  Future<void> kill() async {
    _process?.kill();
  }

  /// Re-pin this instance to a different JDK major (GLOSSARY: Runtime pin).
  ///
  /// Refused while the child is alive — the JVM already loaded its class
  /// libraries; a pin swap mid-run would only take effect after a restart and
  /// mislead the operator about what is actually executing. While stopped,
  /// persists the pin and returns a new [ServerInstance] carrying it (the
  /// existing object's fields are final); the caller swaps its reference.
  Future<ServerInstance> changeRuntimePin(int jdkMajor) async {
    if (isRunning) {
      throw StateError(
        'Cannot change the runtime pin while the instance is running — '
        'stop ${instance.minecraftVersion} first (it is currently running '
        'on JDK ${instance.jdkMajor}).',
      );
    }
    await ServerInstance.writeRuntimePin(instance.rootDir, jdkMajor);
    return ServerInstance(
      rootDir: instance.rootDir,
      minecraftVersion: instance.minecraftVersion,
      jdkMajor: jdkMajor,
    );
  }

  Future<void> _pump(Stream<List<int>> stream) async {
    await for (final chunk in stream) {
      final text = utf8.decode(chunk, allowMalformed: true);
      for (final line in text.split('\n')) {
        if (line.isNotEmpty) _onLine(line);
      }
    }
  }

  void _onLine(String line) {
    _consoleHistory.add(line);
    if (_consoleHistory.length > consoleHistoryLimit) {
      _consoleHistory.removeRange(
        0,
        _consoleHistory.length - consoleHistoryLimit,
      );
    }
    onLine?.call(line);
    if (!_outputController.isClosed) _outputController.add(line);
    final pattern = readyPattern;
    if (pattern != null &&
        _state == ServerState.starting &&
        pattern.hasMatch(line)) {
      _setState(ServerState.running);
    }
  }

  void _setState(ServerState s) {
    _state = s;
    if (!_stateController.isClosed) _stateController.add(s);
  }

  /// Close the streams. The supervisor is per-run; dispose after a crash or
  /// clean stop before starting a new one.
  Future<void> dispose() async {
    await _outputController.close();
    await _stateController.close();
  }
}
