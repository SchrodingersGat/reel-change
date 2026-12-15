/*
 * Widget tests for screens which need a connected session
 * (run against the fake InvenTree server).
 */

import "dart:async";
import "dart:io";

import "package:flutter/material.dart";
import "package:flutter_test/flutter_test.dart";

import "package:reel_change/auth/auth_service.dart";
import "package:reel_change/core/app_log.dart";
import "package:reel_change/core/credential_store.dart";
import "package:reel_change/core/device.dart";
import "package:reel_change/core/settings_store.dart";
import "package:reel_change/inventree/inventree_repository.dart";
import "package:reel_change/inventree/models.dart";
import "package:reel_change/ui/home_screen.dart";
import "package:reel_change/ui/settings_screen.dart";
import "package:reel_change/ui/workflow/done_step.dart";
import "package:reel_change/ui/workflow/select_stock_step.dart";
import "package:reel_change/workflow/load_workflow.dart";

import "fake_inventree.dart";

class FakeDevice extends DeviceService {
  final List<bool> keepScreenOn = [];

  /// Hardware (DataWedge) scans - add barcodes to simulate the trigger.
  final StreamController<String> scanner = StreamController<String>.broadcast();
  bool dataWedge = true;
  int dataWedgeConfigured = 0;

  @override
  Stream<String> get hardwareScans => scanner.stream;

  @override
  Future<bool> dataWedgeInstalled() async => dataWedge;

  @override
  Future<bool> configureDataWedge() async {
    dataWedgeConfigured++;
    return dataWedge;
  }

  @override
  Future<void> setKeepScreenOn(bool on) async => keepScreenOn.add(on);

  @override
  Future<String> appVersion() async => "9.9.9 (99)";
}

const source = StockLocationInfo(pk: 1, name: "Stores", pathstring: "Stores");
const machine = StockLocationInfo(
  pk: 3,
  name: "SMT Line",
  pathstring: "SMT Line",
);

void main() {
  late FakeInvenTree server;
  late AuthService auth;
  late SettingsStore settings;
  late FakeDevice device;

  // Real HTTP to the local fake server (flutter_test blocks it by default)
  setUp(() => HttpOverrides.global = null);

  Future<void> connect(
    WidgetTester tester, {
    AppPreferences prefs = const AppPreferences(),
  }) async {
    await tester.runAsync(() async {
      server = await FakeInvenTree.start();
      auth = AuthService(store: MemoryCredentialStore());
      await auth.login(server.url, "reader", "secret");
      settings = SettingsStore(MemorySettingsBackend());
      await settings.load(server.url);
      await settings.save(
        const WorkflowSettings(source: source, machine: machine),
      );
      await settings.savePrefs(prefs);
    });
    device = FakeDevice();
  }

  Future<void> settle(WidgetTester tester) async {
    for (int i = 0; i < 5; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
    }
  }

  Future<void> pumpHome(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: HomeScreen(auth: auth, settings: settings, device: device),
      ),
    );
    await settle(tester);
  }

  Future<void> typeBarcode(WidgetTester tester, String barcode) async {
    await tester.tap(find.text("TYPE BARCODE OR MPN"));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), barcode);
    await tester.tap(find.text("OK"));
    await tester.pump();
    await settle(tester);
  }

  tearDown(() async => server.close());

  /// Scroll the settings list until the widget with [key] is built and shown.
  Future<void> reveal(WidgetTester tester, String key) async {
    await tester.scrollUntilVisible(
      find.byKey(Key(key)),
      200,
      scrollable: find
          .descendant(
            of: find.byType(ListView),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.pump();
  }

  /// Requests made from taps run on the test's fake clock - close the HTTP
  /// client so its idle-connection timers do not outlive the test.
  Future<void> finish(WidgetTester tester) async {
    auth.api.close();
    await tester.pump(const Duration(minutes: 1));
  }

  testWidgets("A deleted location is reported on startup", (tester) async {
    await connect(tester);
    server.inventory.locations.remove(3);

    await pumpHome(tester);

    expect(find.byKey(const Key("location-problems")), findsOneWidget);
    expect(
      find.textContaining("\"SMT Line\" no longer exists"),
      findsOneWidget,
    );
    expect(find.text("CONFIGURE LOCATIONS"), findsOneWidget);
    expect(find.text("SCAN PART"), findsNothing);
    await finish(tester);
  });

  testWidgets("Valid locations go straight to the workflow", (tester) async {
    await connect(tester);
    await pumpHome(tester);

    expect(find.byKey(const Key("location-problems")), findsNothing);
    expect(find.text("SCAN PART"), findsOneWidget);
    await finish(tester);
  });

  testWidgets("Reel list shows manufacturer, and supplier when different", (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.625;
    addTearDown(tester.view.reset);

    await connect(tester);
    await pumpHome(tester);
    await typeBarcode(tester, "INV-SI1007");
    await tester.tap(find.text("CONFIRM PART"));
    await settle(tester);

    String text(String key) => tester.widget<Text>(find.byKey(Key(key))).data!;

    // Distributor: manufacturer with the MPN, supplier with the SKU
    expect(text("candidate-1000-mpn"), "MPN RC0402-10K  ·  Yageo");
    expect(text("candidate-1000-supplier"), "Supplier DigiKey  ·  SKU SKU-A");

    // Bought direct from the manufacturer: supplier not repeated
    await tester.scrollUntilVisible(
      find.byKey(const Key("candidate-1002-supplier")),
      200,
      scrollable: find
          .descendant(
            of: find.byType(ListView),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    expect(text("candidate-1002-mpn"), "MPN ERJ-2RKF1002X  ·  Panasonic");
    expect(text("candidate-1002-supplier"), "SKU SKU-B");

    // Needs a data fix: supplier named in the reason
    await tester.scrollUntilVisible(
      find.textContaining("SKU-NOMP (DigiKey)"),
      200,
      scrollable: find
          .descendant(
            of: find.byType(ListView),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    expect(find.textContaining("SKU-NOMP (DigiKey)"), findsOneWidget);
    await finish(tester);
  });

  testWidgets("Every step has the same action heading at the top left", (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.625;
    addTearDown(tester.view.reset);

    await connect(tester, prefs: const AppPreferences(autoReturn: false));
    await pumpHome(tester);

    Rect? first;
    TextStyle? firstStyle;
    final List<String> titles = [];

    void checkHeading() {
      final Finder heading = find.byKey(const Key("step-action"));
      expect(heading, findsOneWidget);
      final Rect box = tester.getRect(heading);
      final Text text = tester.widget<Text>(heading);
      titles.add(text.data!);
      expect(text.textAlign, TextAlign.start, reason: text.data);
      first ??= box;
      firstStyle ??= text.style;
      expect(box.left, first!.left, reason: text.data);
      expect(box.top, first!.top, reason: text.data);
      expect(text.style, firstStyle, reason: text.data);
    }

    checkHeading(); // step 1 start

    await typeBarcode(tester, "INV-SI1007");
    checkHeading(); // step 1 check part

    await tester.tap(find.text("CONFIRM PART"));
    await settle(tester);
    checkHeading(); // step 2 select

    await tester.tap(find.byKey(const Key("candidate-1000")));
    await tester.pump();
    checkHeading(); // step 2 scan selected

    // (Scanning opens the camera - drive the verification directly)
    final LoadWorkflow wf = tester
        .widget<SelectStockStep>(find.byType(SelectStockStep))
        .workflow;
    await tester.runAsync(() => wf.verifyScan("INV-SI1000"));
    await tester.pump();
    checkHeading(); // step 2 confirm

    await tester.tap(find.text("CONFIRM REEL"));
    await tester.pump();
    checkHeading(); // step 3

    await tester.tap(find.text("TRANSFER INTO MACHINE"));
    await settle(tester);
    checkHeading(); // done

    expect(titles, [
      "Scan Empty Reel",
      "Check Part",
      "Select Replacement Reel",
      "Scan Selected Reel",
      "Confirm Reel",
      "Load Into Machine",
      "Transfer Complete",
    ]);
    await finish(tester);
  });

  testWidgets("Long-press a reel to use it without scanning", (tester) async {
    await connect(tester, prefs: const AppPreferences(autoReturn: false));
    await pumpHome(tester);

    await typeBarcode(tester, "INV-SI1007");
    await tester.tap(find.text("CONFIRM PART"));
    await settle(tester);

    // Cancelling the confirmation leaves step 2 unchanged
    await reveal(tester, "candidate-1000");
    await tester.longPress(find.byKey(const Key("candidate-1000")));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key("use-without-scan")));
    await tester.pumpAndSettle();
    expect(find.text("Use reel without scanning?"), findsOneWidget);
    await tester.tap(find.text("CANCEL"));
    await tester.pumpAndSettle();
    expect(find.byType(SelectStockStep), findsOneWidget);

    await reveal(tester, "candidate-1000");
    await tester.longPress(find.byKey(const Key("candidate-1000")));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key("use-without-scan")));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key("confirm-without-scan")));
    await tester.pumpAndSettle();

    expect(find.text("Load Into Machine"), findsOneWidget);
    expect(find.byKey(const Key("manual-selection")), findsOneWidget);

    await tester.tap(find.text("TRANSFER INTO MACHINE"));
    await settle(tester);
    expect(find.text("Transfer Complete"), findsOneWidget);
    expect(
      server.inventory.transfers.single["notes"],
      contains("WITHOUT barcode verification"),
    );
    await finish(tester);
  });

  group("Hardware scanner (DataWedge):", () {
    const dataWedge = AppPreferences(scannerMode: ScannerMode.dataWedge);

    Future<void> trigger(WidgetTester tester, String barcode) async {
      device.scanner.add(barcode);
      await tester.pump();
      await settle(tester);
    }

    testWidgets("The trigger drives steps 1 and 2", (tester) async {
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 2.625;
      addTearDown(tester.view.reset);

      await connect(tester, prefs: dataWedge);
      await pumpHome(tester);

      // Profile checked on startup
      expect(device.dataWedgeConfigured, 1);
      expect(find.byKey(const Key("trigger-hint")), findsOneWidget);

      // Ignored while a dialog is open
      await tester.tap(find.text("TYPE BARCODE OR MPN"));
      await tester.pumpAndSettle();
      await trigger(tester, "INV-SI1007");
      expect(find.text("CONFIRM PART"), findsNothing);
      await tester.tap(find.text("CANCEL"));
      await tester.pumpAndSettle();

      // Step 1: scan the empty reel
      await trigger(tester, "INV-SI1007");
      expect(find.text("CONFIRM PART"), findsOneWidget);

      await tester.tap(find.text("CONFIRM PART"));
      await settle(tester);
      expect(find.text("Select Replacement Reel"), findsOneWidget);

      // Step 2: scanning a reel's stock label selects and verifies it
      await trigger(tester, "INV-SI1000");
      expect(find.text("Confirm Reel"), findsOneWidget);
      expect(find.text("CONFIRM REEL"), findsOneWidget);

      // Step 3: the trigger does nothing
      await tester.tap(find.text("CONFIRM REEL"));
      await tester.pump();
      await trigger(tester, "INV-SI1001");
      expect(find.text("Load Into Machine"), findsOneWidget);
      await finish(tester);
    });

    testWidgets("SCAN PART waits for the trigger instead of the camera", (
      tester,
    ) async {
      await connect(tester, prefs: dataWedge);
      await pumpHome(tester);

      await tester.tap(find.text("SCAN PART"));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.byKey(const Key("trigger-scan-prompt")), findsOneWidget);

      // Too long to be a label - ignored
      await trigger(tester, "X" * (kMaxBarcodeLength + 1));
      expect(find.byKey(const Key("trigger-scan-prompt")), findsOneWidget);

      await trigger(tester, "INV-SI1007");
      await tester.pump(const Duration(seconds: 1));
      expect(find.byKey(const Key("trigger-scan-prompt")), findsNothing);
      expect(find.text("CONFIRM PART"), findsOneWidget);
      await finish(tester);
    });

    testWidgets("Camera mode ignores the hardware scanner", (tester) async {
      await connect(tester);
      await pumpHome(tester);

      expect(device.dataWedgeConfigured, 0);
      expect(find.byKey(const Key("trigger-hint")), findsNothing);
      await trigger(tester, "INV-SI1007");
      expect(find.text("CONFIRM PART"), findsNothing);
      expect(find.text("SCAN PART"), findsOneWidget);
      await finish(tester);
    });
  });

  testWidgets("Missing permissions block the workflow", (tester) async {
    await tester.runAsync(() async {
      server = await FakeInvenTree.start();
      server.roles = {
        "part": ["view"],
        "stock": ["view"],
        "stock_location": ["view"],
      };
      auth = AuthService(store: MemoryCredentialStore());
      await auth.login(server.url, "reader", "secret");
      settings = SettingsStore(MemorySettingsBackend());
      await settings.load(server.url);
      await settings.save(
        const WorkflowSettings(source: source, machine: machine),
      );
    });
    device = FakeDevice();
    await pumpHome(tester);

    expect(find.text("PERMISSION REQUIRED"), findsOneWidget);
    expect(find.textContaining("Stock - change"), findsOneWidget);
    expect(find.text("SCAN PART"), findsNothing);
    expect(find.byKey(const Key("reset-workflow")), findsNothing);
    expect(find.byKey(const Key("workflow-progress")), findsNothing);
    // Settings (e.g. to log out) are still available
    expect(find.byKey(const Key("open-settings")), findsOneWidget);
    await finish(tester);
  });

  testWidgets("Screen is kept on only while a swap is active", (tester) async {
    await connect(tester);
    await pumpHome(tester);

    expect(find.text("SCAN PART"), findsOneWidget);
    expect(device.keepScreenOn, isEmpty);

    await typeBarcode(tester, "INV-SI1007");
    expect(find.text("CONFIRM PART"), findsOneWidget);
    expect(device.keepScreenOn, [true]);

    await tester.tap(find.byKey(const Key("reset-workflow")));
    await tester.pump();
    expect(device.keepScreenOn, [true, false]);
    await finish(tester);
  });

  testWidgets("Keep-screen-on can be turned off", (tester) async {
    await connect(tester, prefs: const AppPreferences(keepScreenOn: false));
    await pumpHome(tester);

    await typeBarcode(tester, "INV-SI1007");
    expect(find.text("CONFIRM PART"), findsOneWidget);
    expect(device.keepScreenOn, isEmpty);
    await finish(tester);
  });

  group("Done screen:", () {
    late LoadWorkflow workflow;

    Future<void> transferred(WidgetTester tester) async {
      await connect(tester);
      await tester.runAsync(() async {
        workflow = LoadWorkflow(
          repo: InvenTreeRepository(auth.api),
          settings: settings.settings,
        );
        await workflow.scanPart("INV-SI1007");
        await workflow.confirmPart();
        await workflow.verifyScan("INV-SI1000");
        workflow.confirmSelection();
        await workflow.transfer();
      });
      expect(workflow.step, WorkflowStep.done);
    }

    Widget host(bool autoReturn) => MaterialApp(
      home: Scaffold(
        body: DoneStep(workflow: workflow, autoReturn: autoReturn),
      ),
    );

    testWidgets("Returns to step 1 after 5 seconds", (tester) async {
      await transferred(tester);
      await tester.pumpWidget(host(true));

      expect(find.text("Returning to start in 5 s"), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
      expect(find.text("Returning to start in 2 s"), findsOneWidget);
      expect(workflow.step, WorkflowStep.done);

      await tester.pump(const Duration(seconds: 2));
      expect(workflow.step, WorkflowStep.scanPart);
    });

    testWidgets("'Stay' cancels the countdown", (tester) async {
      await transferred(tester);
      await tester.pumpWidget(host(true));

      await tester.tap(find.byKey(const Key("auto-return-stay")));
      await tester.pump(const Duration(seconds: 10));
      expect(workflow.step, WorkflowStep.done);
      expect(find.byKey(const Key("auto-return-countdown")), findsNothing);
    });

    testWidgets("No countdown when the option is off", (tester) async {
      await transferred(tester);
      await tester.pumpWidget(host(false));

      expect(find.byKey(const Key("auto-return-countdown")), findsNothing);
      await tester.pump(const Duration(seconds: 10));
      expect(workflow.step, WorkflowStep.done);
    });
  });

  testWidgets("Settings screen: sections, preferences, log", (tester) async {
    // Phone-sized screen (Pixel 9: 1080 x 2424 px)
    tester.view.physicalSize = const Size(1080, 2424);
    tester.view.devicePixelRatio = 2.625;
    addTearDown(tester.view.reset);

    await connect(tester);
    final log = AppLog()..error("test", "Something went wrong");

    await tester.pumpWidget(
      MaterialApp(
        home: SettingsScreen(
          store: settings,
          repo: InvenTreeRepository(auth.api),
          auth: auth,
          device: device,
          log: log,
        ),
      ),
    );
    await settle(tester);

    for (final title in ["Locations", "Workflow"]) {
      expect(find.text(title), findsOneWidget);
    }
    expect(find.text("Stores"), findsOneWidget);
    expect(find.text("SMT Line"), findsOneWidget);

    // Toggle auto-return off - saved immediately
    await reveal(tester, "pref-auto-return");
    await tester.tap(find.byKey(const Key("pref-auto-return")));
    await settle(tester);
    expect(settings.prefs.autoReturn, isFalse);

    await tester.ensureVisible(find.byKey(const Key("pref-keep-screen-on")));
    await tester.tap(find.byKey(const Key("pref-keep-screen-on")));
    await settle(tester);
    expect(settings.prefs.keepScreenOn, isFalse);

    // Scanner: choosing DataWedge saves it and sets up the profile
    expect(settings.prefs.scannerMode, ScannerMode.camera);
    expect(find.byKey(const Key("pref-datawedge-setup")), findsNothing);
    await reveal(tester, "pref-scanner-datawedge");
    await tester.tap(find.byKey(const Key("pref-scanner-datawedge")));
    await settle(tester);
    expect(settings.prefs.scannerMode, ScannerMode.dataWedge);
    expect(device.dataWedgeConfigured, 1);
    expect(
      find.text('DataWedge profile "Reel Change" set up.'),
      findsOneWidget,
    );

    await reveal(tester, "pref-datawedge-setup");
    await tester.tap(find.byKey(const Key("pref-datawedge-setup")));
    await settle(tester);
    expect(device.dataWedgeConfigured, 2);

    await reveal(tester, "pref-scanner-camera");
    await tester.tap(find.byKey(const Key("pref-scanner-camera")));
    await settle(tester);
    expect(settings.prefs.scannerMode, ScannerMode.camera);
    expect(find.byKey(const Key("pref-datawedge-setup")), findsNothing);

    // Lower sections
    await tester.scrollUntilVisible(
      find.text("9.9.9 (99)"),
      200,
      scrollable: find
          .descendant(
            of: find.byType(ListView),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    expect(find.text("reader (Test User)"), findsOneWidget);
    expect(find.textContaining("1 errors"), findsOneWidget);
    expect(find.byKey(const Key("settings-logout")), findsOneWidget);

    // Open the log
    await tester.tap(find.byKey(const Key("settings-view-log")));
    await tester.pumpAndSettle();
    expect(find.text("Something went wrong"), findsOneWidget);
    await finish(tester);
  });

  testWidgets("Build order: choose in settings, banner, part not in BOM", (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 2424);
    tester.view.devicePixelRatio = 2.625;
    addTearDown(tester.view.reset);

    await connect(tester);
    await pumpHome(tester);
    expect(find.text("No Build Order selected"), findsOneWidget);

    // Choose BO-0001 in settings (the completed BO-0002 is not offered)
    await tester.tap(find.byKey(const Key("open-settings")));
    await tester.pumpAndSettle();
    expect(find.text("None"), findsOneWidget);
    // (not pumpAndSettle: the search progress bar animates while the real
    // request runs, and settling would run the fake clock past its timeout)
    await tester.tap(find.byKey(const Key("settings-build")));
    await tester.pump();
    await settle(tester);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text("Search build orders"), findsOneWidget);
    expect(find.textContaining("BO-0002"), findsNothing);
    await tester.tap(find.textContaining("BO-0001"));
    await settle(tester);
    await tester.pumpAndSettle();
    expect(settings.settings.build?.reference, "BO-0001");
    expect(find.byKey(const Key("settings-build-clear")), findsOneWidget);

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text("No Build Order selected"), findsNothing);
    expect(find.text("Assembly A (ASM-A)"), findsOneWidget);
    expect(find.text("Build BO-0001  ·  Qty 10  ·  First run"), findsOneWidget);

    // Part 10 is not in the assembly's BOM
    await typeBarcode(tester, "INV-SI1007");
    await settle(tester); // the build and BOM are loaded too
    expect(find.byKey(const Key("not-in-bom")), findsOneWidget);
    expect(find.text("CONFIRM PART"), findsNothing);

    // Part 20 is (C1, C2)
    await tester.tap(find.byKey(const Key("reset-workflow")));
    await tester.pumpAndSettle();
    await typeBarcode(tester, "MFR:102");
    await settle(tester);
    expect(find.text("CONFIRM PART"), findsOneWidget);
    expect(find.text("C1, C2"), findsOneWidget);
    await finish(tester);
  });

  testWidgets("Check substitutes lists and loads a BOM substitute reel", (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 2424);
    tester.view.devicePixelRatio = 2.625;
    addTearDown(tester.view.reset);

    await connect(tester, prefs: const AppPreferences(autoReturn: false));
    await tester.runAsync(() async {
      server.inventory.bomSubstitutes[500] = [40];
      final build = await InvenTreeRepository(auth.api).getBuild(1);
      await settings.save(
        WorkflowSettings(source: source, machine: machine, build: build),
      );
    });
    await pumpHome(tester);

    await typeBarcode(tester, "MFR:102"); // part 20, BOM line C1, C2
    await settle(tester);
    await tester.tap(find.text("CONFIRM PART"));
    await settle(tester);

    // Offered, but not checked: only the expected part's reel is listed
    expect(find.byKey(const Key("check-substitutes")), findsOneWidget);
    expect(find.textContaining("C 100n X7R"), findsOneWidget); // the subtitle
    expect(find.byKey(const Key("candidate-1006")), findsOneWidget);
    expect(find.byKey(const Key("candidate-1008")), findsNothing);

    await tester.tap(find.byKey(const Key("check-substitutes")));
    await tester.pump();
    await settle(tester);
    expect(
      find.textContaining("BOM substitute - different part (1)"),
      findsOneWidget,
    );
    expect(
      tester.widget<Text>(find.byKey(const Key("candidate-1008-part"))).data,
      "Substitute: C 100n X7R",
    );

    // (Scanning opens the camera - drive the verification directly)
    final LoadWorkflow wf = tester
        .widget<SelectStockStep>(find.byType(SelectStockStep))
        .workflow;
    await tester.runAsync(() => wf.verifyScan("INV-SI1008"));
    await tester.pump();
    expect(find.text("Confirm Substitute Reel"), findsOneWidget);

    await tester.tap(find.text("CONFIRM SUBSTITUTE"));
    await tester.pumpAndSettle();
    expect(find.text("Load a substitute part?"), findsOneWidget);
    await tester.tap(find.byKey(const Key("confirm-substitute")));
    await tester.pumpAndSettle();

    expect(find.text("Load Into Machine"), findsOneWidget);
    expect(find.text("C 100n X7R  (SUBSTITUTE)"), findsOneWidget);

    await tester.tap(find.text("TRANSFER INTO MACHINE"));
    await settle(tester);
    expect(find.text("Transfer Complete"), findsOneWidget);
    expect(find.text("BOM substitute recorded"), findsOneWidget);
    expect(
      server.inventory.transfers.single["notes"],
      contains("BOM SUBSTITUTE part loaded"),
    );
    await finish(tester);
  });

  group("Build order scanning:", () {
    Future<void> openPicker(WidgetTester tester) async {
      tester.view.physicalSize = const Size(1080, 2424);
      tester.view.devicePixelRatio = 2.625;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          home: SettingsScreen(
            store: settings,
            repo: InvenTreeRepository(auth.api),
            auth: auth,
            device: device,
          ),
        ),
      );
      await settle(tester);
      // (not pumpAndSettle: see the build order test above)
      await tester.tap(find.byKey(const Key("settings-build")));
      await tester.pump();
      await settle(tester);
      await tester.pump(const Duration(seconds: 1));
    }

    testWidgets("Typed reference selects the build", (tester) async {
      await connect(tester);
      await openPicker(tester);

      // Completed build: error, stays on the picker
      await tester.tap(find.byKey(const Key("build-type")));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, "BO-0002");
      await tester.tap(find.text("OK"));
      await tester.pump();
      await settle(tester);
      await tester.pump(const Duration(seconds: 1));
      expect(find.byKey(const Key("build-scan-error")), findsOneWidget);
      expect(settings.settings.build, isNull);

      await tester.tap(find.byKey(const Key("build-type")));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, "BO-0001");
      await tester.tap(find.text("OK"));
      await tester.pump();
      await settle(tester);
      await tester.pumpAndSettle();
      expect(settings.settings.build?.reference, "BO-0001");
      expect(find.text("BO-0001"), findsOneWidget); // back in Settings
      await finish(tester);
    });

    testWidgets("Hardware trigger selects the build", (tester) async {
      await connect(
        tester,
        prefs: const AppPreferences(scannerMode: ScannerMode.dataWedge),
      );
      await openPicker(tester);
      expect(find.byKey(const Key("build-trigger-hint")), findsOneWidget);

      device.scanner.add("BUILD:1");
      await tester.pump();
      await settle(tester);
      await tester.pumpAndSettle();
      expect(settings.settings.build?.reference, "BO-0001");
      await finish(tester);
    });
  });

  testWidgets("Settings warns when DataWedge is not installed", (tester) async {
    tester.view.physicalSize = const Size(1080, 2424);
    tester.view.devicePixelRatio = 2.625;
    addTearDown(tester.view.reset);

    await connect(tester);
    device.dataWedge = false;

    await tester.pumpWidget(
      MaterialApp(
        home: SettingsScreen(
          store: settings,
          repo: InvenTreeRepository(auth.api),
          auth: auth,
          device: device,
        ),
      ),
    );
    await settle(tester);

    await reveal(tester, "pref-scanner-datawedge");
    expect(
      find.text("DataWedge was not found on this device."),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const Key("pref-scanner-datawedge")));
    await settle(tester);
    expect(
      find.text("DataWedge is not installed on this device."),
      findsOneWidget,
    );
    await finish(tester);
  });
}
