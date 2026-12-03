import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";

import "package:reel_change/app.dart";
import "package:reel_change/auth/auth_service.dart";
import "package:reel_change/core/credential_store.dart";
import "package:reel_change/core/settings_store.dart";
import "package:reel_change/inventree/models.dart";
import "package:reel_change/scanner/scanner_page.dart";
import "package:reel_change/ui/home_screen.dart";
import "package:reel_change/ui/splash_screen.dart";
import "package:reel_change/ui/workflow/widgets.dart";
import "package:reel_change/workflow/load_workflow.dart";

void main() {
  testWidgets("No stored login - shows the login screen", (tester) async {
    final auth = AuthService(store: MemoryCredentialStore());

    await tester.pumpWidget(
      SmtApp(auth: auth, settings: SettingsStore(MemorySettingsBackend())),
    );
    await tester.runAsync(auth.restore);
    await tester.pump();

    expect(find.text("Log in to InvenTree"), findsOneWidget);
    expect(find.text("Server address"), findsOneWidget);
    expect(find.text("Username"), findsOneWidget);
    expect(find.text("Password"), findsOneWidget);
    expect(find.text("LOG IN"), findsOneWidget);
  });

  testWidgets("Stored username is pre-filled", (tester) async {
    final store = MemoryCredentialStore()
      ..profile = const ServerProfile(
        server: "https://inventree.example.com/",
        username: "reader",
      );
    final auth = AuthService(store: store);

    await tester.pumpWidget(
      SmtApp(auth: auth, settings: SettingsStore(MemorySettingsBackend())),
    );
    await tester.runAsync(auth.restore);
    await tester.pump();

    expect(find.text("reader"), findsOneWidget);
    expect(find.text("https://inventree.example.com/"), findsOneWidget);
  });

  testWidgets("Plain HTTP to a remote host shows a warning", (tester) async {
    final auth = AuthService(store: MemoryCredentialStore());

    await tester.pumpWidget(
      SmtApp(auth: auth, settings: SettingsStore(MemorySettingsBackend())),
    );
    await tester.runAsync(auth.restore);
    await tester.pump();

    await tester.enterText(
      find.byType(TextField).first,
      "http://inventree.local",
    );
    await tester.pump();
    expect(find.textContaining("Unencrypted"), findsOneWidget);

    await tester.enterText(
      find.byType(TextField).first,
      "http://localhost:8000",
    );
    await tester.pump();
    expect(find.textContaining("Unencrypted"), findsNothing);
  });

  testWidgets("Login status banner", (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: LoginStatusBanner(
            info: ConnectionInfo(
              server: "http://localhost:8000/",
              username: "allaccess",
              serverVersion: "1.8.0 dev",
            ),
          ),
        ),
      ),
    );

    expect(find.text("allaccess"), findsOneWidget);
    expect(find.byIcon(Icons.person), findsOneWidget);
    expect(find.byIcon(Icons.check_circle), findsNothing);
    expect(find.textContaining("localhost"), findsNothing);
    expect(find.bySemanticsLabel("Logged in as allaccess"), findsOneWidget);
  });

  group("Workflow screens:", () {
    Future<void> pumpHome(
      WidgetTester tester, {
      required bool configured,
    }) async {
      final backend = MemorySettingsBackend();
      if (configured) {
        // Settings for the (unconfigured, empty) server address used here
        final store = SettingsStore(backend);
        await tester.runAsync(() => store.load(""));
        await tester.runAsync(
          () => store.save(
            const WorkflowSettings(
              source: StockLocationInfo(
                pk: 1,
                name: "Stores",
                pathstring: "Stores",
              ),
              machine: StockLocationInfo(
                pk: 3,
                name: "SMT Line",
                pathstring: "SMT Line",
              ),
            ),
          ),
        );
      }

      final auth = AuthService(store: MemoryCredentialStore());
      await tester.pumpWidget(
        MaterialApp(
          home: HomeScreen(auth: auth, settings: SettingsStore(backend)),
        ),
      );
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
    }

    testWidgets("Locations must be configured first", (tester) async {
      await pumpHome(tester, configured: false);

      expect(find.text("CONFIGURE LOCATIONS"), findsOneWidget);
      expect(find.text("SCAN PART"), findsNothing);
      expect(find.byKey(const Key("workflow-progress")), findsNothing);
    });

    testWidgets("Step 1 does not overflow when the keyboard opens", (
      tester,
    ) async {
      // Pixel 7a (1080 x 2400 @ 420 dpi), keyboard taking ~40% of the screen
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 2.625;
      addTearDown(tester.view.reset);

      await pumpHome(tester, configured: true);

      // Status bar + gesture bar, and the keyboard as measured on the device
      tester.view.padding = const FakeViewPadding(top: 130, bottom: 60);
      tester.view.viewPadding = const FakeViewPadding(top: 130, bottom: 60);
      addTearDown(tester.view.resetPadding);
      addTearDown(tester.view.resetViewPadding);
      tester.view.viewInsets = const FakeViewPadding(bottom: 1150);
      addTearDown(tester.view.resetViewInsets);
      await tester.pump();

      // A RenderFlex overflow would be reported as an exception
      expect(tester.takeException(), isNull);
      expect(find.text("SCAN PART"), findsOneWidget);
      expect(find.byKey(const Key("workflow-progress")), findsOneWidget);
    });

    testWidgets("Step 1 scrolls instead of overflowing on a small screen", (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 420);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await pumpHome(tester, configured: true);

      expect(tester.takeException(), isNull);
      await tester.scrollUntilVisible(
        find.text("TYPE BARCODE OR MPN"),
        100,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text("TYPE BARCODE OR MPN"), findsOneWidget);
    });

    testWidgets("Step 1 action heading is at the top, left-aligned", (
      tester,
    ) async {
      await pumpHome(tester, configured: true);

      final Finder heading = find.byKey(const Key("step-action"));
      final Rect box = tester.getRect(heading);
      // The build order banner is always shown between the app bar and the step
      final double bannerBottom = tester
          .getBottomLeft(find.byKey(const Key("build-banner")))
          .dy;
      expect(
        tester.getTopLeft(find.byKey(const Key("build-banner"))).dy,
        greaterThanOrEqualTo(tester.getBottomLeft(find.byType(AppBar)).dy),
      );

      // Left edge of the content padding, directly below the banner
      expect(box.left, 16);
      expect(box.top, lessThanOrEqualTo(bannerBottom + 16 + 1));
      expect(tester.widget<Text>(heading).textAlign, TextAlign.start);
      expect(box.top, lessThan(tester.getTopLeft(find.text("SCAN PART")).dy));
    });

    testWidgets("Step 1 start: scan button, progress bar, reset disabled", (
      tester,
    ) async {
      await pumpHome(tester, configured: true);

      expect(find.text("SCAN PART"), findsOneWidget);
      expect(find.text("TYPE BARCODE OR MPN"), findsOneWidget);
      expect(find.byKey(const Key("workflow-progress")), findsOneWidget);
      expect(find.text("Scan part"), findsOneWidget);
      expect(find.text("Select reel"), findsOneWidget);
      expect(find.text("Load"), findsOneWidget);

      final TextButton reset = tester.widget(
        find.byKey(const Key("reset-workflow")),
      );
      expect(reset.onPressed, isNull);
    });
  });

  testWidgets("Progress bar marks completed steps", (tester) async {
    for (final step in WorkflowStep.values) {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: WorkflowProgressBar(step: step)),
        ),
      );
      final int done = find.byIcon(Icons.check).evaluate().length;
      expect(done, step.index, reason: step.name);
    }
  });

  testWidgets("Manual barcode entry returns the typed value", (tester) async {
    String? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async =>
                result = await enterBarcodeManually(context, title: "Scan"),
            child: const Text("open"),
          ),
        ),
      ),
    );

    for (final submit in ["OK", "CANCEL"]) {
      result = null;
      await tester.tap(find.text("open"));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), "  INV-SI330 ");
      await tester.tap(find.text(submit));
      await tester.pumpAndSettle();
      expect(result, submit == "OK" ? "INV-SI330" : null);
      expect(find.byType(AlertDialog), findsNothing);
    }
  });

  testWidgets("Splash screen shows the logo", (tester) async {
    final auth = AuthService(store: MemoryCredentialStore());
    await tester.pumpWidget(MaterialApp(home: SplashScreen(auth: auth)));

    // The reel without the arrow, spinning about the middle of the image
    final Image logo = tester.widget(find.byKey(const Key("splash-logo")));
    expect((logo.image as AssetImage).assetName, "assets/images/reel.png");
    final RotationTransition spin = tester.widget(
      find.ancestor(
        of: find.byKey(const Key("splash-logo")),
        matching: find.byType(RotationTransition),
      ),
    );
    expect(spin.alignment, Alignment.center);
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });

  group("StatusPanel", () {
    Widget host(Widget panel) => MaterialApp(home: Scaffold(body: panel));

    testWidgets("Informational panels show the title only until tapped", (
      tester,
    ) async {
      await tester.pumpWidget(
        host(
          const StatusPanel(
            kind: StatusKind.ok,
            title: "REEL VERIFIED",
            message: "Label matches.",
          ),
        ),
      );
      expect(find.text("REEL VERIFIED"), findsOneWidget);
      expect(find.text("Label matches."), findsNothing);

      await tester.tap(find.text("REEL VERIFIED"));
      await tester.pump();
      expect(find.text("Label matches."), findsOneWidget);

      await tester.tap(find.text("REEL VERIFIED"));
      await tester.pump();
      expect(find.text("Label matches."), findsNothing);
    });

    testWidgets("Warnings and errors show their text, and can be collapsed", (
      tester,
    ) async {
      for (final kind in [StatusKind.warning, StatusKind.error]) {
        await tester.pumpWidget(
          host(
            StatusPanel(
              key: ValueKey(kind),
              kind: kind,
              title: "ALTERNATE MPN",
              message: "Expected A, this reel is B.",
            ),
          ),
        );
        expect(find.text("Expected A, this reel is B."), findsOneWidget);

        await tester.tap(find.text("ALTERNATE MPN"));
        await tester.pump();
        expect(find.text("Expected A, this reel is B."), findsNothing);
      }
    });

    testWidgets("A new message resets the panel to its default", (
      tester,
    ) async {
      Widget panel(String message) => host(
        StatusPanel(kind: StatusKind.ok, title: "VERIFIED", message: message),
      );
      await tester.pumpWidget(panel("First"));
      await tester.tap(find.text("VERIFIED"));
      await tester.pump();
      expect(find.text("First"), findsOneWidget);

      await tester.pumpWidget(panel("Second"));
      expect(find.text("Second"), findsNothing);
    });
  });
}
