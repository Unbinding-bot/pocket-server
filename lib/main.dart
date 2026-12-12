import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pocket_server/src/catalog.dart';
import 'package:pocket_server/src/instance.dart';
import 'package:pocket_server/src/model/minecraft_version.dart';
import 'package:pocket_server/src/model/server_jar.dart';
import 'package:pocket_server/src/pipeline.dart';
import 'package:pocket_server/src/supervisor.dart';
import 'package:pocket_server/src/supervisor_channel.dart';
import 'package:pocket_server/widgets/installed_runtimes_screen.dart';
import 'package:pocket_server/widgets/server_creation_wizard.dart';
import 'package:pocket_server/widgets/world_backup_screen.dart';

void main() => runApp(const PocketServerApp());

class PocketServerApp extends StatelessWidget {
  const PocketServerApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'PocketServer',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.green),
        useMaterial3: true,
      ),
      home: const InstanceListScreen(),
    );
  }
}

/// Instance card showing a single server instance with live state badge and controls.
class InstanceCard extends StatelessWidget {
  final ServerInstance instance;
  final ServerState state;
  final VoidCallback? onStart;
  final VoidCallback? onStop;
  final VoidCallback? onBackup;
  final bool busy;

  /// Crash diagnostics (T5): the exit code and the last console lines of the
  /// failed run, rendered as state on the card itself — not a hidden log.
  final int? exitCode;
  final List<String> crashLines;

  const InstanceCard({
    required this.instance,
    required this.state,
    this.exitCode,
    this.crashLines = const [],
    this.onStart,
    this.onStop,
    this.onBackup,
    this.busy = false,
    super.key,
  });

  Color _stateColor(BuildContext context) {
    final color = Theme.of(context).colorScheme;
    return state == ServerState.running
        ? color.primary
        : state == ServerState.starting
        ? color.secondary
        : state == ServerState.crashed
        ? color.error
        : color.onSurfaceVariant;
  }

  String _stateLabel() {
    switch (state) {
      case ServerState.running:
        return 'RUNNING';
      case ServerState.starting:
        return 'STARTING';
      case ServerState.crashed:
        return 'CRASHED';
      case ServerState.stopped:
        return 'STOPPED';
    }
  }

  /// Crash summary as state: exit code plus the last console lines of the
  /// failed run. Empty when the instance has not crashed.
  String? _crashDetail() {
    if (state != ServerState.crashed) return null;
    final parts = <String>['exit code ${exitCode ?? 'unknown'}'];
    if (crashLines.isNotEmpty) {
      parts.add(crashLines.last);
    }
    return parts.join(' — ');
  }

  @override
  @override
  Widget build(BuildContext context) {
    final color = _stateColor(context);
    final crashDetail = _crashDetail();

    // Build trailing widgets list
    final trailingWidgets = <Widget>[];

    if (state == ServerState.running || state == ServerState.starting) {
      trailingWidgets.add(IconButton(
        icon: const Icon(Icons.stop),
        onPressed: busy ? null : onStop,
      ));
    } else {
      trailingWidgets.add(FilledButton.icon(
        onPressed: busy ? null : onStart,
        icon: const Icon(Icons.play_arrow),
        label: const Text('Start'),
      ));
    }

    trailingWidgets.add(const SizedBox(width: 4));

    if (onBackup != null) {
      trailingWidgets.add(IconButton(
        icon: const Icon(Icons.backup),
        tooltip: 'Backup World',
        onPressed: busy ? null : onBackup,
      ));
    }

    return Card(
      margin: const EdgeInsets.symmetric(vertical: 4, horizontal: 8),
      child: ListTile(
        title: Text(
          'MC ${instance.minecraftVersion} — ${instance.jdkMajor}',
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'State: ${_stateLabel()}',
              style: TextStyle(color: color, fontWeight: FontWeight.w500),
            ),
            if (crashDetail != null)
              Text(
                crashDetail,
                style: TextStyle(
                  color: color,
                  fontSize: 12,
                  fontFamily: 'monospace',
                ),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
          ],
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: trailingWidgets,
        ),
      ),
    );
  }
}

/// Discover existing server instances from the app support directory.
/// [catalog] may be null (before load); JDK majors then fall back to 8.
Future<List<ServerInstance>> _discoverInstances(
  MinecraftVersionCatalog? catalog,
) async {
  final docs = await getApplicationSupportDirectory();
  final instancesDirObj = Directory('${docs.path}/instances');

  if (!await instancesDirObj.exists()) return [];

  final instances = <ServerInstance>[];
  for (final dir in await instancesDirObj.list().toList()) {
    if (dir is! Directory) continue;
    // FIXED: Use trailing-slash-safe name extraction
    // (dir.uri.pathSegments.last is always "" for directory URIs ending in /)
    final dirName = dir.path.split(Platform.pathSeparator).last;
    if (dirName.startsWith('.') || dirName == 'lost+found') continue;

    // Resolve JDK major from catalog instead of hardcoding 8
    int jdkMajor = 8;
    try {
      final versionEntry = catalog?.find(dirName);
      if (versionEntry != null) jdkMajor = versionEntry.jdkMajor;
    } catch (_) {
      // Unparseable version directory name: fall back to JDK 8.
    }

    // A persisted runtime pin (GLOSSARY: Runtime pin) overrides the catalog
    // default — the pin survives app restarts; the catalog pin is only the
    // initial default.
    final storedPin = await ServerInstance.readRuntimePin(dir.path);
    if (storedPin != null) jdkMajor = storedPin;

    final hasJar = await File('${dir.path}/server.jar').exists();
    if (hasJar) {
      instances.add(
        ServerInstance(
          rootDir: dir.path,
          minecraftVersion: dirName,
          jdkMajor: jdkMajor,
        ),
      );
    }
  }
  return instances;
}

/// Instance list screen: discovers all instances, shows live state badges,
/// and starts/stops individual instances through the foreground service
/// supervisor (T6).
class InstanceListScreen extends StatefulWidget {
  const InstanceListScreen({super.key});

  @override
  State<InstanceListScreen> createState() => _InstanceListScreenState();
}

class _InstanceListScreenState extends State<InstanceListScreen> {
  MinecraftVersionCatalog? _catalog;
  String? _selectedVersion;
  String _status = 'idle';
  double _progress = 0;
  bool _busy = false;

  // Multiple-instance tracking. Keyed by instance rootDir (stable identity).
  List<ServerInstance> _instances = [];
  final Map<String, ServerState> _instanceStates = {};
  final Map<String, bool> _instanceBusy = {};
  final Map<String, int?> _instanceExitCodes = {};
  final Map<String, List<String>> _instanceConsoleLines = {};
  final Map<String, TextEditingController> _commandControllers = {};

  /// Console lines kept per instance in the UI (the service keeps its own
  /// history with the same limit for reconnects).
  static const int _consoleLineLimit = 200;

  // Channel client for foreground service communication (T6): the one path
  // to the supervisor — no in-process fallback (ADR-0007).
  late final SupervisorChannelClient _channelClient;
  StreamSubscription<ServiceState>? _serviceStateSubscription;
  StreamSubscription<SupervisorEvent>? _eventsSubscription;

  @override
  void initState() {
    super.initState();
    _setupChannelClient();
    _loadCatalog();
    _refreshInstances();
  }

  void _setupChannelClient() {
    final channel = MethodChannel(supervisorChannelName);
    final serviceChannel = MethodChannel(serviceChannelName);
    _channelClient = SupervisorChannelClient(
      channel: channel,
      serviceChannel: serviceChannel,
    );

    // Pushed lifecycle + console events from the service (T6).
    _eventsSubscription = _channelClient.events.listen(_onSupervisorEvent);

    // Service announcements: resync instance states when it starts.
    _serviceStateSubscription = _channelClient.serviceState().listen((state) {
      if (state == ServiceState.running) _refreshInstances();
    });
  }

  @override
  void dispose() {
    _serviceStateSubscription?.cancel();
    _eventsSubscription?.cancel();
    _channelClient.dispose();
    for (final controller in _commandControllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  /// Pushed console/state/exit events from the supervisor service (T6).
  void _onSupervisorEvent(SupervisorEvent event) {
    if (!mounted) return;
    switch (event) {
      case ConsoleLineEvent(:final instanceKey, :final line):
        setState(() {
          final lines = _instanceConsoleLines.putIfAbsent(
            instanceKey,
            () => [],
          );
          lines.add(line);
          if (lines.length > _consoleLineLimit) {
            lines.removeRange(0, lines.length - _consoleLineLimit);
          }
        });
      case StateChangedEvent(:final instanceKey, :final state):
        setState(() {
          _instanceStates[instanceKey] = state;
          _instanceBusy[instanceKey] = false;
          _status = '${_instanceName(instanceKey)}: ${state.name}';
        });
      case ExitEvent(:final instanceKey, :final exitCode):
        setState(() {
          _instanceExitCodes[instanceKey] = exitCode;
          _instanceBusy[instanceKey] = false;
        });
    }
  }

  /// Last path segment of an instance key, for status lines.
  String _instanceName(String key) => key.split(Platform.pathSeparator).last;

  bool _isInstanceActive(String key) {
    final state = _instanceStates[key];
    return state == ServerState.starting || state == ServerState.running;
  }

  /// Crash diagnostics for a card: the recorded console lines while the
  /// instance is crashed (the service pushes its own exit summary line too).
  List<String> _crashLinesFor(String key) {
    if (_instanceStates[key] != ServerState.crashed) return const [];
    return _instanceConsoleLines[key] ?? const [];
  }

  TextEditingController _commandControllerFor(String key) {
    return _commandControllers.putIfAbsent(key, TextEditingController.new);
  }

  Future<void> _loadCatalog() async {
    try {
      final catalog = await MinecraftVersionCatalog.loadFromBundle();
      setState(() {
        _catalog = catalog;
        _status = 'catalog loaded: ${catalog.versions.length} entries';
      });
    } catch (e) {
      setState(() => _status = 'catalog error: $e');
    }
  }

  /// Refresh instances and query their status from the service (T6).
  Future<void> _refreshInstances() async {
    if (!mounted) return;
    try {
      final instances = await _discoverInstances(_catalog);

      // Seed every discovered instance so the cards never dereference a
      // missing map entry (the old crash after Refresh), then query live
      // status from the service and pull console history for instances this
      // UI session has not been watching (the reconnect path, T6).
      for (final instance in instances) {
        _instanceBusy.putIfAbsent(instance.rootDir, () => false);
        _instanceConsoleLines.putIfAbsent(instance.rootDir, () => []);
        try {
          final status = await _channelClient.getStatus(instance.rootDir);
          _instanceStates[instance.rootDir] = status.state;
          _instanceExitCodes[instance.rootDir] = status.exitCode;
          final lines = _instanceConsoleLines[instance.rootDir]!;
          if (status.state != ServerState.stopped && lines.isEmpty) {
            final history = await _channelClient.consoleHistory(
              instance.rootDir,
            );
            if (history.isNotEmpty) {
              setState(() => _instanceConsoleLines[instance.rootDir] = history);
            }
          }
        } catch (e) {
          // If status query fails, assume stopped
          _instanceStates[instance.rootDir] = ServerState.stopped;
        }
      }

      if (!mounted) return;
      setState(() {
        _instances = instances;
        _instanceStates.removeWhere(
          (key, _) => !_instances.any((i) => i.rootDir == key),
        );
        _instanceBusy.removeWhere(
          (key, _) => !_instances.any((i) => i.rootDir == key),
        );
        _instanceExitCodes.removeWhere(
          (key, _) => !_instances.any((i) => i.rootDir == key),
        );
        _instanceConsoleLines.removeWhere(
          (key, _) => !_instances.any((i) => i.rootDir == key),
        );
        for (final key in _commandControllers.keys.toList()) {
          if (!_instances.any((i) => i.rootDir == key)) {
            _commandControllers.remove(key)?.dispose();
          }
        }
        _status = 'discovered ${instances.length} instance(s)';
      });
    } catch (e) {
      if (mounted) {
        setState(() => _status = 'refresh error: $e');
      }
    }
  }

  /// Start a single instance through the foreground service (T6).
  Future<void> _startInstance(ServerInstance instance) async {
    final key = instance.rootDir;
    if (!mounted) return;
    if (_instanceBusy[key] == true) return;
    setState(() {
      _instanceBusy[key] = true;
      _status = 'starting instance ${instance.minecraftVersion}…';
      // Fresh console for a fresh run (the service resets its history too).
      _instanceConsoleLines[key] = [];
    });

    try {
      final docs = await getApplicationSupportDirectory();
      final version = instance.minecraftVersion;
      final entry = _catalog?.find(version);

      if (entry == null) {
        if (!mounted) return;
        setState(() {
          _status = 'no catalog entry for ${instance.minecraftVersion}';
          _instanceBusy[key] = false;
        });
        return;
      }

      final jar = _catalog?.findServerJar(version);
      if (jar == null) {
        if (!mounted) return;
        setState(() {
          _status = 'no server jar in catalog for MC $version';
          _instanceBusy[key] = false;
        });
        return;
      }

      final runtimeDir = ServerInstance.runtimeDirFor(
        docs.path,
        entry.jdkMajor,
      );
      final javaBinary = await ServerInstance.resolveJavaBinary(runtimeDir);
      if (javaBinary == null) {
        if (!mounted) return;
        setState(() {
          _status = 'java launcher not found in $runtimeDir';
          _instanceBusy[key] = false;
        });
        return;
      }

      // Preflight: server.jar must exist before starting the JVM.
      if (!await File(instance.serverJarPath).exists()) {
        if (!mounted) return;
        setState(() {
          _status = 'server.jar missing for MC $version';
          _instanceBusy[key] = false;
        });
        return;
      }

      // T6: Start through the channel — the service is the only supervisor.
      await _channelClient.startInstance(
        instanceKey: key,
        command: instance.jvmArguments(javaBinary: javaBinary),
        workingDir: instance.rootDir,
        libraryDirs: ServerInstance.libraryDirsForJava(javaBinary),
      );

      if (!mounted) return;
      setState(() {
        // The service also pushes stateChanged(starting); seed only if that
        // push is still in flight.
        _instanceStates[key] ??= ServerState.starting;
        _status = 'JVM started — waiting for ready line';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _status = 'failed to start instance: $e';
        _instanceBusy[key] = false;
      });
    } finally {
      if (mounted) setState(() => _instanceBusy[key] = false);
    }
  }

  /// Stop a single instance through the foreground service (T6).
  Future<void> _stopInstance(ServerInstance instance) async {
    final key = instance.rootDir;
    if (!mounted) return;
    if (_instanceBusy[key] == true) return;
    setState(() {
      _instanceBusy[key] = true;
      _status = 'stopping instance ${instance.minecraftVersion}…';
    });

    try {
      // T6: Stop through the channel — the service writes "stop" to the
      // child's stdin; the pushed stateChanged/exit events finish the story.
      await _channelClient.stopInstance(key);
      if (!mounted) return;
      setState(() {
        _status = 'stop requested for ${instance.minecraftVersion}';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _status = 'failed to stop instance: $e';
      });
    } finally {
      if (mounted) setState(() => _instanceBusy[key] = false);
    }
  }

  /// Backup a single instance's world data.
  Future<void> _backupInstance(ServerInstance instance) async {
    if (!mounted) return;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (context) => WorldBackupScreen(instance: instance),
      ),
    );
  }

  /// Send a command to a running instance over the supervisor channel (T6).
  Future<void> _sendCommand(String instanceKey) async {
    final controller = _commandControllers[instanceKey];
    final command = controller?.text.trim() ?? '';
    if (command.isEmpty) return;
    try {
      await _channelClient.sendCommand(
        instanceKey: instanceKey,
        command: command,
      );
      controller?.clear();
    } catch (e) {
      if (!mounted) return;
      setState(() => _status = 'command failed: $e');
    }
  }

  /// Show the 4-step creation wizard dialog.
  void _showCreationWizard() {
    final catalog = _catalog;
    final selectedVersion = _selectedVersion;
    if (catalog == null || selectedVersion == null) return;

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) => ServerCreationWizard(
        catalog: catalog,
        selectedVersion: selectedVersion,
        onVersionAccepted: (version) => _createAndStart(version),
      ),
    );
  }

  /// Create a brand-new instance (Tier-2 acquisition + EULA) and start it
  /// through the foreground service (T6).
  Future<void> _createAndStart(String version) async {
    final catalog = _catalog;
    if (catalog == null || _busy) return;

    final entry = catalog.find(version);
    final jar = catalog.findServerJar(version);
    if (jar == null) {
      setState(() => _status = 'no server jar in catalog for MC $version');
      return;
    }

    setState(() {
      _busy = true;
      _progress = 0;
      _status = 'starting Tier-2 sequence…';
    });

    try {
      await _acquireAllLegacy(entry, jar);

      final docs = await getApplicationSupportDirectory();
      final instanceDir = ServerInstance.instanceDirFor(docs.path, version);
      final instance = ServerInstance(
        rootDir: instanceDir,
        minecraftVersion: version,
        jdkMajor: entry.jdkMajor,
      );

      final existing = _instanceStates[instanceDir];
      if (existing == ServerState.running || existing == ServerState.starting) {
        if (!mounted) return;
        setState(() => _status = 'MC $version is already running');
        return;
      }

      setState(() => _status = 'accepting EULA…');
      await instance.acceptEula();

      final runtimeDir = ServerInstance.runtimeDirFor(
        docs.path,
        entry.jdkMajor,
      );
      final javaBinary = await ServerInstance.resolveJavaBinary(runtimeDir);
      if (javaBinary == null) {
        if (!mounted) return;
        setState(() => _status = 'java launcher not found in $runtimeDir');
        return;
      }

      setState(() {
        _status = 'starting JVM child process…';
        // Fresh console for a fresh run (the service resets its history too).
        _instanceConsoleLines[instanceDir] = [];
      });

      // T6: Start through the channel — the service is the only supervisor.
      await _channelClient.startInstance(
        instanceKey: instanceDir,
        command: instance.jvmArguments(javaBinary: javaBinary),
        workingDir: instanceDir,
        libraryDirs: ServerInstance.libraryDirsForJava(javaBinary),
      );

      if (!mounted) return;
      setState(() {
        _instanceStates[instanceDir] ??= ServerState.starting;
        _status = 'JVM started — waiting for ready line';
      });
      // Pick up the freshly created instance dir as a card.
      await _refreshInstances();
    } on InsufficientSpaceException catch (e) {
      setState(() => _status = 'disk: $e');
    } on ChecksumMismatchException catch (e) {
      setState(() => _status = 'checksum: $e');
    } catch (e) {
      setState(() => _status = 'failed: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _acquireAllLegacy(VersionData entry, ServerJarData jar) async {
    final docs = await getApplicationSupportDirectory();
    final runtimeDir = ServerInstance.runtimeDirFor(docs.path, entry.jdkMajor);

    setState(() {
      _status = 'acquiring jdk${entry.jdkMajor} for MC $_selectedVersion…';
      _progress = 0;
    });

    await _acquireComponentLegacy(
      url: entry.mirror,
      sha512Hash: entry.sha512,
      targetDir: runtimeDir,
      installMarker: '$runtimeDir/.installed',
      onProgress: (p) => setState(() => _progress = p),
    );

    setState(() {
      _status = 'acquiring vanilla server.jar…';
      _progress = 0;
    });

    await _acquireFileLegacy(
      url: jar.url,
      sha1Hash: jar.sha1,
      targetPath:
          '${ServerInstance.instanceDirFor(docs.path, _selectedVersion!)}/server.jar',
      onProgress: (p) => setState(() => _progress = p),
    );
  }

  Future<void> _acquireComponentLegacy({
    required String url,
    required String sha512Hash,
    required String targetDir,
    required String installMarker,
    required Function(double) onProgress,
  }) async {
    // Real pipeline: acquireComponent from pipeline.dart handles download → SHA-512 → extraction → marker
    await acquireComponent(
      url: url,
      sha512Hash: sha512Hash,
      targetDir: targetDir,
      installMarker: installMarker,
      onProgress: onProgress,
    );
    onProgress(1.0);
  }

  Future<void> _acquireFileLegacy({
    required String url,
    required String sha1Hash,
    required String targetPath,
    required Function(double) onProgress,
  }) async {
    // Real pipeline: acquireFile from pipeline.dart handles download → SHA-1 → marker
    await acquireFile(
      url: url,
      sha1Hash: sha1Hash,
      targetPath: targetPath,
      onProgress: onProgress,
    );
    onProgress(1.0);
  }

  @override
  Widget build(BuildContext context) {
    final catalog = _catalog;

    return Scaffold(
      appBar: AppBar(
        title: const Text('PocketServer'),
        actions: [
          IconButton(
            icon: const Icon(Icons.memory),
            tooltip: 'Installed Runtimes',
            onPressed: () {
              Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (context) => const InstalledRuntimesScreen(),
                ),
              );
            },
          ),
          if (_instances.isNotEmpty)
            IconButton(
              icon: const Icon(Icons.backup),
              tooltip: 'Backup World',
              onPressed: () {
                // Backup the first instance (or user could select which one)
                final instance = _instances.first;
                Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (context) => WorldBackupScreen(instance: instance),
                  ),
                );
              },
            ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _refreshInstances,
        child: SingleChildScrollView(
          // FIXED: Add physics to enable RefreshIndicator with short content
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Status bar
              if (_status.isNotEmpty) ...[
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Text(
                    _busy && _progress > 0
                        ? '$_status (${(_progress * 100).toStringAsFixed(0)}%)'
                        : _status,
                    style: const TextStyle(fontSize: 12),
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],

              // Version selector (only show if catalog loaded)
              if (catalog != null) ...[
                const SizedBox(height: 8),
                DropdownButtonFormField<String>(
                  initialValue: _selectedVersion,
                  decoration: const InputDecoration(
                    labelText: 'Minecraft version',
                    border: OutlineInputBorder(),
                  ),
                  items: [
                    for (final v in catalog.versions.keys.toList()..sort())
                      DropdownMenuItem(
                        value: '$v',
                        child: Text(
                          'MC $v → JDK ${catalog.versions[v]!.jdkMajor}',
                        ),
                      ),
                  ],
                  onChanged: _busy
                      ? null
                      : (v) => setState(() => _selectedVersion = v),
                ),
                const SizedBox(height: 12),
              ],

              // Action buttons row
              Row(
                children: [
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: _busy
                          ? null
                          : _selectedVersion == null
                          ? null
                          : () => _showCreationWizard(),
                      icon: _busy
                          ? const SizedBox.square(
                              dimension: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.create),
                      label: Text(_busy ? 'Working…' : 'Create Wizard'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: FilledButton.tonalIcon(
                      onPressed: _busy ? null : _refreshInstances,
                      icon: const Icon(Icons.refresh),
                      label: const Text('Refresh'),
                    ),
                  ),
                ],
              ),

              const SizedBox(height: 16),

              // Instance list header
              const Text(
                'Server Instances',
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),

              // Instance cards
              if (_instances.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(16),
                  child: Text(
                    'No instances found. Tap "Create Wizard" to set up a new server.',
                    style: TextStyle(color: Colors.grey),
                  ),
                )
              else
                for (final instance in _instances)
                  InstanceCard(
                    instance: instance,
                    state:
                        _instanceStates[instance.rootDir] ??
                        ServerState.stopped,
                    exitCode: _instanceExitCodes[instance.rootDir],
                    crashLines: _crashLinesFor(instance.rootDir),
                    onStart: () => _startInstance(instance),
                    onStop: () => _stopInstance(instance),
                    onBackup: () => _backupInstance(instance),
                    busy: _instanceBusy[instance.rootDir] ?? false,
                  ),

              // Live console + command input for each running instance (T6):
              // lines stream over the supervisor channel; a reopened app
              // reconnects through consoleHistory in _refreshInstances.
              for (final instance in _instances)
                if (_isInstanceActive(instance.rootDir))
                  _consolePanelFor(instance),
            ],
          ),
        ),
      ),
    );
  }

  /// Console view + command input for one active instance, fed by the
  /// supervisor channel's consoleLine pushes.
  Widget _consolePanelFor(ServerInstance instance) {
    final key = instance.rootDir;
    final lines = _instanceConsoleLines[key] ?? const <String>[];
    final controller = _commandControllerFor(key);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 8),
        Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: Text(
            'Console — ${instance.minecraftVersion}',
            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500),
          ),
        ),
        SizedBox(
          height: 200,
          child: Container(
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(8),
            ),
            padding: const EdgeInsets.all(8),
            child: lines.isEmpty
                ? const Center(
                    child: Text(
                      'waiting for output…',
                      style: TextStyle(fontSize: 11),
                    ),
                  )
                : ListView.builder(
                    // Newest line at the bottom edge, scrolled into view.
                    reverse: true,
                    itemCount: lines.length,
                    itemBuilder: (context, i) => Text(
                      lines[lines.length - 1 - i],
                      style: const TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 11,
                      ),
                    ),
                  ),
          ),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: controller,
                decoration: const InputDecoration(
                  hintText: 'server command (e.g. stop, say hi)',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
                onSubmitted: (_) => _sendCommand(key),
              ),
            ),
            const SizedBox(width: 8),
            IconButton.filled(
              onPressed: () => _sendCommand(key),
              icon: const Icon(Icons.send),
            ),
          ],
        ),
      ],
    );
  }
}
