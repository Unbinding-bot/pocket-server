import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pocket_server/src/catalog.dart';
import 'package:pocket_server/src/pipeline.dart';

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
/// The acquisition panel below is the T3 debug surface: pick a catalog
/// entry, watch the single pipeline (download → SHA-512 gate → streamed
/// isolate extraction → install marker) run end to end, then re-run to
/// prove marker idempotency.
class SkeletonScreen extends StatefulWidget {
  const SkeletonScreen({super.key});

  @override
  State<SkeletonScreen> createState() => _SkeletonScreenState();
}

class _SkeletonScreenState extends State<SkeletonScreen> {
  MinecraftVersionCatalog? _catalog;
  String? _selectedVersion;
  double _progress = 0;
  String _status = 'idle';
  String? _installPath;
  bool _running = false;

  @override
  void initState() {
    super.initState();
    _loadCatalog();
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

  Future<void> _acquire() async {
    final catalog = _catalog;
    final version = _selectedVersion;
    if (catalog == null || version == null || _running) return;

    final entry = catalog.find(version);
    final docs = await getApplicationSupportDirectory();
    final targetDir = '${docs.path}/routines/jdk${entry.jdkMajor}';
    final installMarker = '$targetDir/.installed';

    setState(() {
      _running = true;
      _progress = 0;
      _status = 'acquiring jdk${entry.jdkMajor} for MC $version…';
      _installPath = null;
    });

    try {
      final result = await acquireComponent(
        url: entry.mirror,
        sha512Hash: entry.sha512,
        targetDir: targetDir,
        installMarker: installMarker,
        onProgress: (p) => setState(() => _progress = p),
      );
      setState(() {
        _status = 'installed ✓';
        _installPath = result;
      });
    } on InsufficientSpaceException catch (e) {
      setState(() => _status = 'disk: $e');
    } on ChecksumMismatchException catch (e) {
      setState(() => _status = 'checksum: $e');
    } catch (e) {
      setState(() => _status = 'failed: $e');
    } finally {
      setState(() => _running = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final catalog = _catalog;
    return Scaffold(
      appBar: AppBar(title: const Text('PocketServer')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Icon(Icons.dns, size: 64, color: Theme.of(context).colorScheme.primary),
                const SizedBox(height: 8),
                const Text('PocketServer', textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold)),
                Text('v1 skeleton', textAlign: TextAlign.center,
                    style: TextStyle(color: Theme.of(context).colorScheme.outline)),
                const SizedBox(height: 24),
                if (catalog != null) ...[
                  DropdownButtonFormField<String>(
                    initialValue: _selectedVersion,
                    decoration: const InputDecoration(
                      labelText: 'Minecraft version',
                      border: OutlineInputBorder(),
                    ),
                    items: [
                      for (final v in catalog.versions.keys.toList()..sort())
                        DropdownMenuItem(value: '$v', child: Text('MC $v → JDK ${catalog.versions[v]!.jdkMajor}')),
                    ],
                    onChanged: _running ? null : (v) => setState(() => _selectedVersion = v),
                  ),
                  const SizedBox(height: 12),
                ],
                FilledButton.icon(
                  onPressed: _running || _selectedVersion == null ? null : _acquire,
                  icon: _running
                      ? const SizedBox.square(
                          dimension: 16,
                          child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.download),
                  label: Text(_running ? 'Acquiring…' : 'Acquire runtime'),
                ),
                const SizedBox(height: 12),
                LinearProgressIndicator(value: _running || _progress > 0 ? _progress : null),
                const SizedBox(height: 8),
                Text('${(_progress * 100).toStringAsFixed(1)}%',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Theme.of(context).colorScheme.outline)),
                const SizedBox(height: 8),
                Text(_status, textAlign: TextAlign.center),
                if (_installPath != null) ...[
                  const SizedBox(height: 4),
                  Text(_installPath!, textAlign: TextAlign.center,
                      style: const TextStyle(fontSize: 11, fontFamily: 'monospace')),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
