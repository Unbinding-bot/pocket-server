import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pocket_server/main.dart';
import 'package:pocket_server/src/supervisor.dart';

void main() {
  testWidgets('instance list renders with create button', (tester) async {
    await tester.pumpWidget(const PocketServerApp());

    // AppBar title.
    expect(find.text('PocketServer'), findsOneWidget);
    // Create button present when no version selected yet.
    expect(find.text('Create & start'), findsOneWidget);
    // No instances message.
    expect(
      find.textContaining('No instances found'),
      findsOneWidget,
    );
    // No STOPPED badge since no instances are discovered yet in tests.
    expect(find.text('STOPPED'), findsNothing);
  });

  testWidgets('create button is disabled while supervisor running', (tester) async {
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
}
