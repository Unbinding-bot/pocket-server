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
  Widget build(BuildContext context) {
    final color = _stateColor(context);
    final crashDetail = _crashDetail();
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
        trailing:
            (state == ServerState.running || state == ServerState.starting)
            ? IconButton(
                icon: const Icon(Icons.stop),
                onPressed: busy ? null : onStop,
              )
            : FilledButton.icon(
                onPressed: busy ? null : onStart,
                icon: const Icon(Icons.play_arrow),
                label: const Text('Start'),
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
/// and allows starting/stopping individual instances while maintaining
/// the existing single-instance debug capability.
/// T6: Uses MethodChannel to communicate with foreground service supervisor.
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

  // Single-instance debug supervisor (legacy capability)
  ServerSupervisor? _supervisor;
  final List<String> _console = [];
  final TextEditingController _commandController = TextEditingController();

  // Multiple-instance tracking. Keyed by instance rootDir (stable identity).
  List<ServerInstance> _instances = [];
  final Map<String, ServerState> _instanceStates = {};
  final Map<String, bool> _instanceBusy = {};
  final Map<String, int?> _instanceExitCodes = {};
  final Map<String, List<String>> _instanceCrashLines = {};

  // Channel client for foreground service communication
  late final SupervisorChannelClient _channelClient;
  StreamSubscription<ServiceState>? _serviceStateSubscription;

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

    // Listen for service state changes
    _serviceStateSubscription = _channelClient.serviceState().listen((state) {
      // Service state changes - may need to refresh instances
    });
  }

  @override
  void dispose() {
    _serviceStateSubscription?.cancel();
    _channelClient.dispose();
    _supervisor?.dispose();
    _commandController.dispose();
    super.dispose();
  }

  /// Callback for console output from legacy supervisor.
  void _onConsoleLine(String line) {
    if (!mounted) return;
    setState(() {
      _console.add(line);
    });
  }

  /// Callback for state changes from legacy supervisor.
  void _onStateChanged(ServerState state) {
    if (!mounted) return;
    setState(() {
      _status = 'server state: ${state.name}';
    });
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

  /// Refresh instances and query their status from the service.
  Future<void> _refreshInstances() async {
    if (!mounted) return;
    try {
      final instances = await _discoverInstances(_catalog);

      // Query status for all discovered instances from the service
      for (final instance in instances) {
        try {
          final status = await _channelClient.getStatus(instance.rootDir);
          setState(() {
            _instanceStates[instance.rootDir] = status.state;
            _instanceExitCodes[instance.rootDir] = status.exitCode;
          });
        } catch (e) {
          // If status query fails, assume stopped
          setState(() {
            _instanceStates[instance.rootDir] = ServerState.stopped;
          });
        }
      }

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
        _instanceCrashLines.removeWhere(
          (key, _) => !_instances.any((i) => i.rootDir == key),
        );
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

      // T6: Start through the channel, not via local supervisor
      await _channelClient.startInstance(
        instanceKey: key,
        command: instance.jvmArguments(javaBinary: javaBinary),
        workingDir: instance.rootDir,
        libraryDirs: ServerInstance.libraryDirsForJava(javaBinary),
      );

      if (!mounted) return;
      setState(() {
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
      // T6: Stop through the channel, not via local supervisor
      await _channelClient.stopInstance(key);
      if (!mounted) return;
      setState(() {
        _status = 'instance ${instance.minecraftVersion} stopped';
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

  /// Send command to legacy single-instance supervisor.
  Future<void> _sendCommand() async {
    final command = _commandController.text.trim();
    if (command.isEmpty) return;

    // Try channel client first, then fall back to legacy supervisor
    try {
      if (_supervisor?.isRunning == true) {
        await _channelClient.sendCommand(
          instanceKey: _supervisor!.instance.rootDir,
          command: command,
        );
        _commandController.clear();
        return;
      }
    } catch (e) {
      // Fall back to legacy direct call
      await _supervisor?.sendCommand(command);
      _commandController.clear();
      return;
    }

    _commandController.clear();
  }

  // Legacy single-instance start (same as original _createAndStart logic)
  // T6: Uses MethodChannel to communicate with foreground service supervisor
  Future<void> _createAndStartLegacy() async {
    final catalog = _catalog;
    final version = _selectedVersion;
    if (catalog == null ||
        version == null ||
        _busy ||
        _supervisor?.isRunning == true) {
      return;
    }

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

      setState(() => _status = 'accepting EULA…');
      await instance.acceptEula();

      final runtimeDir = ServerInstance.runtimeDirFor(
        docs.path,
        entry.jdkMajor,
      );
      final javaBinary = await ServerInstance.resolveJavaBinary(runtimeDir);
      if (javaBinary == null) {
        setState(() => _status = 'java launcher not found in $runtimeDir');
        return;
      }

      // T6: Use channel client instead of local supervisor
      final supervisor = ServerSupervisor(
        instance: instance,
        onLine: _onConsoleLine,
        readyPattern: RegExp(r'Done \(.+\)! For help, type "help"'),
      );

      // Update state from channel status
      supervisor.stateChanged.listen(_onStateChanged);

      setState(() => _status = 'starting JVM child process…');

      // Start through the channel, not via local supervisor
      await _channelClient.startInstance(
        instanceKey: instanceDir,
        command: instance.jvmArguments(javaBinary: javaBinary),
        workingDir: instanceDir,
        libraryDirs: ServerInstance.libraryDirsForJava(javaBinary),
      );

      setState(() {
        _supervisor = supervisor;
        _status = 'JVM started — waiting for ready line';
      });
    } on InsufficientSpaceException catch (e) {
      setState(() => _status = 'disk: $e');
    } on ChecksumMismatchException catch (e) {
      setState(() => _status = 'checksum: $e');
    } catch (e) {
      setState(() => _status = 'failed: $e');
    } finally {
      setState(() => _busy = false);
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
          // Legacy debug surface toggle
          IconButton(
            icon: const Icon(Icons.code),
            tooltip: 'Legacy debug screen',
            onPressed: () {
              // Navigate to a debug view showing the single-instance state
              // For now, just show a snackbar indicating the legacy screen is available
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content: Text(
                    'Legacy debug surface: SkeletonScreen (not navigable from here)',
                  ),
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
                  onChanged: _busy || _supervisor?.isRunning == true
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
                      onPressed: _busy || _supervisor?.isRunning == true
                          ? null
                          : _selectedVersion == null
                          ? null
                          : _createAndStartLegacy,
                      icon: _busy
                          ? const SizedBox.square(
                              dimension: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.create),
                      label: Text(_busy ? 'Working…' : 'Create & start'),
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
                    'No instances found. Tap "Create & start" to set up a new server.',
                    style: TextStyle(color: Colors.grey),
                  ),
                )
              else ...[
                for (final instance in _instances)
                  Builder(
                    builder: (_) {
                      return InstanceCard(
                        instance: instance,
                        state: _instanceStates[instance.rootDir]!,
                        exitCode: _instanceExitCodes[instance.rootDir],
                        crashLines:
                            _instanceCrashLines[instance.rootDir] ?? const [],
                        onStart: () => _startInstance(instance),
                        onStop: () => _stopInstance(instance),
                        busy: _instanceBusy[instance.rootDir]!,
                      );
                    },
                  ),
              ],

              const SizedBox(height: 16),

              // Single-instance debug console (legacy capability)
              if (_supervisor != null || _supervisor?.isRunning == true) ...[
                const Padding(
                  padding: EdgeInsets.only(bottom: 8),
                  child: Text(
                    'Single-Instance Debug Console (legacy)',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w500),
                  ),
                ),
                const Divider(height: 1),
                SizedBox(
                  height: 200,
                  child: Container(
                    decoration: BoxDecoration(
                      color: Theme.of(
                        context,
                      ).colorScheme.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    padding: const EdgeInsets.all(8),
                    child: ListView.builder(
                      itemCount: _console.length,
                      itemBuilder: (context, i) => Text(
                        _console[i],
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
                        controller: _commandController,
                        enabled: _supervisor?.isRunning == true,
                        decoration: const InputDecoration(
                          hintText: 'server command (e.g. stop, say hi)',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                        onSubmitted: (_) => _sendCommand(),
                      ),
                    ),
                    const SizedBox(width: 8),
                    IconButton.filled(
                      onPressed: _supervisor?.isRunning == true
                          ? _sendCommand
                          : null,
                      icon: const Icon(Icons.send),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
