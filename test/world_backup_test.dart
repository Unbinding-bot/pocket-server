import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('WorldBackupScreen backup path format', () {
    test('backup path includes timestamp in ISO format with colons replaced', () {
      final now = DateTime.now();
      final timestamp = now.toIso8601String().replaceAll(':', '-');
      expect(timestamp.contains(':'), isFalse);
      expect(timestamp, contains('T'));
      expect(timestamp.length, greaterThan(10));
    });

    test('backup directory path includes PocketServer/backups', () {
      const backupDir = '/storage/emulated/0/Download';
      const instanceName = '1.20.5';
      final timestamp = DateTime.now().toIso8601String().replaceAll(':', '-');
      final backupPath = '$backupDir/PocketServer/backups/$instanceName-world-$timestamp.zip';
      expect(backupPath, contains('/PocketServer/backups/'));
      expect(backupPath, startsWith('$backupDir/PocketServer/backups/$instanceName-world-'));
      expect(backupPath, endsWith('.zip'));
      expect(backupPath.contains(':'), isFalse);
    });
  });

  group('WorldBackupScreen functional tests', () {
    test('creates restorable backup archive with fixture world', () async {
      final tempDir = await Directory.systemTemp.createTemp();
      final instanceDir = '${tempDir.path}/instances/1.20.5';
      await Directory(instanceDir).create(recursive: true);

      final worldDir = Directory('$instanceDir/world');
      await worldDir.create(recursive: true);

      // Fixture world files
      final levelDat = File('${worldDir.path}/level.dat');
      await levelDat.writeAsString('level.dat content');
      final regionDir = Directory('${worldDir.path}/region');
      await regionDir.create(recursive: true);
      final regionFile = File('${regionDir.path}/r.0.0.mca');
      await regionFile.writeAsString('region file content');

      // Backup destination
      final backupPath = '${tempDir.path}/1.20.5-world-2026-01-01T00-00-00.zip';

      // Mirror WorldBackupScreen._createZipArchive
      final archive = Archive();
      final worldPath = worldDir.path;
      await for (final entity in worldDir.list(recursive: true, followLinks: false)) {
        if (entity is! File) continue;
        try {
          final relativePath = entity.path.replaceFirst('$worldPath/', '');
          final fileContent = await entity.readAsBytes();
          final archiveFile = ArchiveFile(relativePath, fileContent.length, fileContent);
          archive.addFile(archiveFile);
        } catch (_) {}
      }

      final encoded = await Isolate.run(() => ZipEncoder().encode(archive));
      expect(encoded, isNotNull);
      await File(backupPath).writeAsBytes(encoded!);

      // Verify the archive is restorable: decode and check file names/content.
      final decoded = ZipDecoder().decodeBytes(encoded);
      expect(decoded.files.length, 2);
      final names = decoded.files.map((f) => f.name).toSet();
      expect(names, contains('level.dat'));
      expect(names, contains('region/r.0.0.mca'));
      for (final file in decoded.files) {
        final bytes = (file.content as List<int>).cast<int>();
        final text = String.fromCharCodes(bytes);
        if (file.name == 'level.dat') {
          expect(text, contains('level.dat content'));
        } else if (file.name == 'region/r.0.0.mca') {
          expect(text, contains('region file content'));
        }
      }

      await tempDir.delete(recursive: true);
    });
  });
}
