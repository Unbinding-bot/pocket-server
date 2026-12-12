import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:pocket_server/src/catalog.dart';
import 'package:pocket_server/src/instance.dart';
import 'package:path_provider/path_provider.dart';

/// Data about an installed runtime for display in the runtimes screen.
class InstalledRuntime {
  final int jdkMajor;
  final Directory directory;
  final int diskSizeBytes;
  final bool hasInstances;

  InstalledRuntime({
    required this.jdkMajor,
    required this.directory,
    required this.diskSizeBytes,
    required this.hasInstances,
  });

  /// Human-readable disk size (e.g., "124.5 MB").
  String get humanSize {
    const units = ['B', 'KB', 'MB', 'GB'];
    var size = diskSizeBytes.toDouble();
    var unit = 0;
    while (size >= 1024 && unit < units.length - 1) {
      size /= 1024;
      unit++;
    }
    return '${size.toStringAsFixed(unit == 0 ? 0 : 1)} ${units[unit]}';
  }
}

/// Screen showing all installed runtimes with disk usage and instance bindings.
class InstalledRuntimesScreen extends StatefulWidget {
  const InstalledRuntimesScreen({super.key});

  @override
  State<InstalledRuntimesScreen> createState() => _InstalledRuntimesScreenState();
}

class _InstalledRuntimesScreenState extends State<InstalledRuntimesScreen> {
  List<InstalledRuntime> _runtimes = [];
  bool _busy = false;
  String _status = '';
  MinecraftVersionCatalog? _catalog;

  @override
  void initState() {
    super.initState();
    _loadRuntimes();
  }

  Future<void> _loadRuntimes() async {
    setState(() {
      _busy = true;
      _status = 'Loading runtimes…';
    });

    try {
      // Load the catalog first (best effort): it supplies the default JDK
      // pin for instances that never wrote a runtime.pin.
      try {
        _catalog = await MinecraftVersionCatalog.loadFromBundle();
      } catch (_) {
        // Bundle catalog unavailable — fall back to the hardcoded default.
      }

      final docs = await getApplicationSupportDirectory();
      final runtimesDir = Directory('${docs.path}/${ServerInstance.runtimesDirName}');

      if (!await runtimesDir.exists()) {
        setState(() {
          _runtimes = [];
          _status = 'No runtimes installed';
          _busy = false;
        });
        return;
      }

      final instances = await _discoverInstances();
      final allRuntimes = <InstalledRuntime>[];

      for (final entity in await runtimesDir.list().toList()) {
        if (entity is! Directory) continue;
        final name = entity.path.split(Platform.pathSeparator).last;
        final jdkMatch = RegExp(r'jdk(\d+)').firstMatch(name);
        if (jdkMatch == null) continue;

        final jdkMajor = int.parse(jdkMatch.group(1)!);

        // Calculate disk usage
        int totalBytes = 0;
        await for (final file in entity.list(recursive: true, followLinks: false)) {
          if (file is File) {
            try {
              totalBytes += await file.length();
            } catch (_) {}
          }
        }

        // Check if this runtime is pinned by any instance
        final isPinned = instances.any((i) => i.jdkMajor == jdkMajor);

        allRuntimes.add(InstalledRuntime(
          jdkMajor: jdkMajor,
          directory: entity,
          diskSizeBytes: totalBytes,
          hasInstances: isPinned,
        ));
      }

      allRuntimes.sort((a, b) => a.jdkMajor.compareTo(b.jdkMajor));

      if (!mounted) return;
      setState(() {
        _runtimes = allRuntimes;
        _status = allRuntimes.isEmpty
            ? 'No runtimes installed'
            : '${allRuntimes.length} runtime(s) found';
        _busy = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _status = 'Error loading runtimes: $e';
        _busy = false;
      });
    }
  }

  Future<List<ServerInstance>> _discoverInstances() async {
    final docs = await getApplicationSupportDirectory();
    final instancesDir = Directory('${docs.path}/${ServerInstance.instancesDirName}');

    if (!await instancesDir.exists()) return [];

    final instances = <ServerInstance>[];
    for (final dir in await instancesDir.list().toList()) {
      if (dir is! Directory) continue;
      final dirName = dir.path.split(Platform.pathSeparator).last;
      if (dirName.startsWith('.') || dirName == 'lost+found') continue;

      final hasJar = await File('${dir.path}/server.jar').exists();
      if (!hasJar) continue;

      // Catalog default first (mirrors main.dart's discovery), then a
      // persisted runtime.pin overrides it.
      int jdkMajor = 8;
      try {
        final versionEntry = _catalog?.find(dirName);
        if (versionEntry != null) jdkMajor = versionEntry.jdkMajor;
      } catch (_) {
        // Unparseable version directory name: fall back to JDK 8.
      }
      final storedPin = await ServerInstance.readRuntimePin(dir.path);
      if (storedPin != null) jdkMajor = storedPin;
      instances.add(ServerInstance(
        rootDir: dir.path,
        minecraftVersion: dirName,
        jdkMajor: jdkMajor,
      ));
    }
    return instances;
  }

  Future<void> _deleteRuntime(InstalledRuntime runtime) async {
    if (!await _confirmDelete(runtime)) return;

    setState(() {
      _busy = true;
      _status = 'Deleting JDK ${runtime.jdkMajor}…';
    });

    try {
      // Remove the directory
      await runtime.directory.delete(recursive: true);

      await _loadRuntimes();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Failed to delete runtime: $e')),
      );
      await _loadRuntimes();
    }
  }

  Future<bool> _confirmDelete(InstalledRuntime runtime) async {
    if (runtime.hasInstances) {
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Cannot Delete Runtime'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('JDK ${runtime.jdkMajor} is pinned by instance(s).'),
              const SizedBox(height: 12),
              const Text(
                'Stop the instance(s) first, then the runtime can be deleted.',
                style: TextStyle(fontSize: 12),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('OK'),
            ),
          ],
        ),
      );
      return false;
    }

    return await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete Runtime'),
        content: Text('Delete JDK ${runtime.jdkMajor} (${runtime.humanSize})?'),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('Cancel')),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            child: const Text('Delete'),
          ),
        ],
      ),
    ) ?? false;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Installed Runtimes'),
        backgroundColor: Theme.of(context).colorScheme.surface,
      ),
      body: Stack(
        children: [
          RefreshIndicator(
            onRefresh: _loadRuntimes,
            child: _runtimes.isEmpty
                ? _buildEmptyState()
                : _buildRuntimesList(),
          ),
          if (_busy)
            Positioned(
              left: 16,
              right: 16,
              bottom: 16,
              child: Material(
                elevation: 4,
                borderRadius: BorderRadius.circular(8),
                child: Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.surface,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    children: [
                      const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(_status, style: const TextStyle(fontSize: 14)),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildEmptyState() {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Icon(Icons.memory, size: 64, color: Colors.grey),
          const SizedBox(height: 16),
          Text(_status, style: const TextStyle(color: Colors.grey)),
          const SizedBox(height: 8),
          const Text('Runtimes are installed automatically when creating servers.'),
        ],
      ),
    );
  }

  Widget _buildRuntimesList() {
    return ListView.separated(
      padding: const EdgeInsets.all(16),
      itemCount: _runtimes.length,
      separatorBuilder: (context, index) => const SizedBox(height: 12),
      itemBuilder: (context, index) {
        final runtime = _runtimes[index];
        return Card(
          child: ListTile(
            leading: const Icon(Icons.memory, color: Colors.green),
            title: Text('JDK ${runtime.jdkMajor}',
                style: const TextStyle(fontWeight: FontWeight.bold)),
            subtitle: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Size: ${runtime.humanSize}'),
                if (runtime.hasInstances)
                  Text(
                    'Pinned by instance(s) — cannot delete',
                    style: TextStyle(color: Colors.orange.shade700, fontSize: 12),
                  ),
              ],
            ),
            trailing: runtime.hasInstances
                ? const Chip(
                    label: Text('Pinned', style: TextStyle(fontSize: 12)),
                    backgroundColor: Colors.orange,
                  )
                : IconButton(
                    icon: const Icon(Icons.delete_outline),
                    onPressed: () => _deleteRuntime(runtime),
                  ),
          ),
        );
      },
    );
  }
}