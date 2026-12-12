import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pocket_server/src/instance.dart';
import 'package:path_provider/path_provider.dart';

/// Screen for backing up a server instance's world data.
class WorldBackupScreen extends StatefulWidget {
  final ServerInstance instance;

  const WorldBackupScreen({
    required this.instance,
    super.key,
  });

  @override
  State<WorldBackupScreen> createState() => _WorldBackupScreenState();
}

class _WorldBackupScreenState extends State<WorldBackupScreen> {
  bool _busy = false;
  double _progress = 0;
  String _status = '';
  int _filesProcessed = 0;
  int _totalBytes = 0;
  int _processedBytes = 0;

  Future<void> _backupWorld() async {
    setState(() {
      _busy = true;
      _progress = 0;
      _status = 'Scanning world directory…';
      _filesProcessed = 0;
      _totalBytes = 0;
      _processedBytes = 0;
    });

    try {
      final instance = widget.instance;
      final worldDir = Directory('${instance.rootDir}/world');

      if (!await worldDir.exists()) {
        throw Exception('World directory not found at ${instance.rootDir}/world');
      }

      // Count files and calculate total size
      await _scanWorldDirectory(worldDir);

      if (_totalBytes == 0) {
        throw Exception('World directory is empty');
      }

      setState(() {
        _status = 'Creating backup archive…';
        _progress = 0.1;
      });

      // Create backup in shared storage
      final backupDir = await _getBackupDirectory();
      await Directory(backupDir).create(recursive: true);

      final timestamp = DateTime.now().toIso8601String().replaceAll(':', '-');
      final instanceName = instance.minecraftVersion;
      final backupPath = '$backupDir/$instanceName-world-$timestamp.zip';

      // Progress via isolation to avoid blocking UI
      await _createZipArchive(worldDir, backupPath);

      setState(() {
        _progress = 0.95;
        _status = 'Finalizing backup…';
      });

      setState(() {
        _busy = false;
        _progress = 1.0;
        _status = 'Backup complete: $backupPath';
      });

      // Show success dialog
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Backup Complete'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('World backed up successfully.'),
              const SizedBox(height: 8),
              Text('Location: $backupPath\nSize: ${_formatBytes(_totalBytes)}'),
              const SizedBox(height: 16),
              const Text(
                'To restore: unzip the archive into the instance world directory.',
                style: TextStyle(fontSize: 12, color: Colors.grey),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () {
                Navigator.of(context).pop(); // Close dialog
                Navigator.of(context).pop(); // Return to previous screen
              },
              child: const Text('Done'),
            ),
          ],
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _status = 'Backup failed: $e';
        _busy = false;
      });
    }
  }

  Future<void> _scanWorldDirectory(Directory worldDir) async {
    await for (final entity in worldDir.list(recursive: true, followLinks: false)) {
      if (entity is File) {
        try {
          final stat = await entity.stat();
          _totalBytes += stat.size;
          _filesProcessed++;
        } catch (_) {
          // Skip files we can't stat
        }
      }
    }
  }

  Future<void> _createZipArchive(Directory worldDir, String backupPath) async {
    final archive = Archive();
    final worldPath = worldDir.path;

    // Add all files to archive with progress updates
    await for (final entity in worldDir.list(recursive: true, followLinks: false)) {
      if (entity is! File) continue;

      try {
        final stat = await entity.stat();
        final relativePath = entity.path.replaceFirst('$worldPath/', '');

        final fileContent = await entity.readAsBytes();
        final archiveFile = ArchiveFile(relativePath, fileContent.length, fileContent);
        archive.addFile(archiveFile);

        _processedBytes += stat.size;
        _updateProgress();
      } catch (e) {
        // Skip files we can't read
      }
    }

    // Encoding the archive is CPU-bound and can take seconds for large
    // worlds — run it in a background isolate so the UI stays responsive.
    final encoded = await Isolate.run(() => ZipEncoder().encode(archive));

    if (encoded != null) {
      final outputFile = File(backupPath);
      await outputFile.writeAsBytes(encoded, flush: true);
    }
  }

  void _updateProgress() {
    if (_totalBytes > 0 && mounted) {
      setState(() {
        _progress = 0.1 + (0.85 * _processedBytes / _totalBytes);
        _status = 'Processed $_filesProcessed files (${(_processedBytes * 100 / _totalBytes).toStringAsFixed(0)}%)…';
      });
    }
  }

  /// Get the shared storage directory for backups.
  /// Uses external storage directory (e.g., Downloads on Android).
  Future<String> _getBackupDirectory() async {
    try {
      final externalDirs = await getExternalStorageDirectories();
      if (externalDirs != null && externalDirs.isNotEmpty) {
        final downloadsDir = externalDirs.firstWhere(
          (d) => d.path.toLowerCase().contains('download'),
          orElse: () => externalDirs.first,
        );
        return '${downloadsDir.path}/PocketServer/backups';
      }
    } catch (_) {
      // Fall back to app's document directory
    }

    final docs = await getApplicationDocumentsDirectory();
    return '${docs.path}/backups';
  }

  String _formatBytes(int bytes) {
    const units = ['B', 'KB', 'MB', 'GB'];
    var size = bytes.toDouble();
    var unit = 0;
    while (size >= 1024 && unit < units.length - 1) {
      size /= 1024;
      unit++;
    }
    return '${size.toStringAsFixed(unit == 0 ? 0 : 1)} ${units[unit]}';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text('Backup World — ${widget.instance.minecraftVersion}'),
        backgroundColor: Theme.of(context).colorScheme.surface,
      ),
      body: Stack(
        children: [
          SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Card(
                  child: ListTile(
                    leading: const Icon(Icons.storage, color: Colors.green),
                    title: const Text('World Directory'),
                    subtitle: Text('${widget.instance.rootDir}/world'),
                    trailing: const Icon(Icons.info_outline),
                  ),
                ),
                const SizedBox(height: 16),
                const Text(
                  'Create a zip archive of the world data.',
                  style: TextStyle(fontSize: 14),
                ),
                const SizedBox(height: 8),
                const Text(
                  'The backup will be saved to shared storage (Downloads/PocketServer/backups/'
                  'or equivalent) and can be restored by unzipping.',
                  style: TextStyle(fontSize: 12, color: Colors.grey),
                ),
              ],
            ),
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
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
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
                      const SizedBox(height: 12),
                      if (_progress > 0)
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Progress: ${(_progress * 100).toStringAsFixed(0)}%',
                              style: const TextStyle(fontSize: 12),
                            ),
                            const SizedBox(height: 4),
                            LinearProgressIndicator(value: _progress),
                          ],
                        ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _busy ? null : _backupWorld,
        icon: const Icon(Icons.backup),
        label: const Text('Backup World'),
      ),
    );
  }
}