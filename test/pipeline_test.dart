import 'dart:async';
import 'dart:io';
import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_server/src/pipeline.dart';

import 'fixtures/fixture_server.dart';

/// Seam-2 tests (spec Testing Decisions): catalog entry + fixture archive →
/// installed, marker-registered runtime. All HTTP runs against a loopback
/// fixture server — no external network, no real GitHub.
void main() {
  late Directory tempDir;
  late String targetDir;
  late String installMarker;
  late FixtureServer server;

  setUp(() async {
    tempDir = Directory.systemTemp.createTempSync('pipeline_test');
    targetDir = '${tempDir.path}/runtime';
    installMarker = '$targetDir/.installed';
    server = FixtureServer();
    await server.start();
  });

  tearDown(() async {
    await server.close();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  group('download (streamed, progress, resume)', () {
    test('streams the full archive and reports download progress', () async {
      final gz = _fixtureTarGz(
        entries: [
          _FixtureEntry('bin/java', 'JVM-PLACEHOLDER', mode: 493),
          _FixtureEntry('release', 'JAVA_VERSION="21"\n', mode: 420),
        ],
      );
      final url = server.serve('runtime.tar.gz', gz.body);

      final events = <double>[];
      final result = await acquireComponent(
        url: url,
        sha512Hash: gz.sha512,
        targetDir: targetDir,
        installMarker: installMarker,
        onProgress: events.add,
      );

      expect(result, equals(targetDir));
      expect(events, isNotEmpty);
      // Progress is monotonic and lands exactly at 1.0 (marker write).
      for (var i = 1; i < events.length; i++) {
        expect(events[i], greaterThanOrEqualTo(events[i - 1]));
      }
      expect(events.last, equals(1.0));
      // Server saw a plain GET (no Range on a fresh download).
      expect(server.requests.single.headers.value('Range'), isNull);
    });

    test('resumes via HTTP Range after an interrupted download', () async {
      final gz = _fixtureTarGz(
        entries: [_FixtureEntry('bin/java', 'JVM-PLACEHOLDER', mode: 493)],
      );
      final url = server.serve('runtime.tar.gz', gz.body);

      // Simulate a killed connection: pre-stage a truncated .tmp download.
      await Directory(targetDir).create(recursive: true);
      final partial = File('$targetDir/download.tmp');
      await partial.writeAsBytes(gz.body.sublist(0, gz.body.length ~/ 3));

      final result = await acquireComponent(
        url: url,
        sha512Hash: gz.sha512,
        targetDir: targetDir,
        installMarker: installMarker,
      );

      expect(result, equals(targetDir));
      // The resume request carried the Range header, and the server answered 206.
      expect(
        server.requests.single.headers.value('Range'),
        equals('bytes=${gz.body.length ~/ 3}-'),
      );
      expect(server.requestsSingleResponseStatus, equals(206));
      // The whole archive landed intact and verified.
      expect(await File(installMarker).exists(), isTrue);
    });

    test(
      'falls back to a fresh download when the server ignores Range',
      () async {
        final gz = _fixtureTarGz(
          entries: [_FixtureEntry('bin/java', 'JVM-PLACEHOLDER', mode: 493)],
        );
        server.ignoreRange = true;
        final url = server.serve('runtime.tar.gz', gz.body);

        await Directory(targetDir).create(recursive: true);
        await File(
          '$targetDir/download.tmp',
        ).writeAsBytes(gz.body.sublist(0, 10));

        final result = await acquireComponent(
          url: url,
          sha512Hash: gz.sha512,
          targetDir: targetDir,
          installMarker: installMarker,
        );

        expect(result, equals(targetDir));
        expect(await File(installMarker).exists(), isTrue);
      },
    );

    test('completes without another request when the partial already holds '
        'the whole body (mirror answers 416 at EOF)', () async {
      final gz = _fixtureTarGz(
        entries: [_FixtureEntry('bin/java', 'JVM-PLACEHOLDER', mode: 493)],
      );
      // GitHub release assets answer `Range: bytes=<size>-` with 416 and
      // `Content-Range: bytes */<size>` — the partial IS the whole file.
      server.range416Total = gz.body.length;
      final url = server.serve('runtime.tar.gz', gz.body);

      await Directory(targetDir).create(recursive: true);
      await File('$targetDir/download.tmp').writeAsBytes(gz.body);

      final result = await acquireComponent(
        url: url,
        sha512Hash: gz.sha512,
        targetDir: targetDir,
        installMarker: installMarker,
      );

      expect(result, equals(targetDir));
      // Exactly one request: the refused resume. No re-download.
      expect(server.requests, hasLength(1));
      expect(server.requests.single.headers.value('Range'), isNotNull);
      expect(server.requestsSingleResponseStatus, equals(416));
      // The download verified, extracted, and installed.
      expect(await File(installMarker).exists(), isTrue);
      expect(
        await File('$targetDir/bin/java').readAsString(),
        equals('JVM-PLACEHOLDER'),
      );
      expect(await File('$targetDir/download.tmp').exists(), isFalse);
    });

    test('fails loudly on a 416 that does not confirm the partial', () async {
      final gz = _fixtureTarGz(
        entries: [_FixtureEntry('bin/java', 'JVM-PLACEHOLDER', mode: 493)],
      );
      server.four16Everything = true;
      final url = server.serve('runtime.tar.gz', gz.body);

      await Directory(targetDir).create(recursive: true);
      await File(
        '$targetDir/download.tmp',
      ).writeAsBytes(gz.body.sublist(0, 10));

      await expectLater(
        acquireComponent(
          url: url,
          sha512Hash: gz.sha512,
          targetDir: targetDir,
          installMarker: installMarker,
        ),
        throwsA(isA<HttpException>()),
      );
      // The partial is untouched — still resumable against a sane mirror.
      expect(await File('$targetDir/download.tmp').exists(), isTrue);
    });

    test(
      'keeps the partial .tmp when the connection dies mid-download',
      () async {
        final gz = _fixtureTarGz(
          entries: [_FixtureEntry('bin/java', 'JVM-PLACEHOLDER', mode: 493)],
        );
        // Server serves half the body then closes the connection.
        final url = server.serveTruncated(
          'runtime.tar.gz',
          gz.body,
          fraction: 0.5,
        );

        try {
          await acquireComponent(
            url: url,
            sha512Hash: gz.sha512,
            targetDir: targetDir,
            installMarker: installMarker,
          );
        } catch (e) {
          // Expected to fail due to truncated connection.
        }

        final partial = File('$targetDir/download.tmp');
        final exists = await partial.exists();
        // The partial file exists to allow resumption on the next attempt.
        // This is the key invariant: a network failure leaves partial data intact.
        expect(
          exists,
          isTrue,
          reason: 'Partial file should exist after truncated download',
        );
      },
    );
  });

  group('free-disk-space gate', () {
    test('refuses to start when free space is below the floor', () async {
      final gz = _fixtureTarGz(
        entries: [_FixtureEntry('bin/java', 'JVM-PLACEHOLDER', mode: 493)],
      );
      final url = server.serve('runtime.tar.gz', gz.body);

      await expectLater(
        acquireComponent(
          url: url,
          sha512Hash: gz.sha512,
          targetDir: targetDir,
          installMarker: installMarker,
          minFreeBytes: 1 << 50, // 1 PiB: nothing has that much free.
        ),
        throwsA(isA<InsufficientSpaceException>()),
      );
      // Nothing was downloaded.
      expect(server.requests, isEmpty);
      // And the refusal names both numbers.
      Object? thrown;
      try {
        await acquireComponent(
          url: url,
          sha512Hash: gz.sha512,
          targetDir: targetDir,
          installMarker: installMarker,
          minFreeBytes: 1 << 50,
        );
      } catch (e) {
        thrown = e;
      }
      expect(thrown, isA<InsufficientSpaceException>());
      expect(thrown.toString(), contains('available'));
    });
  });

  group('SHA-512 gate', () {
    test('matching checksum proceeds to install', () async {
      final gz = _fixtureTarGz(
        entries: [_FixtureEntry('bin/java', 'JVM-PLACEHOLDER', mode: 493)],
      );
      final url = server.serve('runtime.tar.gz', gz.body);

      final result = await acquireComponent(
        url: url,
        sha512Hash: gz.sha512,
        targetDir: targetDir,
        installMarker: installMarker,
      );

      expect(result, equals(targetDir));
      expect(await File(installMarker).exists(), isTrue);
    });

    test('mismatched checksum deletes the download and fails loudly', () async {
      final gz = _fixtureTarGz(
        entries: [_FixtureEntry('bin/java', 'JVM-PLACEHOLDER', mode: 493)],
      );
      final url = server.serve('runtime.tar.gz', gz.body);

      await expectLater(
        acquireComponent(
          url: url,
          sha512Hash:
              'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855',
          targetDir: targetDir,
          installMarker: installMarker,
        ),
        throwsA(isA<ChecksumMismatchException>()),
      );

      // The bad file is gone — never resumable from a corrupt download.
      expect(await File('$targetDir/download.tmp').exists(), isFalse);
      // No marker, no install.
      expect(await File(installMarker).exists(), isFalse);
    });
  });

  group('extraction (isolate, mode bits)', () {
    test('extracts entries with the archive\'s mode bits applied', () async {
      final gz = _fixtureTarGz(
        entries: [
          _FixtureEntry('bin/java', 'JVM-PLACEHOLDER', mode: 493),
          _FixtureEntry('lib/libjvm.so', 'X' * 4096, mode: 420),
          _FixtureEntry('release', 'JAVA_VERSION="21"\n', mode: 420),
        ],
      );
      final url = server.serve('runtime.tar.gz', gz.body);

      await acquireComponent(
        url: url,
        sha512Hash: gz.sha512,
        targetDir: targetDir,
        installMarker: installMarker,
      );

      final java = File('$targetDir/bin/java');
      expect(await java.exists(), isTrue);
      expect(await java.readAsString(), equals('JVM-PLACEHOLDER'));
      // The executable bit comes from the tar header, not a heuristic.
      expect(
        _permBits(java.path) & 0x49,
        isNot(equals(0)),
        reason: 'bin/java must carry the executable bit from the archive',
      );

      final libjvm = File('$targetDir/lib/libjvm.so');
      expect(await libjvm.exists(), isTrue);
      expect(
        _permBits(libjvm.path) & 0x49,
        equals(0),
        reason: 'non-executable entries must not gain the exec bit',
      );
      expect((await libjvm.length()), equals(4096));
    });

    test(
      'extraction runs off the main isolate (test isolate stays responsive)',
      () async {
        // ~32 MB of pseudo-random content: extraction takes long enough that a
        // main-isolate decode would starve this timer. (A 4 KB payload finishes
        // inside the first timer window and the test can never fail.)
        final pattern = List.generate(4096, (i) => (i * 7919) % 256);
        final payload = <int>[for (var i = 0; i < 8192; i++) ...pattern];
        final gz = _fixtureTarGz(
          entries: [_FixtureEntry('big/blob', payload, mode: 420)],
        );
        final url = server.serve('runtime.tar.gz', gz.body);

        var heartbeat = 0;
        final timer = Timer.periodic(
          const Duration(milliseconds: 50),
          (_) => heartbeat++,
        );
        try {
          await acquireComponent(
            url: url,
            sha512Hash: gz.sha512,
            targetDir: targetDir,
            installMarker: installMarker,
          );
        } finally {
          timer.cancel();
        }
        // The periodic timer kept firing while the pipeline ran.
        expect(heartbeat, greaterThan(0));
        expect(await File('$targetDir/big/blob').exists(), isTrue);
      },
    );
  });

  group('install marker (idempotency)', () {
    test(
      'a completed install is detected by marker, not directory presence',
      () async {
        final gz = _fixtureTarGz(
          entries: [_FixtureEntry('bin/java', 'JVM-PLACEHOLDER', mode: 493)],
        );
        final url = server.serve('runtime.tar.gz', gz.body);

        // First run installs.
        await acquireComponent(
          url: url,
          sha512Hash: gz.sha512,
          targetDir: targetDir,
          installMarker: installMarker,
        );

        // Second run must not touch the network at all.
        server.requests.clear();
        final result = await acquireComponent(
          url:
              'http://127.0.0.1:1/unreachable.tar.gz', // would fail if contacted
          sha512Hash: gz.sha512,
          targetDir: targetDir,
          installMarker: installMarker,
        );

        expect(result, equals(targetDir));
        expect(
          server.requests,
          isEmpty,
          reason: 'completed installs are marker-detected: no network',
        );
        expect(await File(installMarker).exists(), isTrue);
      },
    );

    test(
      'directory without a marker is NOT a completed install (re-acquires)',
      () async {
        final gz = _fixtureTarGz(
          entries: [_FixtureEntry('bin/java', 'JVM-PLACEHOLDER', mode: 493)],
        );
        final url = server.serve('runtime.tar.gz', gz.body);

        // Pre-create the directory with content but NO marker: the exact
        // corrupted-install situation ADR-0005 calls out.
        final stale = File('$targetDir/bin/java');
        await stale.create(recursive: true);
        await stale.writeAsString('corrupt-leftover');

        await acquireComponent(
          url: url,
          sha512Hash: gz.sha512,
          targetDir: targetDir,
          installMarker: installMarker,
        );

        // The stale leftover was replaced by the real install.
        expect(await File(installMarker).exists(), isTrue);
        expect(
          await File('$targetDir/bin/java').readAsString(),
          equals('JVM-PLACEHOLDER'),
        );
      },
    );

    test(
      're-run after interrupted extraction cleans the partial target',
      () async {
        final gz = _fixtureTarGz(
          entries: [_FixtureEntry('bin/java', 'JVM-PLACEHOLDER', mode: 493)],
        );
        final goodUrl = server.serve('runtime.tar.gz', gz.body);

        // First attempt: checksum failure mid-pipeline (simulates an install
        // interrupted between download and extraction for a different asset).
        await expectLater(
          acquireComponent(
            url: goodUrl,
            sha512Hash: 'deadbeef',
            targetDir: targetDir,
            installMarker: installMarker,
          ),
          throwsA(anything),
        );
        // Wait: checksum failure deletes only the .tmp; extraction cleanup is
        // what wipes the target. So re-stage garbage to represent a partial
        // extraction and confirm the next good run replaces it cleanly.
        await Directory('$targetDir/bin').create(recursive: true);
        await File('$targetDir/bin/java').writeAsString('partial-garbage');

        final result = await acquireComponent(
          url: goodUrl,
          sha512Hash: gz.sha512,
          targetDir: targetDir,
          installMarker: installMarker,
        );

        expect(result, equals(targetDir));
        expect(
          await File('$targetDir/bin/java').readAsString(),
          equals('JVM-PLACEHOLDER'),
        );
        expect(await File(installMarker).exists(), isTrue);
      },
    );
  });

  group('idempotent re-run (fixture-scale, full loop)', () {
    test(
      'second full acquisition is a no-op returning the same path',
      () async {
        final gz = _fixtureTarGz(
          entries: [
            _FixtureEntry('bin/java', 'JVM-PLACEHOLDER', mode: 493),
            _FixtureEntry('release', 'JAVA_VERSION="21"\n', mode: 420),
          ],
        );
        final url = server.serve('runtime.tar.gz', gz.body);

        final first = await acquireComponent(
          url: url,
          sha512Hash: gz.sha512,
          targetDir: targetDir,
          installMarker: installMarker,
        );
        final markerTime = await File(installMarker).lastModified();

        final second = await acquireComponent(
          url: url,
          sha512Hash: gz.sha512,
          targetDir: targetDir,
          installMarker: installMarker,
        );

        expect(second, equals(first));
        // Marker untouched: the second run never got as far as writing one.
        expect(await File(installMarker).lastModified(), equals(markerTime));
        // Temp files cleaned after the first install.
        expect(await File('$targetDir/download.tmp').exists(), isFalse);
      },
    );
  });
}

/// Read the POSIX permission bits (low 9) of a path via stat.
int _permBits(String path) {
  final result = Process.runSync('stat', ['-c', '%a', path]);
  return int.parse(result.stdout.toString().trim(), radix: 8) & 0x1FF;
}

// ---------------------------------------------------------------------------
// Fixture archive builder + loopback fixture server
// ---------------------------------------------------------------------------

class _FixtureEntry {
  /// [content] may be a String (encoded as UTF-8) or byte list.
  _FixtureEntry(this.name, dynamic content, {this.mode = 420})
    : content = content is String ? content.codeUnits : content as List<int>;

  final String name;
  final List<int> content;
  final int mode;
}

class _FixtureArchive {
  _FixtureArchive._(this.body, this.sha512);

  factory _FixtureArchive(List<int> body) {
    // Qualified access: the field name shadows the crypto sha512 constant.
    final hash = sha512Hash(body);
    return _FixtureArchive._(body, hash);
  }

  final List<int> body;
  final String sha512;
}

/// SHA-512 of a byte list (indirection avoids the _FixtureArchive.sha512
/// field shadowing the crypto package constant inside that class).
String sha512Hash(List<int> bytes) => sha512.convert(bytes).toString();

/// Build a real tar.gz in memory (fixture-scale: a few KB).
_FixtureArchive _fixtureTarGz({required List<_FixtureEntry> entries}) {
  final archive = Archive();
  final seenDirs = <String>{};

  void addDir(String dirPath) {
    var dir = dirPath;
    while (dir.isNotEmpty && !seenDirs.contains(dir)) {
      seenDirs.add(dir);
      final df = ArchiveFile(dir, 0, <int>[]);
      df.isFile = false;
      df.mode = 493;
      archive.addFile(df);
      final slash = dir.lastIndexOf('/');
      dir = slash == -1 ? '' : dir.substring(0, slash);
    }
  }

  for (final e in entries) {
    final slash = e.name.lastIndexOf('/');
    if (slash != -1) addDir(e.name.substring(0, slash));
    final f = ArchiveFile(e.name, e.content.length, e.content);
    f.mode = e.mode;
    archive.addFile(f);
  }

  final tar = TarEncoder().encode(archive);
  final gz = GZipEncoder().encode(tar)!;
  return _FixtureArchive(gz);
}
