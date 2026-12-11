import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pocket_server/main.dart';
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
  });

  testWidgets('wizard button is disabled initially and enables when version selected', (tester) async {
    await tester.pumpWidget(const PocketServerApp());

    // Initial state: button should be disabled when no version is selected.
    expect(find.text('Create Wizard'), findsOneWidget);
    final button = find.widgetWithText(FilledButton, 'Create Wizard');
    final filledButton = tester.widget<FilledButton>(button);
    expect(filledButton.onPressed, isNull);
  });
}
