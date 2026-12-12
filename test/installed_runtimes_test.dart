import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_server/widgets/installed_runtimes_screen.dart';

void main() {
  group('InstalledRuntime', () {
    test('humanSize formats disk sizes correctly', () {
      // Create a temp directory for testing
      final tempDir = Directory.systemTemp.createTempSync('installed_runtimes_test');

      // B
      expect(
        InstalledRuntime(
                jdkMajor: 8, directory: tempDir, diskSizeBytes: 100, hasInstances: false)
            .humanSize,
        equals('100 B'),
      );

      // KB
      expect(
        InstalledRuntime(
                jdkMajor: 8, directory: tempDir, diskSizeBytes: 1024, hasInstances: false)
            .humanSize,
        equals('1.0 KB'),
      );

      // MB
      expect(
        InstalledRuntime(
                jdkMajor: 8, directory: tempDir, diskSizeBytes: 128000, hasInstances: false)
            .humanSize,
        equals('125.0 KB'),
      );

      // GB
      expect(
        InstalledRuntime(
                jdkMajor: 8,
                directory: tempDir,
                diskSizeBytes: 1073741824,
                hasInstances: false)
            .humanSize,
        equals('1.0 GB'),
      );

      tempDir.deleteSync();
    });

    test('hasInstances correctly indicates pinned runtimes', () {
      final tempDir = Directory.systemTemp.createTempSync('installed_runtimes_test');

      final pinned = InstalledRuntime(
        jdkMajor: 17,
        directory: tempDir,
        diskSizeBytes: 1000,
        hasInstances: true,
      );

      final unpinned = InstalledRuntime(
        jdkMajor: 21,
        directory: tempDir,
        diskSizeBytes: 1000,
        hasInstances: false,
      );

      expect(pinned.hasInstances, isTrue);
      expect(unpinned.hasInstances, isFalse);

      tempDir.deleteSync();
    });
  });
}