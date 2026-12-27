import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ryvo/core/ryvo_theme.dart';
import 'package:ryvo/data/ryvo_api_client.dart';
import 'package:ryvo/data/ryvo_device.dart';
import 'package:ryvo/data/ryvo_discovery.dart';
import 'package:ryvo/data/ryvo_prefs.dart';
import 'package:ryvo/data/secure_store.dart';
import 'package:ryvo/state/ryvo_session_controller.dart';
import 'package:ryvo/ui/sign_in_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'dart:async';

class _MemSecrets implements SecretStore {
  String? password;
  String? geminiKey;
  String? pairKey;

  @override
  Future<void> deleteGeminiKey() async => geminiKey = null;
  @override
  Future<void> deletePairKeyHex() async => pairKey = null;
  @override
  Future<void> deletePassword() async => password = null;
  @override
  Future<void> deleteLegacyJunePrincipalPasscode() async {}
  @override
  Future<String?> readGeminiKey() async => geminiKey;
  @override
  Future<String?> readPairKeyHex() async => pairKey;
  @override
  Future<String?> readPassword() async => password;
  @override
  Future<void> writeGeminiKey(String apiKey) async => geminiKey = apiKey;
  @override
  Future<void> writePairKeyHex(String k) async => pairKey = k;
  @override
  Future<void> writePassword(String pw) async => password = pw;
}

class _FakeDiscovery implements RyvoDiscoveryService {
  final _d = StreamController<List<DiscoveredDevice>>.broadcast();
  final _e = StreamController<String>.broadcast();
  @override
  Stream<List<DiscoveredDevice>> get devicesStream => _d.stream;
  @override
  Stream<String> get errorsStream => _e.stream;
  @override
  Future<void> start() async {}
  @override
  Future<void> stop() async {}
  @override
  void dispose() {
    _d.close();
    _e.close();
  }
}

void main() {
  Future<RyvoSessionController> makeCtrl({
    Map<String, Object> prefsMap = const <String, Object>{},
    String? savedPassword,
    http.Client? httpClient,
  }) async {
    SharedPreferences.setMockInitialValues(prefsMap);
    final prefs = RyvoPrefs(await SharedPreferences.getInstance());
    final secrets = _MemSecrets()..password = savedPassword;
    return RyvoSessionController(
      prefs: prefs,
      secrets: secrets,
      api: RyvoApiClient(
        httpClient: httpClient ??
            MockClient((_) async => http.Response('Denied', 401)),
      ),
      discovery: _FakeDiscovery(),
    );
  }

  testWidgets('Split-arc collapses up on upper tap, down on lower tap, and restores cleanly', (tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final ctrl = await makeCtrl();
    await tester.pumpWidget(
      MaterialApp(
        theme: RyvoTheme.light(),
        home: SignInScreen(controller: ctrl),
      ),
    );
    await tester.pumpAndSettle();

    // Starts in balanced split view.
    expect(find.byKey(const ValueKey<String>('arc-hit-upper')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('arc-hit-lower')), findsOneWidget);
    expect(find.text('Your room, calm and local.'), findsOneWidget);
    expect(find.text('Always here to listen, think & remember.'), findsOneWidget);

    // Tap upper half -> arc collapses UP to open June.
    await tester.tap(find.byKey(const ValueKey<String>('arc-hit-upper')));
    await tester.pumpAndSettle();
    expect(find.text('Pull down ↓'), findsOneWidget);
    expect(find.text('Open June'), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('arc-hit-upper')), findsNothing);

    // Tap collapsed Ryvo cap -> returns to split.
    await tester.tap(find.byKey(const ValueKey<String>('arc-cap-ryvo')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey<String>('arc-hit-upper')), findsOneWidget);

    // Tap lower half -> arc collapses DOWN to open Ryvo connect screen (paired-only).
    await tester.tap(find.byKey(const ValueKey<String>('arc-hit-lower')));
    await tester.pumpAndSettle();
    expect(find.text('Pull up ↑'), findsOneWidget);
    expect(find.text('Pair a Ryvo board'), findsOneWidget);
    expect(find.text('SIGN IN & VERIFY'), findsNothing);
    expect(find.text('MANUAL SIGN IN'), findsNothing);
    expect(find.text('Legacy Basic Auth'), findsNothing);

    // Tap collapsed June dock -> returns to split.
    await tester.tap(find.byKey(const ValueKey<String>('arc-dock-june')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey<String>('arc-hit-lower')), findsOneWidget);
    expect(tester.takeException(), isNull);
    ctrl.dispose();
  });

  testWidgets('Vertical drag on arc handle snaps up and down cleanly in dark theme', (tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final ctrl = await makeCtrl();
    await ctrl.setThemeMode(ThemeMode.dark);
    await tester.pumpWidget(
      MaterialApp(
        theme: RyvoTheme.dark(),
        home: SignInScreen(controller: ctrl),
      ),
    );
    await tester.pumpAndSettle();
    // Dark mode flips polarity: dark obsidian Ryvo top / warm alabaster June bottom.
    expect(
      find.byKey(const ValueKey<String>('sign-in-theme-dark')),
      findsOneWidget,
    );
    final scaffold = tester.widget<Scaffold>(
      find.byKey(const ValueKey<String>('sign-in-theme-dark')),
    );
    expect(scaffold.backgroundColor, const Color(0xFF141613));

    // Drag upward strongly -> snaps to UP (June open).
    await tester.fling(
      find.byKey(const ValueKey<String>('arc-handle')),
      const Offset(0, -260),
      900,
    );
    await tester.pumpAndSettle();
    expect(find.text('Pull down ↓'), findsOneWidget);

    // Drag downward strongly -> snaps to DOWN (Ryvo open).
    await tester.fling(
      find.byKey(const ValueKey<String>('arc-handle')),
      const Offset(0, 620),
      1200,
    );
    await tester.pumpAndSettle();
    expect(find.text('Pull up ↑'), findsOneWidget);
    expect(tester.takeException(), isNull);
    ctrl.dispose();
  });

  testWidgets('Orphaned legacy password is purged on boot and paired UI stays clean', (tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    SharedPreferences.setMockInitialValues(<String, Object>{
      'ryvo_device_url': 'http://192.168.0.225',
      'ryvo_web_username': 'ryvo',
      'ryvo_device_name': 'Ryvo Room 1',
    });
    final prefs = RyvoPrefs(await SharedPreferences.getInstance());
    final secrets = _MemSecrets()..password = 'stale-legacy';
    final ctrl = RyvoSessionController(
      prefs: prefs,
      secrets: secrets,
      api: RyvoApiClient(
        httpClient: MockClient((_) async => http.Response('Denied', 401)),
      ),
      discovery: _FakeDiscovery(),
    );
    await ctrl.boot();
    expect(secrets.password, isNull);
    expect(ctrl.isAuthenticated, isFalse);

    await tester.pumpWidget(
      MaterialApp(
        theme: RyvoTheme.light(),
        home: SignInScreen(controller: ctrl),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('arc-hit-lower')));
    await tester.pumpAndSettle();

    expect(find.text('Pair a Ryvo board'), findsOneWidget);
    expect(find.text('SIGN IN & VERIFY'), findsNothing);
    expect(find.text('MANUAL SIGN IN'), findsNothing);
    expect(tester.takeException(), isNull);
    ctrl.dispose();
  });

  testWidgets('Theme toggle flips home screen contrast polarity cleanly and tapping visible labels collapses', (tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final ctrl = await makeCtrl();
    await ctrl.setThemeMode(ThemeMode.light);

    await tester.pumpWidget(
      MaterialApp(
        theme: RyvoTheme.light(),
        darkTheme: RyvoTheme.dark(),
        themeMode: ThemeMode.light,
        home: SignInScreen(controller: ctrl),
      ),
    );
    await tester.pumpAndSettle();

    // Light mode: warm cream Ryvo top / deep obsidian June bottom.
    expect(
      find.byKey(const ValueKey<String>('sign-in-theme-light')),
      findsOneWidget,
    );
    final lightScaffold = tester.widget<Scaffold>(
      find.byKey(const ValueKey<String>('sign-in-theme-light')),
    );
    expect(lightScaffold.backgroundColor, RyvoColors.light.plate);
    expect(find.byIcon(Icons.dark_mode_outlined), findsAtLeastNWidgets(1));

    // Tap theme button -> switches app themeMode to dark AND inverts polarity
    // (deep obsidian Ryvo top / warm alabaster June bottom) for high contrast.
    await tester.tap(find.byKey(const ValueKey<String>('sign-in-theme-toggle')));
    await tester.pumpAndSettle();
    expect(ctrl.themeMode, ThemeMode.dark);
    expect(
      find.byKey(const ValueKey<String>('sign-in-theme-dark')),
      findsOneWidget,
    );
    final darkScaffold = tester.widget<Scaffold>(
      find.byKey(const ValueKey<String>('sign-in-theme-dark')),
    );
    expect(darkScaffold.backgroundColor, const Color(0xFF141613));
    expect(
      find.descendant(
        of: find.byKey(const ValueKey<String>('sign-in-theme-toggle')),
        matching: find.byIcon(Icons.wb_sunny_outlined),
      ),
      findsOneWidget,
    );

    // Tap theme button again -> back to light mode.
    await tester.tap(find.byKey(const ValueKey<String>('sign-in-theme-toggle')));
    await tester.pumpAndSettle();
    expect(ctrl.themeMode, ThemeMode.light);
    expect(
      find.byKey(const ValueKey<String>('sign-in-theme-light')),
      findsOneWidget,
    );

    // Tapping near the left edge of the arc (formerly a dead strip) collapses up.
    await tester.tapAt(const Offset(24, 425));
    await tester.pumpAndSettle();
    expect(find.text('Pull down ↓'), findsOneWidget);

    // Restore to split by tapping collapsed cap text.
    await tester.tap(find.byKey(const ValueKey<String>('arc-cap-ryvo')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey<String>('arc-hit-upper')), findsOneWidget);

    // Tapping directly on the visible lower hint text collapses down.
    await tester.tap(
      find.text('↓ Tap lower arc to lower'),
      warnIfMissed: false,
    );
    await tester.pumpAndSettle();
    expect(find.text('Pull up ↑'), findsOneWidget);

    expect(tester.takeException(), isNull);
    ctrl.dispose();
  });
}
