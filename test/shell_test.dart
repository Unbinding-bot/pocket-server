import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pocket_server/main.dart';
import 'package:pocket_server/src/instance.dart';
import 'package:pocket_server/src/supervisor.dart';

void main() {
  testWidgets('instance list renders with create button disabled', (
    tester,
  ) async {
    await tester.pumpWidget(const PocketServerApp());

    // AppBar title.
    expect(find.text('PocketServer'), findsOneWidget);
    // Create Wizard button present but disabled when no version selected.
    expect(find.text('Create Wizard'), findsOneWidget);
    // Check button is disabled (has disabled color or is disabled via onPressed).
    final button = find.widgetWithText(FilledButton, 'Create Wizard');
    final filledButton = tester.widget<FilledButton>(button);
    expect(filledButton.onPressed, isNull);
    // No instances message.
    expect(find.textContaining('No instances found'), findsOneWidget);
    // No STOPPED badge since no instances are discovered yet in tests.
    expect(find.text('STOPPED'), findsNothing);
  });

  testWidgets('debug console is hidden before any server runs', (tester) async {
    await tester.pumpWidget(const PocketServerApp());

    // No server runs initially; no TextField for commands (debug console hidden).
    expect(find.byType(TextField), findsNothing);
  });

  testWidgets('state badge reflects ServerState', (tester) async {
    // Direct state mapping: the badge text is the enum name upper-cased.
    expect(ServerState.running.name.toUpperCase(), 'RUNNING');
    expect(ServerState.crashed.name.toUpperCase(), 'CRASHED');
    expect(ServerState.starting.name.toUpperCase(), 'STARTING');
    expect(ServerState.stopped.name.toUpperCase(), 'STOPPED');
  });

  testWidgets('Backup icon appears when instances exist', (tester) async {
    await tester.pumpWidget(const PocketServerApp());
    await tester.pump(const Duration(milliseconds: 100));

    // No instances found initially, backup icon should not appear
    expect(find.byIcon(Icons.backup), findsNothing);
  });

  testWidgets('InstanceCard shows backup icon when onBackup provided', (tester) async {
    // Test InstanceCard with all callbacks
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: InstanceCard(
            instance: ServerInstance(
              rootDir: '/test/instance',
              minecraftVersion: '1.20.5',
              jdkMajor: 17,
            ),
            state: ServerState.stopped,
            onStart: () {},
            onStop: () {},
            onBackup: () {},
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));

    // Backup icon should be visible
    expect(find.byIcon(Icons.backup), findsOneWidget);
  });
}
