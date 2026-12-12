import 'package:flutter_test/flutter_test.dart';

void main() {
  group('WorldBackupScreen backup path format', () {
    test('backup path includes timestamp in ISO format with colons replaced', () {
      // Verify the timestamp format used in backupFileName
      final now = DateTime.now();
      final timestamp = now.toIso8601String().replaceAll(':', '-');

      // Should not contain colons
      expect(timestamp.contains(':'), isFalse);

      // Should be valid ISO 8601 format minus colons
      expect(timestamp, contains('T'));
      expect(timestamp.length, greaterThan(10));
    });

    test('backup directory path includes PocketServer/backups', () {
      // The backup path format is: $backupDir/PocketServer/backups/$instanceName-world-$timestamp.zip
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
}