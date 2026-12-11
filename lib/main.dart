import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pocket_server/src/catalog.dart';
import 'package:pocket_server/src/instance.dart';
import 'package:pocket_server/src/model/minecraft_version.dart';
import 'package:pocket_server/src/model/server_jar.dart';
import 'package:pocket_server/src/pipeline.dart';
import 'package:pocket_server/src/supervisor.dart';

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
      home: const SkeletonScreen(),
    );
  }
}

/// Minimal app shell — the floor every ticket stands on (T1).
/// Real screens arrive with the instance lifecycle (T5+) and the
/// creation wizard (T7).
///
/// The panel below is the T4 debug surface: the full Tier-2 sequence —
/// acquire runtime → acquire vanilla server jar (SHA-1 gate) → accept EULA →
/// start the bionic JVM as a child process → watch the console live → `stop`
/// for a clean shutdown. One selected Minecraft version drives every step.
class SkeletonScreen extends StatefulWidget {
  const SkeletonScreen({super.key});

  @override
  State<SkeletonScreen> createState() => _SkeletonScreenState();
}

class _SkeletonScreenState extends State<SkeletonScreen> {
  static const _consoleLines = 200;

  MinecraftVersionCatalog? _catalog;
  String? _selectedVersion;
  double _progress = 0;
  String _status = 'idle';
  bool _busy = false; // an acquisition/creation step is in flight

  ServerSupervisor? _supervisor;
  ServerState _serverState = ServerState.stopped;
  final List<String> _console = [];
  final TextEditingController _commandController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _loadCatalog();
  }

  @override
  void dispose() {
    _supervisor?.dispose();
    _commandController.dispose();
    super.dispose();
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

  /// Tier-2 step 1+2: the runtime through the archive pipeline, then the
  /// vanilla server jar through the same pipeline minus extraction (SHA-1).
  Future<void> _acquireAll(VersionData entry, ServerJarData jar) async {
    final docs = await getApplicationSupportDirectory();
    final runtimeDir = ServerInstance.runtimeDirFor(docs.path, entry.jdkMajor);

    setState(() {
      _status = 'acquiring jdk${entry.jdkMajor} for MC $_selectedVersion…';
      _progress = 0;
    });

    await acquireComponent(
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

    await acquireFile(
      url: jar.url,
      sha1Hash: jar.sha1,
      targetPath: '${ServerInstance.instanceDirFor(docs.path, _selectedVersion!)}/server.jar',
      onProgress: (p) => setState(() => _progress = p),
    );
  }

  /// Tier-2 step 3: create the instance (dir + EULA) and step 4: start the
  /// JVM child process, wiring console + state to the screen.
  Future<void> _createAndStart() async {
    final catalog = _catalog;
    final version = _selectedVersion;
    if (catalog == null || version == null || _busy || _supervisor?.isRunning == true) return;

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
      await _acquireAll(entry, jar);

      final docs = await getApplicationSupportDirectory();
      final instanceDir = ServerInstance.instanceDirFor(docs.path, version);
      final instance = ServerInstance(
        rootDir: instanceDir,
        minecraftVersion: version,
        jdkMajor: entry.jdkMajor,
      );

      setState(() => _status = 'accepting EULA…');
      await instance.acceptEula();

      // Resolve the bionic launcher inside the extracted runtime.
      final runtimeDir = ServerInstance.runtimeDirFor(docs.path, entry.jdkMajor);
      final javaBinary = await ServerInstance.resolveJavaBinary(runtimeDir);
      if (javaBinary == null) {
        setState(() => _status = 'java launcher not found in $runtimeDir');
        return;
      }

      final supervisor = ServerSupervisor(
        instance: instance,
        onLine: _onConsoleLine,
        readyPattern: RegExp(r'Done \(.+\)! For help, type "help"'),
      );
      supervisor.stateChanged.listen(_onStateChanged);

      setState(() => _status = 'starting JVM child process…');
      await supervisor.start(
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

  /// Tier-2 step 5: clean shutdown via the stdin command feed.
  Future<void> _stopServer() async {
    final supervisor = _supervisor;
    if (supervisor == null) return;
    setState(() => _status = 'sending stop…');
    await supervisor.stop();
  }

  void _onConsoleLine(String line) {
    setState(() {
      _console.add(line);
      if (_console.length > _consoleLines) _console.removeRange(0, _console.length - _consoleLines);
    });
  }

  void _onStateChanged(ServerState s) {
    setState(() {
      _serverState = s;
      // The supervisor's readyPattern turns the vanilla ready line into
      // `running`; surface it as the Tier-2 acceptance status.
      if (s == ServerState.running) _status = 'SERVER READY ✓';
      if (s == ServerState.stopped) _status = 'stopped (clean exit)';
      if (s == ServerState.crashed) _status = 'crashed — see console';
    });
  }

  Future<void> _sendCommand() async {
    final command = _commandController.text.trim();
    if (command.isEmpty) return;
    await _supervisor?.sendCommand(command);
    _commandController.clear();
  }

  @override
  Widget build(BuildContext context) {
    final catalog = _catalog;
    final running = _supervisor?.isRunning == true;
    return Scaffold(
      appBar: AppBar(title: const Text('PocketServer')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Icon(
                      _serverState == ServerState.running
                          ? Icons.dns
                          : Icons.dns_outlined,
                      color: Theme.of(context).colorScheme.primary,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      _serverState.name.toUpperCase(),
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ],
                ),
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
                            value: '$v', child: Text('MC $v → JDK ${catalog.versions[v]!.jdkMajor}')),
                    ],
                    onChanged: _busy || running
                        ? null
                        : (v) => setState(() => _selectedVersion = v),
                  ),
                ],
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: _busy || running || _selectedVersion == null
                            ? null
                            : _createAndStart,
                        icon: _busy
                            ? const SizedBox.square(
                                dimension: 16,
                                child: CircularProgressIndicator(strokeWidth: 2))
                            : const Icon(Icons.play_arrow),
                        label: Text(_busy ? 'Working…' : 'Create & start'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton.tonalIcon(
                      onPressed: running ? _stopServer : null,
                      icon: const Icon(Icons.stop),
                      label: const Text('Stop'),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                if (_busy) ...[
                  LinearProgressIndicator(value: _progress > 0 ? _progress : null),
                  const SizedBox(height: 4),
                  Text('${(_progress * 100).toStringAsFixed(1)}%',
                      style: TextStyle(color: Theme.of(context).colorScheme.outline)),
                ],
                const SizedBox(height: 4),
                Text(
                  _status,
                  style: const TextStyle(fontSize: 12),
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 8),
                // Live console.
                Expanded(
                  child: Container(
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    padding: const EdgeInsets.all(8),
                    child: ListView.builder(
                      itemCount: _console.length,
                      itemBuilder: (context, i) => Text(
                        _console[i],
                        style: const TextStyle(fontFamily: 'monospace', fontSize: 11),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                // Command feed.
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _commandController,
                        enabled: running,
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
                      onPressed: running ? _sendCommand : null,
                      icon: const Icon(Icons.send),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
