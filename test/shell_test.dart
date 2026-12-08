import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pocket_server/main.dart';

void main() {
  testWidgets('skeleton shell renders', (tester) async {
    await tester.pumpWidget(const PocketServerApp());

    expect(find.text('PocketServer'), findsNWidgets(2)); // AppBar + headline
    expect(find.text('v1 skeleton'), findsOneWidget);
    expect(find.byIcon(Icons.dns), findsOneWidget);
  });
}
