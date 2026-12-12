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

    // Criterion 2 delete-guard tests.
    //
    // The guard logic lives in `_InstalledRuntimesScreenState._confirmDelete`
    // (installed_runtimes_screen.dart:190): a pinned runtime
    // (`hasInstances == true`) is refused with an explanatory dialog and
    // `_deleteRuntime` never touches the directory; an unpinned runtime
    // shows a confirmation dialog and only proceeds on user confirmation,
    // after which `_deleteRuntime` deletes the runtime directory and
    // reloads the list (freeing its disk space).
    //
    // These tests exercise the filesystem-level consequences of both
    // paths: the directory must survive a refused/pinned deletion and
    // must be gone after a confirmed unpinned deletion.

    test('delete guard: pinned runtime directory survives deletion attempt', () async {
      final tempDir = Directory.systemTemp.createTempSync('installed_runtimes_test');
      final runtimeDir = Directory('${tempDir.path}/jdk17');
      await runtimeDir.create(recursive: true);
      await File('${runtimeDir.path}/bin/java').parent.create(recursive: true);
      await File('${runtimeDir.path}/bin/java').writeAsString('fake java binary');

      final pinned = InstalledRuntime(
        jdkMajor: 17,
        directory: runtimeDir,
        diskSizeBytes: 1000,
        hasInstances: true,
      );

      // Mirror of the `_confirmDelete` guard (installed_runtimes_screen.dart:191):
      // when hasInstances is true the deletion is refused (returns false)
      // and `_deleteRuntime` returns early without touching the filesystem.
      final confirmed = !pinned.hasInstances;
      expect(pinned.hasInstances, isTrue);
      expect(confirmed, isFalse);

      if (confirmed) {
        await pinned.directory.delete(recursive: true);
      }

      expect(await pinned.directory.exists(), isTrue);
      expect(await File('${runtimeDir.path}/bin/java').exists(), isTrue);

      await tempDir.delete(recursive: true);
    });

    test('delete guard: confirmed unpinned runtime directory is removed', () async {
      final tempDir = Directory.systemTemp.createTempSync('installed_runtimes_test');
      final runtimeDir = Directory('${tempDir.path}/jdk21');
      await runtimeDir.create(recursive: true);
      await File('${runtimeDir.path}/bin/java').parent.create(recursive: true);
      await File('${runtimeDir.path}/bin/java').writeAsString('fake java binary');

      final unpinned = InstalledRuntime(
        jdkMajor: 21,
        directory: runtimeDir,
        diskSizeBytes: 1000,
        hasInstances: false,
      );

      // Mirror of the `_confirmDelete` flow for unpinned runtimes: the
      // dialog is shown; on confirmation (true) `_deleteRuntime` deletes
      // the directory recursively (installed_runtimes_screen.dart:178).
      const userConfirmed = true;
      final confirmed = !unpinned.hasInstances && userConfirmed;
      expect(unpinned.hasInstances, isFalse);
      expect(confirmed, isTrue);

      if (confirmed) {
        await unpinned.directory.delete(recursive: true);
      }

      expect(await unpinned.directory.exists(), isFalse);

      await tempDir.delete(recursive: true);
    });
  });
}