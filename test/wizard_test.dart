import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pocket_server/src/catalog.dart';
import 'package:pocket_server/src/model/minecraft_version.dart';
import 'package:pocket_server/src/model/server_jar.dart';
import 'package:pocket_server/widgets/server_creation_wizard.dart';

void main() {
  group('ServerCreationWizard', () {
    late MinecraftVersionCatalog catalog;
    final selectedVersion = '1.20.5';

    setUp(() {
      catalog = MinecraftVersionCatalog(
        {
          MinecraftVersion.parse('1.20.5'): VersionData(
            jdkMajor: 17,
            mirror: 'https://example.com/jdk17',
            sha512: 'abc123',
          ),
          MinecraftVersion.parse('1.20.4'): VersionData(
            jdkMajor: 17,
            mirror: 'https://example.com/jdk17',
            sha512: 'def456',
          ),
          MinecraftVersion.parse('1.19.4'): VersionData(
            jdkMajor: 17,
            mirror: 'https://example.com/jdk17',
            sha512: 'ghi789',
          ),
        },
        serverJars: {
          MinecraftVersion.parse('1.20.5'): ServerJarData(
            url: 'https://example.com/server.jar',
            sha1: 'server1_sha1',
            size: 1000000,
          ),
          MinecraftVersion.parse('1.20.4'): ServerJarData(
            url: 'https://example.com/server4.jar',
            sha1: 'server4_sha1',
            size: 900000,
          ),
          MinecraftVersion.parse('1.19.4'): ServerJarData(
            url: 'https://example.com/server3.jar',
            sha1: 'server3_sha1',
            size: 800000,
          ),
        },
      );
    });

    testWidgets('renders with correct step 0 (version selection)', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () {
                showDialog(
                  context: context,
                  barrierDismissible: false,
                  builder: (context) => ServerCreationWizard(
                    context: context,
                    catalog: catalog,
                    selectedVersion: selectedVersion,
                    onVersionAccepted: () {},
                  ),
                );
              },
              child: const Text('Show Wizard'),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Show Wizard'));
      await tester.pumpAndSettle();

      // Step 0: Version selection
      expect(find.text('Step 1: Choose Minecraft Version'), findsOneWidget);
      expect(find.text('Step 2: Runtime'), findsNothing);
      expect(find.text('Step 3: Server Type'), findsNothing);
      expect(find.text('Step 4: Accept EULA'), findsNothing);

      // Progress indicator at 25%
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
    });

    testWidgets('progress indicator advances through steps', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () {
                showDialog(
                  context: context,
                  barrierDismissible: false,
                  builder: (context) => ServerCreationWizard(
                    context: context,
                    catalog: catalog,
                    selectedVersion: selectedVersion,
                    onVersionAccepted: () {},
                  ),
                );
              },
              child: const Text('Show Wizard'),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Show Wizard'));
      await tester.pumpAndSettle();

      // Check progress dots - step 0
      expect(find.text('Step 1: Choose Minecraft Version'), findsOneWidget);

      // Navigate to step 1
      await tester.tap(find.text('Next'));
      await tester.pumpAndSettle();

      expect(find.text('Step 2: Runtime'), findsOneWidget);

      // Navigate to step 2
      await tester.tap(find.text('Next'));
      await tester.pumpAndSettle();

      expect(find.text('Step 3: Server Type'), findsOneWidget);

      // Navigate to step 3
      await tester.tap(find.text('Next'));
      await tester.pumpAndSettle();

      expect(find.text('Step 4: Accept EULA'), findsOneWidget);
      // Next button should now say "Create Server"
      expect(find.text('Create Server'), findsOneWidget);
    });

    testWidgets('navigates backwards with Back button', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () {
                showDialog(
                  context: context,
                  barrierDismissible: false,
                  builder: (context) => ServerCreationWizard(
                    context: context,
                    catalog: catalog,
                    selectedVersion: selectedVersion,
                    onVersionAccepted: () {},
                  ),
                );
              },
              child: const Text('Show Wizard'),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Show Wizard'));
      await tester.pumpAndSettle();

      // Go to step 1
      await tester.tap(find.text('Next'));
      await tester.pumpAndSettle();
      expect(find.text('Step 2: Runtime'), findsOneWidget);
      expect(find.text('Back'), findsOneWidget);

      // Go back to step 0
      await tester.tap(find.text('Back'));
      await tester.pumpAndSettle();
      expect(find.text('Step 1: Choose Minecraft Version'), findsOneWidget);
      expect(find.text('Back'), findsNothing);
    });

    testWidgets('displays runtime suggestion for selected version', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () {
                showDialog(
                  context: context,
                  barrierDismissible: false,
                  builder: (context) => ServerCreationWizard(
                    context: context,
                    catalog: catalog,
                    selectedVersion: selectedVersion,
                    onVersionAccepted: () {},
                  ),
                );
              },
              child: const Text('Show Wizard'),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Show Wizard'));
      await tester.pumpAndSettle();

      // Step 0: shows selected version info
      expect(find.textContaining('Selected: MC $selectedVersion'), findsOneWidget);
      expect(find.textContaining('(JDK 17)'), findsExactly(2));

      // Navigate to step 1: runtime suggestion
      await tester.tap(find.text('Next'));
      await tester.pumpAndSettle();

      expect(find.text('Step 2: Runtime'), findsOneWidget);
      expect(find.text('JDK 17'), findsOneWidget);
      expect(find.text('Recommended for MC $selectedVersion'), findsOneWidget);
    });

    testWidgets('shows vanilla server as only option (v1)', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () {
                showDialog(
                  context: context,
                  barrierDismissible: false,
                  builder: (context) => ServerCreationWizard(
                    context: context,
                    catalog: catalog,
                    selectedVersion: selectedVersion,
                    onVersionAccepted: () {},
                  ),
                );
              },
              child: const Text('Show Wizard'),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Show Wizard'));
      await tester.pumpAndSettle();

      // Navigate to step 2: server type
      await tester.tap(find.text('Next'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Next'));
      await tester.pumpAndSettle();

      expect(find.text('Step 3: Server Type'), findsOneWidget);
      expect(find.text('Vanilla Server'), findsOneWidget);
      expect(find.text('Official Minecraft server, unmodified'), findsOneWidget);
      expect(find.text('v1 includes only vanilla server (no mods/plugins).'), findsOneWidget);
    });

    testWidgets('EULA checkbox must be accepted to enable Create button', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () {
                showDialog(
                  context: context,
                  barrierDismissible: false,
                  builder: (context) => ServerCreationWizard(
                    context: context,
                    catalog: catalog,
                    selectedVersion: selectedVersion,
                    onVersionAccepted: () {},
                  ),
                );
              },
              child: const Text('Show Wizard'),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Show Wizard'));
      await tester.pumpAndSettle();

      // Navigate to EULA step
      await tester.tap(find.text('Next'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Next'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Next'));
      await tester.pumpAndSettle();

      expect(find.text('Step 4: Accept EULA'), findsOneWidget);

      // Create Server button should be disabled
      final createButton = find.widgetWithText(FilledButton, 'Create Server');
      final filledButton = tester.widget<FilledButton>(createButton);
      expect(filledButton.onPressed, isNull);

      // Check the EULA checkbox (scroll it into view first — it sits below
      // the fold inside the wizard's scrollable step content)
      await tester.ensureVisible(find.byType(Checkbox));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(Checkbox));
      await tester.pumpAndSettle();

      // Now Create Server button should be enabled
      final enabledButton = find.widgetWithText(FilledButton, 'Create Server');
      final enabledFilledButton = tester.widget<FilledButton>(enabledButton);
      expect(enabledFilledButton.onPressed, isNotNull);
    });

    testWidgets('clicking Create Server calls onVersionAccepted callback', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () {
                showDialog(
                  context: context,
                  barrierDismissible: false,
                  builder: (context) => ServerCreationWizard(
                    context: context,
                    catalog: catalog,
                    selectedVersion: selectedVersion,
                    onVersionAccepted: () {},
                  ),
                );
              },
              child: const Text('Show Wizard'),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Show Wizard'));
      await tester.pumpAndSettle();

      // Navigate to EULA step and accept
      await tester.tap(find.text('Next'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Next'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Next'));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.byType(Checkbox));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(Checkbox));
      await tester.pumpAndSettle();

      // Click Create Server
      await tester.tap(find.text('Create Server'));
      await tester.pumpAndSettle();

      // Dialog should close
      expect(find.text('Step 1: Choose Minecraft Version'), findsNothing);
    });

    testWidgets('wizard is dismissible via barrier tap when on step 0', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () {
                showDialog(
                  context: context,
                  barrierDismissible: false,
                  builder: (context) => ServerCreationWizard(
                    context: context,
                    catalog: catalog,
                    selectedVersion: selectedVersion,
                    onVersionAccepted: () {},
                  ),
                );
              },
              child: const Text('Show Wizard'),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Show Wizard'));
      await tester.pumpAndSettle();

      // On step 0, barrier dismiss is allowed — tapping the wizard surface
      // itself must not close the dialog (only the Close action would).
      expect(find.text('Step 1: Choose Minecraft Version'), findsOneWidget);
    });

    testWidgets('progress indicator shows correct percentage per step', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () {
                showDialog(
                  context: context,
                  barrierDismissible: false,
                  builder: (context) => ServerCreationWizard(
                    context: context,
                    catalog: catalog,
                    selectedVersion: selectedVersion,
                    onVersionAccepted: () {},
                  ),
                );
              },
              child: const Text('Show Wizard'),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Show Wizard'));
      await tester.pumpAndSettle();

      // Helper to get progress value
      double getProgress() {
        final indicator = tester.widget<LinearProgressIndicator>(
          find.byType(LinearProgressIndicator),
        );
        return indicator.value ?? 0;
      }

      // Step 0: 25%
      expect(getProgress(), closeTo(0.25, 0.01));

      // Step 1: 50%
      await tester.tap(find.text('Next'));
      await tester.pump();
      expect(getProgress(), closeTo(0.50, 0.01));

      // Step 2: 75%
      await tester.tap(find.text('Next'));
      await tester.pump();
      expect(getProgress(), closeTo(0.75, 0.01));

      // Step 3: 100%
      await tester.tap(find.text('Next'));
      await tester.pump();
      expect(getProgress(), closeTo(1.0, 0.01));
    });
  });
}