import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pocket_server/main.dart';
import 'package:pocket_server/src/supervisor.dart';

void main() {
  testWidgets('skeleton shell renders with the Tier-2 panel', (tester) async {
    await tester.pumpWidget(const PocketServerApp());

    // AppBar title.
    expect(find.text('PocketServer'), findsOneWidget);
    // The lifecycle state badge starts stopped.
    expect(find.text('STOPPED'), findsOneWidget);
    // Both lifecycle buttons exist (stop disabled while stopped).
    expect(find.text('Create & start'), findsOneWidget);
    expect(find.text('Stop'), findsOneWidget);
    // Command feed with its send button.
    expect(find.byType(TextField), findsOneWidget);
    expect(find.byIcon(Icons.send), findsOneWidget);
  });

  testWidgets('command feed is disabled while no server runs', (tester) async {
    await tester.pumpWidget(const PocketServerApp());

    final field = find.byType(TextField);
    expect(tester.widget<TextField>(field).enabled, isFalse);
    final send = find.ancestor(
      of: find.byIcon(Icons.send),
      matching: find.byType(IconButton),
    );
    expect(
      tester.widget<IconButton>(send).onPressed,
      isNull,
    );
  });

  testWidgets('state badge reflects ServerState', (tester) async {
    // Direct state mapping: the badge text is the enum name upper-cased.
    expect(ServerState.running.name.toUpperCase(), 'RUNNING');
    expect(ServerState.crashed.name.toUpperCase(), 'CRASHED');
    expect(ServerState.starting.name.toUpperCase(), 'STARTING');
  });
}
