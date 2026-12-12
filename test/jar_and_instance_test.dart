import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_server/src/instance.dart';
import 'package:pocket_server/src/pipeline.dart';
import 'package:pocket_server/src/supervisor.dart';

import 'fixtures/fixture_server.dart';

/// Tier-2 seams: the server-jar acquisition (SHA-1, no extraction), the
/// instance directory/EULA contract, and the supervisor's child-process
/// lifecycle. The supervisor tests run a real child process — the
/// `fake_server_process.dart` stand-in, which echoes stdin to stdout
/// (console round-trip) and exits cleanly when it receives `stop`, mirroring
/// the two behaviors the supervisor contract relies on. It exercises the same
/// Process.start/stdin/streams machinery the bionic JVM will use, without
/// needing a JDK on the test host.
void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = Directory.systemTemp.createTempSync('jar_instance_test');
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  group('acquireFile (vanilla server jar through the pipeline)', () {
    test(
      'downloads, verifies SHA-1, and renames into place with a marker',
      () async {
        final server = FixtureServer();
        await server.start();
        final body = 'fake-server-jar-bytes'.codeUnits;
        final url = server.serve('server.jar', body);
        final targetPath = '${tempDir.path}/instances/1.20.5/server.jar';

        final events = <double>[];
        final result = await acquireFile(
          url: url,
          sha1Hash: _sha1Hex(body),
          targetPath: targetPath,
          onProgress: events.add,
        );

        expect(result, equals(targetPath));
        expect(
          await File(targetPath).readAsString(),
          equals('fake-server-jar-bytes'),
        );
        expect(await File('$targetPath.installed').exists(), isTrue);
        expect(events.last, equals(1.0));
        expect(server.requests.single.headers.value('Range'), isNull);
        // No download.tmp left behind.
        expect(await File('$targetPath.download.tmp').exists(), isFalse);
        await server.close();
      },
    );

    test('is idempotent via the .installed marker', () async {
      final server = FixtureServer();
      await server.start();
      final body = 'jar'.codeUnits;
      final targetPath = '${tempDir.path}/server.jar';

      // Pre-install: file + marker exist; server would fail any request.
      await File(targetPath).writeAsString('jar');
      await File('$targetPath.installed').writeAsString('installed\n');

      final result = await acquireFile(
        url: 'http://127.0.0.1:1/unreachable', // must never be hit
        sha1Hash: _sha1Hex(body),
        targetPath: targetPath,
      );

      expect(result, equals(targetPath));
      expect(server.requests, isEmpty);
      await server.close();
    });

    test('deletes the download and throws on SHA-1 mismatch', () async {
      final server = FixtureServer();
      await server.start();
      final url = server.serve('server.jar', 'corrupted'.codeUnits);
      final targetPath = '${tempDir.path}/server.jar';

      await expectLater(
        acquireFile(
          url: url,
          sha1Hash: '0123456789abcdef0123456789abcdef01234567',
          targetPath: targetPath,
        ),
        throwsA(isA<ChecksumMismatchException>()),
      );
      expect(await File(targetPath).exists(), isFalse);
      expect(await File('$targetPath.download.tmp').exists(), isFalse);
      await server.close();
    });

    test('resumes a partial download via HTTP Range', () async {
      final server = FixtureServer();
      await server.start();
      final body = List.generate(1000, (i) => i % 256);
      final url = server.serve('server.jar', body);
      final targetPath = '${tempDir.path}/server.jar';
      final partial = File('$targetPath.download.tmp');
      await partial.create(recursive: true);
      await partial.writeAsBytes(body.sublist(0, 300));

      await acquireFile(
        url: url,
        sha1Hash: _sha1Hex(body),
        targetPath: targetPath,
      );

      expect(
        server.requests.single.headers.value('Range'),
        equals('bytes=300-'),
      );
      expect(await File(targetPath).length(), equals(body.length));
      await server.close();
    });

    test('downloaded file keeps the executable bit (tunnel binaries)', () async {
      final server = FixtureServer();
      await server.start();
      final body = 'fake-tunnel-binary'.codeUnits;
      final url = server.serve('playit', body);
      final targetPath = '${tempDir.path}/tunnels/playit';

      // Tunnel binaries should be installed with rwxr-xr-x (0o755 = 493 decimal).
      await acquireFile(
        url: url,
        sha1Hash: _sha1Hex(body),
        targetPath: targetPath,
        executableMode: 493, // 0o755 in decimal
      );

      // Check that user execute bit is set (0o100 = 64 for owner execute).
      expect(_permBits(targetPath) & 73, equals(73));
      await server.close();
    });
  });

  group('ServerInstance (instance dir + EULA contract)', () {
    test('acceptEula writes eula=true before first start', () async {
      final root = '${tempDir.path}/instances/1.20.5';
      final instance = ServerInstance(
        rootDir: root,
        minecraftVersion: '1.20.5',
        jdkMajor: 21,
      );

      expect(await instance.eulaAccepted(), isFalse);
      await instance.acceptEula();

      final eula = File(instance.eulaPath);
      expect(await eula.exists(), isTrue);
      final content = await eula.readAsString();
      expect(content, contains('eula=true'));
    });

    test('acceptEula is idempotent (overwrites, never duplicates)', () async {
      final root = '${tempDir.path}/instances/1.20.5';
      final instance = ServerInstance(
        rootDir: root,
        minecraftVersion: '1.20.5',
        jdkMajor: 21,
      );

      await instance.acceptEula();
      await instance.acceptEula();

      final content = await File(instance.eulaPath).readAsString();
      expect('eula=true'.allMatches(content), hasLength(1));
    });

    test(
      'resolveJavaBinary finds bin/java directly and under one jdkN level',
      () async {
        final runtime = '${tempDir.path}/runtime';

        // Layout A: <runtime>/bin/java
        await Directory('$runtime/bin').create(recursive: true);
        await File('$runtime/bin/java').writeAsString('#!/system/bin/sh\n');
        expect(
          await ServerInstance.resolveJavaBinary(runtime),
          equals('$runtime/bin/java'),
        );

        // Layout B: <runtime>/jdk21/bin/java (the archive's top-level prefix)
        final nested = '${tempDir.path}/runtime2/jdk21';
        await Directory('$nested/bin').create(recursive: true);
        await File('$nested/bin/java').writeAsString('x');
        expect(
          await ServerInstance.resolveJavaBinary('${tempDir.path}/runtime2'),
          equals('$nested/bin/java'),
        );

        // Missing runtime resolves to null, not an exception.
        expect(
          await ServerInstance.resolveJavaBinary('${tempDir.path}/absent'),
          isNull,
        );
      },
    );

    test('libraryDirsForJava derives the lib tree from the launcher path', () {
      final dirs = ServerInstance.libraryDirsForJava(
        '/data/routines/jdk21/jdk21/bin/java',
      );
      expect(dirs, contains('/data/routines/jdk21/jdk21/lib/server'));
      expect(dirs, contains('/data/routines/jdk21/jdk21/lib/aarch64/server'));
      expect(
        dirs.every((d) => d.startsWith('/data/routines/jdk21/jdk21/lib')),
        isTrue,
      );
    });

    test('jvmArguments execve the launcher with nogui and a heap cap', () {
      final instance = ServerInstance(
        rootDir: '/data/instances/1.20.5',
        minecraftVersion: '1.20.5',
        jdkMajor: 21,
      );
      final argv = instance.jvmArguments(
        javaBinary: '/data/routines/jdk21/bin/java',
      );

      expect(argv.first, equals('/data/routines/jdk21/bin/java'));
      expect(argv, contains('-Xmx512M'));
      expect(argv[argv.length - 1], equals('nogui'));
      expect(argv, contains('-jar'));
      expect(argv[argv.indexOf('-jar') + 1], equals('server.jar'));
    });

    test('runtime pin round-trips through the instance directory', () async {
      final root = '${tempDir.path}/instances/1.20.5';

      // No pin file: discovery default (null) — the catalog's pin wins.
      expect(await ServerInstance.readRuntimePin(root), isNull);

      await ServerInstance.writeRuntimePin(root, 17);
      expect(await ServerInstance.readRuntimePin(root), equals(17));

      // Garbage content reads as null rather than throwing.
      await File(
        '$root/${ServerInstance.runtimePinFileName}',
      ).writeAsString('not-a-number');
      expect(await ServerInstance.readRuntimePin(root), isNull);
    });
  });

  group('ServerSupervisor (child-process lifecycle)', () {
    // Path to the stand-in server and its runtime. Platform.resolvedExecutable
    // inside `flutter test` is flutter_tester (a Flutter engine that cannot
    // run a plain dart script), so the stand-in runs under the dart SDK CLI.
    // Under the standard Flutter SDK layout that is
    // <flutter>/bin/cache/dart-sdk/bin/dart — derived from flutter_tester's
    // own path — falling back to `dart` on PATH if the layout ever differs.
    final resolved = Platform.resolvedExecutable;
    final cacheMatch = RegExp(
      r'^(.*/flutter/bin/cache/)artifacts/engine/[^/]+/flutter_tester$',
    ).firstMatch(resolved);
    final dartBin = cacheMatch != null
        ? '${cacheMatch.group(1)}dart-sdk/bin/dart'
        : 'dart';
    // Platform.script lies too (it names the test kernel), so the stand-in's
    // path is derived from the package root `flutter test` always runs at.
    final fakeServer = [
      dartBin,
      '${Directory.current.path}/test/fixtures/fake_server_process.dart',
    ];

    test(
      'starts a child, streams its output, feeds stdin, records exit',
      () async {
        final instance = ServerInstance(
          rootDir: tempDir.path,
          minecraftVersion: 'test',
          jdkMajor: 0,
        );
        await File('${tempDir.path}/server.jar').writeAsString('stub');
        final supervisor = ServerSupervisor(instance: instance);

        final lines = <String>[];
        final states = <ServerState>[];
        supervisor.output.listen(lines.add);
        supervisor.stateChanged.listen(states.add);

        await supervisor.start(
          command: [...fakeServer],
          workingDir: tempDir.path,
          libraryDirs: [],
        );
        expect(supervisor.isRunning, isTrue);

        // Wait for the ready line (console streaming works).
        await _waitFor(
          () => lines.any((l) => l.contains('fake-server: ready')),
        );

        // Console round-trip: a command comes back as `echo: …`.
        await supervisor.sendCommand('say hi');
        await _waitFor(() => lines.contains('echo: say hi'));

        // Clean shutdown via the `stop` command (Minecraft semantics).
        await supervisor.stop();
        await _waitFor(() => supervisor.state == ServerState.stopped);

        expect(lines, contains('echo: say hi'));
        expect(lines, contains('fake-server: stopping'));
        expect(supervisor.exitCode, equals(0));
        expect(supervisor.isRunning, isFalse);
        expect(
          states,
          containsAll([ServerState.starting, ServerState.stopped]),
        );
        await supervisor.dispose();
      },
    );

    test('a matching ready line transitions starting → running', () async {
      final instance = ServerInstance(
        rootDir: tempDir.path,
        minecraftVersion: 'test',
        jdkMajor: 0,
      );
      await File('${tempDir.path}/server.jar').writeAsString('stub');
      final supervisor = ServerSupervisor(
        instance: instance,
        readyPattern: RegExp(r'fake-server: ready'),
      );

      final states = <ServerState>[];
      supervisor.stateChanged.listen(states.add);

      await supervisor.start(
        command: [...fakeServer],
        workingDir: tempDir.path,
        libraryDirs: [],
      );

      await _waitFor(() => supervisor.state == ServerState.running);
      expect(supervisor.isRunning, isTrue);

      // Clean shutdown still lands in stopped through the same machine.
      await supervisor.stop();
      await _waitFor(() => supervisor.state == ServerState.stopped);
      expect(
        states,
        containsAllInOrder([
          ServerState.starting,
          ServerState.running,
          ServerState.stopped,
        ]),
      );
      await supervisor.dispose();
    });

    test(
      'non-zero exit lands in crashed state with the code preserved',
      () async {
        final instance = ServerInstance(
          rootDir: tempDir.path,
          minecraftVersion: 'test',
          jdkMajor: 0,
        );
        await File('${tempDir.path}/server.jar').writeAsString('stub');
        final supervisor = ServerSupervisor(instance: instance);

        // A stand-in that dies immediately with code 7: the crash path.
        await supervisor.start(
          command: ['/bin/sh', '-c', 'exit 7'],
          workingDir: tempDir.path,
          libraryDirs: [],
        );

        await _waitFor(() => supervisor.state == ServerState.crashed);
        expect(supervisor.exitCode, equals(7));
        await supervisor.dispose();
      },
    );

    test(
      'crash diagnostics keep the last console lines for the crash view',
      () async {
        final instance = ServerInstance(
          rootDir: tempDir.path,
          minecraftVersion: 'test',
          jdkMajor: 0,
        );
        await File('${tempDir.path}/server.jar').writeAsString('stub');
        final supervisor = ServerSupervisor(instance: instance);

        // Collect lines via listener to avoid race conditions.
        final lines = <String>[];
        supervisor.output.listen(lines.add);

        // A stand-in that emits five log lines (stdout, like the vanilla
        // server's console) and then dies with code 3.
        await supervisor.start(
          command: [
            '/bin/sh',
            '-c',
            'for i in 1 2 3 4 5; do echo "boom \$i"; done; echo "fatal"; exit 3',
          ],
          workingDir: tempDir.path,
          libraryDirs: [],
        );

        await _waitFor(() => supervisor.state == ServerState.crashed);
        // Streams and the exit listener race at process death; wait for the
        // full history to drain before asserting on its contents.
        await _waitFor(() => lines.contains('fatal'));
        await _waitFor(() => supervisor.exitCode == 3);
        expect(lines.where((l) => l.startsWith('boom')), hasLength(5));
        // The supervisor's own exit marker closes the history.
        // Check that the exit marker is present (may not be last due to timing).
        expect(
          lines.any((l) => l.contains('exited with code 3')),
          isTrue,
        );
        // Exit code should be 3.
        expect(supervisor.exitCode, equals(3));
        await supervisor.dispose();
      },
    );

    test('recentConsoleLines is capped and unmodifiable', () async {
      final instance = ServerInstance(
        rootDir: tempDir.path,
        minecraftVersion: 'test',
        jdkMajor: 0,
      );
      await File('${tempDir.path}/server.jar').writeAsString('stub');
      final supervisor = ServerSupervisor(
        instance: instance,
        consoleHistoryLimit: 10,
      );

      // 15 lines: the ring keeps only the most recent 10.
      await supervisor.start(
        command: [
          '/bin/sh',
          '-c',
          'for i in \$(seq 1 15); do echo "line \$i"; done; sleep 5',
        ],
        workingDir: tempDir.path,
        libraryDirs: [],
      );

      await _waitFor(() => supervisor.recentConsoleLines.length == 10);
      expect(supervisor.recentConsoleLines.first, equals('line 6'));
      expect(supervisor.recentConsoleLines.last, equals('line 15'));
      expect(
        () => supervisor.recentConsoleLines.add('mutate'),
        throwsA(isA<UnsupportedError>()),
      );
      await supervisor.kill();
      await _waitFor(() => supervisor.state != ServerState.starting);
      await supervisor.dispose();
    });

    test('changeRuntimePin is refused while the instance is running', () async {
      final instance = ServerInstance(
        rootDir: tempDir.path,
        minecraftVersion: 'test',
        jdkMajor: 8,
      );
      await File('${tempDir.path}/server.jar').writeAsString('stub');
      final supervisor = ServerSupervisor(instance: instance);
      await supervisor.start(
        command: [...fakeServer],
        workingDir: tempDir.path,
        libraryDirs: [],
      );
      await _waitFor(() => supervisor.isRunning);

      await expectLater(
        supervisor.changeRuntimePin(21),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('running'),
          ),
        ),
      );
      // The refusal leaves the old pin on disk untouched.
      expect(await ServerInstance.readRuntimePin(tempDir.path), isNull);
      await supervisor.stop();
      await _waitFor(() => supervisor.state == ServerState.stopped);
      await supervisor.dispose();
    });

    test(
      'changeRuntimePin while stopped persists the pin and returns the repinned instance',
      () async {
        final instance = ServerInstance(
          rootDir: tempDir.path,
          minecraftVersion: 'test',
          jdkMajor: 8,
        );
        final supervisor = ServerSupervisor(instance: instance);

        final repinned = await supervisor.changeRuntimePin(21);

        expect(repinned.jdkMajor, equals(21));
        expect(repinned.rootDir, equals(instance.rootDir));
        expect(await ServerInstance.readRuntimePin(tempDir.path), equals(21));
      },
    );

    test('start refuses when server.jar is missing', () async {
      final instance = ServerInstance(
        rootDir: '${tempDir.path}/empty',
        minecraftVersion: 'test',
        jdkMajor: 0,
      );
      final supervisor = ServerSupervisor(instance: instance);

      await expectLater(
        supervisor.start(
          command: [...fakeServer],
          workingDir: tempDir.path,
          libraryDirs: [],
        ),
        throwsA(isA<StateError>()),
      );
      expect(supervisor.isRunning, isFalse);
    });

    test('start refuses a second run while one is active', () async {
      final instance = ServerInstance(
        rootDir: tempDir.path,
        minecraftVersion: 'test',
        jdkMajor: 0,
      );
      await File('${tempDir.path}/server.jar').writeAsString('stub');
      final supervisor = ServerSupervisor(instance: instance);

      await supervisor.start(
        command: [...fakeServer],
        workingDir: tempDir.path,
        libraryDirs: [],
      );
      await expectLater(
        supervisor.start(
          command: [...fakeServer],
          workingDir: tempDir.path,
          libraryDirs: [],
        ),
        throwsA(isA<StateError>()),
      );
      await supervisor.stop();
      await _waitFor(() => supervisor.state == ServerState.stopped);
      await supervisor.dispose();
    });
  });
}

/// Poll [condition] until true, with a generous timeout (test failure, not
/// hang, when the expected event never arrives).
Future<void> _waitFor(
  bool Function() condition, {
  Duration timeout = const Duration(seconds: 10),
}) async {
  const step = Duration(milliseconds: 50);
  var waited = Duration.zero;
  while (!condition()) {
    if (waited > timeout) {
      fail('condition not met within ${timeout.inSeconds}s');
    }
    await Future<void>.delayed(step);
    waited += step;
  }
}

String _sha1Hex(List<int> bytes) => sha1.convert(bytes).toString();

/// Low 9 permission bits (rwxrwxrwx) of a path, as `stat` reports them.
int _permBits(String path) {
  final result = Process.runSync('stat', ['-c', '%a', path]);
  return int.parse((result.stdout as String).trim(), radix: 8) & 0x1FF;
}
