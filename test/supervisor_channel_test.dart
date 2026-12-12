import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pocket_server/src/supervisor.dart';
import 'package:pocket_server/src/supervisor_channel.dart';

/// Channel contract tests for the foreground service supervisor channel.
/// These tests verify the message shapes for UI↔service communication.
/// Channel name: 'pocket_server/supervisor'
///
/// Message shapes:
/// - UI calls:
///   - start: {instanceKey, command: [...], workingDir, libraryDirs: [...]}
///   - stop: {instanceKey}
///   - sendCommand: {instanceKey, command: "string"}
///   - status: {instanceKey} → returns {state: String, exitCode: int?, isRunning: bool}
///   - startTunnel: {instanceKey, provider, binaryPath, configPath, serverAddress?, secret?}
///   - stopTunnel: {instanceKey}
/// - Service pushes:
///   - consoleLine: {instanceKey, line: "string"}
///   - stateChanged: {instanceKey, state: "stopped|starting|running|crashed"}
///   - exit: {instanceKey, exitCode: int}
///   - tunnelStateChanged: {instanceKey, state: "starting|running|error|stopped"}
///   - tunnelAddress: {instanceKey, address: "host:port"}
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('SupervisorChannel', () {
    late MethodChannel channel;
    late Directory tempDir;
    late TestDefaultBinaryMessenger mockMessenger;

    setUp(() async {
      channel = MethodChannel('pocket_server/supervisor');
      tempDir = Directory.systemTemp.createTempSync('supervisor_channel_test');
      mockMessenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    });

    tearDown(() async {
      await tempDir.delete(recursive: true);
      // Clear any mock handlers
      mockMessenger.setMockMethodCallHandler(channel, null);
    });

    group('start', () {
      test('sends start call with correct shape', () async {
        final instanceKey = '${tempDir.path}/instances/test';
        final command = ['dart', 'fake_server.dart'];
        final workingDir = tempDir.path;
        final libraryDirs = <String>[];

        MethodCall? capturedCall;
        mockMessenger.setMockMethodCallHandler(channel, (
          MethodCall call,
        ) async {
          capturedCall = call;
          return null;
        });

        await channel.invokeMethod('start', {
          'instanceKey': instanceKey,
          'command': command,
          'workingDir': workingDir,
          'libraryDirs': libraryDirs,
        });

        expect(capturedCall, isNotNull);
        expect(capturedCall!.method, equals('start'));
        expect(capturedCall!.arguments['instanceKey'], equals(instanceKey));
        expect(capturedCall!.arguments['command'], equals(command));
        expect(capturedCall!.arguments['workingDir'], equals(workingDir));
        expect(capturedCall!.arguments['libraryDirs'], equals(libraryDirs));
      });

      test('returns success when handler completes', () async {
        mockMessenger.setMockMethodCallHandler(channel, (
          MethodCall call,
        ) async {
          return null;
        });

        final result = await channel.invokeMethod('start', {
          'instanceKey': '${tempDir.path}/test',
          'command': ['dart'],
          'workingDir': tempDir.path,
          'libraryDirs': <String>[],
        });

        expect(result, isNull);
      });

      test('throws on handler error', () async {
        mockMessenger.setMockMethodCallHandler(channel, (
          MethodCall call,
        ) async {
          throw PlatformException(
            code: 'error',
            message: 'Instance already running',
          );
        });

        await expectLater(
          channel.invokeMethod('start', {
            'instanceKey': '${tempDir.path}/test',
            'command': ['dart'],
            'workingDir': tempDir.path,
            'libraryDirs': <String>[],
          }),
          throwsA(isA<PlatformException>()),
        );
      });
    });

    group('stop', () {
      test('sends stop call with instanceKey', () async {
        final instanceKey = '${tempDir.path}/instances/test';

        MethodCall? capturedCall;
        mockMessenger.setMockMethodCallHandler(channel, (
          MethodCall call,
        ) async {
          capturedCall = call;
          return null;
        });

        await channel.invokeMethod('stop', {'instanceKey': instanceKey});

        expect(capturedCall, isNotNull);
        expect(capturedCall!.method, equals('stop'));
        expect(capturedCall!.arguments['instanceKey'], equals(instanceKey));
      });
    });

    group('sendCommand', () {
      test('sends command with instanceKey and command string', () async {
        final instanceKey = '${tempDir.path}/instances/test';
        final command = 'say hi';

        MethodCall? capturedCall;
        mockMessenger.setMockMethodCallHandler(channel, (
          MethodCall call,
        ) async {
          capturedCall = call;
          return null;
        });

        await channel.invokeMethod('sendCommand', {
          'instanceKey': instanceKey,
          'command': command,
        });

        expect(capturedCall, isNotNull);
        expect(capturedCall!.method, equals('sendCommand'));
        expect(capturedCall!.arguments['instanceKey'], equals(instanceKey));
        expect(capturedCall!.arguments['command'], equals(command));
      });
    });

    group('status', () {
      test('calls status and returns state, exitCode, isRunning', () async {
        final instanceKey = '${tempDir.path}/instances/test';

        mockMessenger.setMockMethodCallHandler(channel, (
          MethodCall call,
        ) async {
          return {'state': 'running', 'exitCode': null, 'isRunning': true};
        });

        final result = await channel.invokeMethod('status', {
          'instanceKey': instanceKey,
        });

        expect(result['state'], equals('running'));
        expect(result['exitCode'], isNull);
        expect(result['isRunning'], isTrue);
      });

      test('returns stopped state when not running', () async {
        mockMessenger.setMockMethodCallHandler(channel, (
          MethodCall call,
        ) async {
          return {'state': 'stopped', 'exitCode': 0, 'isRunning': false};
        });

        final result = await channel.invokeMethod('status', {
          'instanceKey': 'test',
        });

        expect(result['state'], equals('stopped'));
        expect(result['exitCode'], equals(0));
        expect(result['isRunning'], isFalse);
      });

      test('client getStatus decodes the codec-roundtripped map', () async {
        // The mock handler's return value travels through the
        // StandardMessageCodec like a real platform call, so the map arrives
        // as Map<Object?, Object?> — the client must not cast it to
        // Map<String, dynamic>.
        mockMessenger.setMockMethodCallHandler(channel, (
          MethodCall call,
        ) async {
          expect(call.method, equals('status'));
          expect(call.arguments['instanceKey'], equals('test'));
          return {'state': 'running', 'exitCode': null, 'isRunning': true};
        });

        final client = SupervisorChannelClient(
          channel: channel,
          serviceChannel: MethodChannel('pocket_server/service'),
        );
        addTearDown(client.dispose);

        final status = await client.getStatus('test');

        expect(status.state, equals(ServerState.running));
        expect(status.exitCode, isNull);
        expect(status.isRunning, isTrue);
      });

      test('client getStatus reports crashed state and exit code', () async {
        mockMessenger.setMockMethodCallHandler(channel, (
          MethodCall call,
        ) async {
          return {'state': 'crashed', 'exitCode': 1, 'isRunning': false};
        });

        final client = SupervisorChannelClient(
          channel: channel,
          serviceChannel: MethodChannel('pocket_server/service'),
        );
        addTearDown(client.dispose);

        final status = await client.getStatus('test');

        expect(status.state, equals(ServerState.crashed));
        expect(status.exitCode, equals(1));
        expect(status.isRunning, isFalse);
      });
    });

    group('push events', () {
      test('consoleLine push includes instanceKey and line', () async {
        final instanceKey = '${tempDir.path}/instances/test';
        final line = 'server.log: Hello World';

        // Capture the handler registered via setMessageHandler
        MessageHandler? capturedHandler;
        mockMessenger.setMessageHandler('pocket_server/supervisor', (
          ByteData? data,
        ) async {
          final codec = const StandardMethodCodec();
          final args = codec.decodeMethodCall(data);
          expect(args.arguments['instanceKey'], equals(instanceKey));
          expect(args.arguments['line'], equals(line));
          capturedHandler = (ByteData? incoming) async {
            return null;
          };
          return null;
        });

        // Simulate service pushing consoleLine
        final codec = const StandardMethodCodec();
        final message = codec.encodeMethodCall(
          MethodCall('consoleLine', {'instanceKey': instanceKey, 'line': line}),
        );
        await mockMessenger.handlePlatformMessage(
          'pocket_server/supervisor',
          message,
          null,
        );

        // Verify the handler was registered
        expect(capturedHandler, isNotNull);
      });

      test('stateChanged push includes instanceKey and state', () async {
        final instanceKey = '${tempDir.path}/instances/test';

        bool handlerCalled = false;
        mockMessenger.setMessageHandler('pocket_server/supervisor', (
          ByteData? data,
        ) async {
          final codec = const StandardMethodCodec();
          final args = codec.decodeMethodCall(data);
          expect(args.arguments['instanceKey'], equals(instanceKey));
          expect(args.arguments['state'], equals('running'));
          handlerCalled = true;
          return null;
        });

        // Simulate service pushing stateChanged
        final codec = const StandardMethodCodec();
        final message = codec.encodeMethodCall(
          MethodCall('stateChanged', {
            'instanceKey': instanceKey,
            'state': 'running',
          }),
        );
        await mockMessenger.handlePlatformMessage(
          'pocket_server/supervisor',
          message,
          null,
        );

        expect(handlerCalled, isTrue);
      });

      test('exit push includes instanceKey and exitCode', () async {
        final instanceKey = '${tempDir.path}/instances/test';
        final exitCode = 0;

        bool handlerCalled = false;
        mockMessenger.setMessageHandler('pocket_server/supervisor', (
          ByteData? data,
        ) async {
          final codec = const StandardMethodCodec();
          final args = codec.decodeMethodCall(data);
          expect(args.arguments['instanceKey'], equals(instanceKey));
          expect(args.arguments['exitCode'], equals(exitCode));
          handlerCalled = true;
          return null;
        });

        // Simulate service pushing exit
        final codec = const StandardMethodCodec();
        final message = codec.encodeMethodCall(
          MethodCall('exit', {
            'instanceKey': instanceKey,
            'exitCode': exitCode,
          }),
        );
        await mockMessenger.handlePlatformMessage(
          'pocket_server/supervisor',
          message,
          null,
        );

        expect(handlerCalled, isTrue);
      });
    });

    group('tunnel lifecycle (T9)', () {
      test('startTunnel sends provider, configPath, and instanceKey', () async {
        final instanceKey = '${tempDir.path}/instances/test';

        MethodCall? capturedCall;
        mockMessenger.setMockMethodCallHandler(channel, (MethodCall call) async {
          capturedCall = call;
          return null;
        });

        final client = SupervisorChannelClient(
          channel: channel,
          serviceChannel: MethodChannel('pocket_server/service'),
        );
        addTearDown(client.dispose);

        await client.startTunnel(
          instanceKey: instanceKey,
          provider: 'playit',
          binaryPath: '${tempDir.path}/tunnels/playit',
          configPath: '$instanceKey/playit.toml',
        );

        expect(capturedCall, isNotNull);
        expect(capturedCall!.method, equals('startTunnel'));
        expect(capturedCall!.arguments['instanceKey'], equals(instanceKey));
        expect(capturedCall!.arguments['provider'], equals('playit'));
        expect(
          capturedCall!.arguments['binaryPath'],
          equals('${tempDir.path}/tunnels/playit'),
        );
        expect(
          capturedCall!.arguments['configPath'],
          equals('$instanceKey/playit.toml'),
        );
      });

      test('startTunnel passes bore server address and optional secret', () async {
        final instanceKey = '${tempDir.path}/instances/test';

        MethodCall? capturedCall;
        mockMessenger.setMockMethodCallHandler(channel, (MethodCall call) async {
          capturedCall = call;
          return null;
        });

        final client = SupervisorChannelClient(
          channel: channel,
          serviceChannel: MethodChannel('pocket_server/service'),
        );
        addTearDown(client.dispose);

        await client.startTunnel(
          instanceKey: instanceKey,
          provider: 'bore',
          binaryPath: '${tempDir.path}/tunnels/bore',
          configPath: '$instanceKey/tunnel.json',
          serverAddress: 'bore.pub',
          secret: 'hunter2',
        );

        expect(capturedCall!.method, equals('startTunnel'));
        expect(capturedCall!.arguments['provider'], equals('bore'));
        expect(capturedCall!.arguments['serverAddress'], equals('bore.pub'));
        expect(capturedCall!.arguments['secret'], equals('hunter2'));
      });

      test('startTunnel without secret sends null, not empty string', () async {
        final instanceKey = '${tempDir.path}/instances/test';

        MethodCall? capturedCall;
        mockMessenger.setMockMethodCallHandler(channel, (MethodCall call) async {
          capturedCall = call;
          return null;
        });

        final client = SupervisorChannelClient(
          channel: channel,
          serviceChannel: MethodChannel('pocket_server/service'),
        );
        addTearDown(client.dispose);

        await client.startTunnel(
          instanceKey: instanceKey,
          provider: 'bore',
          binaryPath: '${tempDir.path}/tunnels/bore',
          configPath: '$instanceKey/tunnel.json',
          serverAddress: 'my.bore.server',
        );

        expect(capturedCall!.arguments.containsKey('secret'), isTrue);
        expect(capturedCall!.arguments['secret'], isNull);
      });

      test('PlatformException from startTunnel propagates', () async {
        final instanceKey = '${tempDir.path}/instances/test';

        mockMessenger.setMockMethodCallHandler(channel, (MethodCall call) async {
          throw PlatformException(code: 'TUNNEL_BINARY_MISSING');
        });

        final client = SupervisorChannelClient(
          channel: channel,
          serviceChannel: MethodChannel('pocket_server/service'),
        );
        addTearDown(client.dispose);

        await expectLater(
          client.startTunnel(
            instanceKey: instanceKey,
            provider: 'playit',
            binaryPath: '${tempDir.path}/tunnels/playit',
            configPath: '$instanceKey/playit.toml',
          ),
          throwsA(
            isA<PlatformException>().having(
              (e) => e.code,
              'code',
              'TUNNEL_BINARY_MISSING',
            ),
          ),
        );
      });

      test('stopTunnel sends stopTunnel call with instanceKey', () async {
        final instanceKey = '${tempDir.path}/instances/test';

        MethodCall? capturedCall;
        mockMessenger.setMockMethodCallHandler(channel, (MethodCall call) async {
          capturedCall = call;
          return null;
        });

        final client = SupervisorChannelClient(
          channel: channel,
          serviceChannel: MethodChannel('pocket_server/service'),
        );
        addTearDown(client.dispose);

        await client.stopTunnel(instanceKey);

        expect(capturedCall!.method, equals('stopTunnel'));
        expect(capturedCall!.arguments['instanceKey'], equals(instanceKey));
      });

      test('tunnelAddress push lands on tunnelAddressChanges stream', () async {
        final instanceKey = '${tempDir.path}/instances/test';

        final client = SupervisorChannelClient(
          channel: channel,
          serviceChannel: MethodChannel('pocket_server/service'),
        );
        addTearDown(client.dispose);

        final addresses = <String>[];
        client.tunnelAddressChanges(instanceKey).listen(addresses.add);

        final codec = const StandardMethodCodec();
        final message = codec.encodeMethodCall(
          MethodCall('tunnelAddress', {
            'instanceKey': instanceKey,
            'address': 'example.playit.gg:25565',
          }),
        );
        await mockMessenger.handlePlatformMessage(
          'pocket_server/supervisor',
          message,
          null,
        );
        await Future<void>.delayed(Duration.zero);

        expect(addresses, equals(['example.playit.gg:25565']));
      });

      test('tunnelStateChanged push carries the tunnel state name', () async {
        final instanceKey = '${tempDir.path}/instances/test';

        final client = SupervisorChannelClient(
          channel: channel,
          serviceChannel: MethodChannel('pocket_server/service'),
        );
        addTearDown(client.dispose);

        final states = <String>[];
        client.tunnelStateChanges(instanceKey).listen(states.add);

        final codec = const StandardMethodCodec();
        final message = codec.encodeMethodCall(
          MethodCall('tunnelStateChanged', {
            'instanceKey': instanceKey,
            'state': 'running',
          }),
        );
        await mockMessenger.handlePlatformMessage(
          'pocket_server/supervisor',
          message,
          null,
        );
        await Future<void>.delayed(Duration.zero);

        expect(states, equals(['running']));
      });
    });
  });
}
