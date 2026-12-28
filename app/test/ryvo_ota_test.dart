import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ryvo/data/ryvo_api_client.dart';
import 'package:ryvo/data/ryvo_device.dart';
import 'package:ryvo/data/ryvo_discovery.dart';
import 'package:ryvo/data/ryvo_ota_client.dart';
import 'package:ryvo/data/ryvo_prefs.dart';
import 'package:ryvo/data/secure_store.dart';
import 'package:ryvo/state/ryvo_session_controller.dart';
import 'package:ryvo/ui/widgets/firmware_update_card.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _MemSecrets implements SecretStore {
  String? password = 'good-pass';
  String? geminiKey;
  String? pairKey;
  @override
  Future<void> deleteGeminiKey() async => geminiKey = null;
  @override
  Future<void> deletePairKeyHex() async => pairKey = null;
  @override
  Future<void> deleteLegacyJunePrincipalPasscode() async {}
  @override
  Future<void> deletePassword() async => password = null;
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

class _FakePicker implements FirmwareFilePicker {
  PickedFirmwareFile? nextFile;
  int cleanups = 0;
  @override
  Future<PickedFirmwareFile?> pickBinFile() async => nextFile;
  @override
  Future<void> cleanup(PickedFirmwareFile file) async {
    cleanups++;
  }
}

Future<RyvoSessionController> _makeSession() async {
  SharedPreferences.setMockInitialValues(<String, Object>{
    'ryvo_device_url': 'http://192.168.0.225',
    'ryvo_web_username': 'ryvo',
    'ryvo_device_name': 'Ryvo Room 1',
  });
  final raw = await SharedPreferences.getInstance();
  final s = RyvoSessionController(
    prefs: RyvoPrefs(raw),
    secrets: _MemSecrets(),
    api: RyvoApiClient(
      httpClient: MockClient((req) async {
        if (req.url.path == '/switch/Relay%201') {
          return http.Response('{"name":"Relay 1","value":false}', 200);
        }
        return http.Response('Not found', 404);
      }),
    ),
    discovery: _FakeDiscovery(),
  );
  await s.attachMockHttpSessionForTest(
    baseUrl: 'http://192.168.0.225',
    username: 'ryvo',
    password: 'good-pass',
    deviceName: 'Ryvo Room 1',
  );
  return s;
}

void main() {
  test('RyvoOtaMeta parses ESPHome error codes and formats bytes', () {
    expect(RyvoOtaMeta.parseDeviceError('Error 139')?.hint, contains('MD5'));
    expect(RyvoOtaMeta.parseDeviceError('Error 141')?.hint, contains('signature'));
    expect(RyvoOtaMeta.parseDeviceError('Aborted')?.hint, contains('aborted'));
    expect(RyvoOtaMeta.parseDeviceError('Downloading'), isNull);
    expect(RyvoOtaMeta.formatBytes(1136167), '1.08 MB');
    expect(OtaStatusInfo.safeUrl('javascript:alert(1)'), isEmpty);
    expect(OtaStatusInfo.safeUrl('https://github.com/org/repo/releases'), startsWith('https://'));
  });

  test('GitHub OTA check, confirm gate, progress, reconnect, and version confirmation', () async {
    final session = await _makeSession();
    var step = 0;
    var installPosted = false;
    final client = RyvoOtaClient(
      httpClient: MockClient((req) async {
        if (req.method == 'POST' && req.url.path == '/button/Check%20for%20Updates/press') {
          step = 1;
          return http.Response('', 200);
        }
        if (req.method == 'POST' && req.url.path == '/update/Firmware%20Update/install') {
          installPosted = true;
          step = 2;
          return http.Response('', 200);
        }
        if (req.url.path == '/update/Firmware%20Update') {
          if (step == 0) {
            return http.Response('{"state":"UNKNOWN","current_version":"1.0.0"}', 200);
          }
          if (step == 1) {
            return http.Response(
              '{"state":"UPDATE AVAILABLE","current_version":"1.0.0","value":"1.1.0","summary":"Better Wi-Fi","release_url":"https://github.com/x/y"}',
              200,
            );
          }
          if (step == 2) {
            return http.Response('{"state":"INSTALLING","current_version":"1.0.0","value":"1.1.0"}', 200);
          }
          return http.Response('{"state":"NO UPDATE","current_version":"1.1.0","value":"1.1.0"}', 200);
        }
        if (req.url.path == '/sensor/Update%20Download%20Progress') {
          if (step == 2) {
            step = 3;
            return http.Response('{"value":62}', 200);
          }
          return http.Response('{"value":100}', 200);
        }
        if (req.url.path == '/text_sensor/Update%20Status') {
          if (step == 3) {
            step = 4;
            return http.Response('{"value":"Installing - restarting"}', 200);
          }
          return http.Response('{"value":"Downloading"}', 200);
        }
        return http.Response('Not found', 404);
      }),
    );

    final ota = RyvoOtaController(
      session: session,
      client: client,
      checkPollInterval: Duration.zero,
      installPollInterval: Duration.zero,
      reconnectPollInterval: Duration.zero,
      uptimeGetter: () => 400,
    );

    await ota.refreshStatus();
    expect(ota.phase, OtaPhase.idle);

    await ota.checkForUpdates();
    expect(ota.phase, OtaPhase.available);
    expect(ota.info?.summary, 'Better Wi-Fi');

    // Showing confirm does not POST install.
    ota.setShowConfirm(true);
    expect(installPosted, isFalse);

    await ota.installUpdate();
    expect(installPosted, isTrue);
    expect(ota.phase, OtaPhase.updated);
    expect(ota.badge, 'Updated');
    expect(ota.leftValue, '1.1.0');
    ota.dispose();
    session.dispose();
  });

  test('Manual .bin upload handles HTTP-200 Update Failed, unchanged=Rolled back, changed=Updated', () async {
    final session = await _makeSession();
    var reportedVer = '1.0.0';
    var uptime = 100;
    final client = RyvoOtaClient(
      httpClient: MockClient((req) async {
        if (req.url.path == '/update/Firmware%20Update') {
          return http.Response('{"state":"NO UPDATE","current_version":"$reportedVer"}', 200);
        }
        return http.Response('{"value":""}', 200);
      }),
    );

    final picker = _FakePicker();
    final tmp = PickedFirmwareFile(
      name: 'ryvo.bin',
      sizeBytes: 1200000,
      path: '${Directory.systemTemp.path}/ryvo_fake.bin',
    );

    // 1) HTTP 200 "Update Failed!" MUST be Failed.
    final otaFail = RyvoOtaController(
      session: session,
      client: client,
      filePicker: picker,
      reconnectPollInterval: Duration.zero,
      uploadOverride: ({required baseUrl, required username, required password, required file, required onProgress}) async {
        onProgress(600000, 1200000);
        return const OtaUploadResult(statusCode: 200, body: 'Update Failed!', succeeded: false, explicitFail: true);
      },
    );
    await otaFail.refreshStatus();
    picker.nextFile = tmp;
    await otaFail.pickBinFile();
    await otaFail.uploadSelectedFile();
    expect(otaFail.phase, OtaPhase.failed);
    expect(otaFail.badge, 'Upload failed');

    // 2) HTTP 200 "Update Successful!" + reboot with UNCHANGED version MUST
    //    be Rolled back: the board restarted on the previous firmware.
    final otaRoll = RyvoOtaController(
      session: session,
      client: client,
      filePicker: picker,
      reconnectPollInterval: Duration.zero,
      uptimeGetter: () => uptime,
      uploadOverride: ({required baseUrl, required username, required password, required file, required onProgress}) async {
        uptime = 5; // simulated reboot
        return const OtaUploadResult(statusCode: 200, body: 'Update Successful!', succeeded: true, explicitFail: false);
      },
    );
    await otaRoll.refreshStatus();
    picker.nextFile = tmp;
    await otaRoll.pickBinFile();
    await otaRoll.uploadSelectedFile();
    expect(otaRoll.phase, OtaPhase.rolledBack);
    expect(otaRoll.badge, 'Rolled back');
    expect(otaRoll.leftValue, '1.0.0');

    // 3) HTTP 200 "Update Successful!" + reboot that lands on the new
    //    version and is already past the boot check MUST be Updated.
    uptime = 100;
    final otaOk = RyvoOtaController(
      session: session,
      client: client,
      filePicker: picker,
      reconnectPollInterval: Duration.zero,
      uptimeGetter: () => uptime,
      uploadOverride: ({required baseUrl, required username, required password, required file, required onProgress}) async {
        uptime = 65; // board came back up past its 60 s boot check
        reportedVer = '1.2.0';
        return const OtaUploadResult(statusCode: 200, body: 'Update Successful!', succeeded: true, explicitFail: false);
      },
    );
    await otaOk.refreshStatus();
    picker.nextFile = tmp;
    await otaOk.pickBinFile();
    await otaOk.uploadSelectedFile();
    expect(otaOk.phase, OtaPhase.updated);
    expect(otaOk.leftValue, '1.2.0');
    session.dispose();
  });

  test('Slow reboot: Confirming survives a long outage and confirms after the boot check', () async {
    final session = await _makeSession();
    var boardDown = false;
    var reportedVer = '1.0.0';
    var uptime = 100;
    final client = RyvoOtaClient(
      httpClient: MockClient((req) async {
        if (req.url.path == '/update/Firmware%20Update') {
          if (boardDown) {
            throw const SocketException('board rebooting');
          }
          return http.Response('{"state":"NO UPDATE","current_version":"$reportedVer"}', 200);
        }
        return http.Response('{"value":""}', 200);
      }),
    );
    final picker = _FakePicker();
    final tmp = PickedFirmwareFile(
      name: 'ryvo.bin',
      sizeBytes: 1200000,
      path: '${Directory.systemTemp.path}/ryvo_slow.bin',
    );
    final ota = RyvoOtaController(
      session: session,
      client: client,
      filePicker: picker,
      reconnectPollInterval: Duration.zero,
      uptimeGetter: () => uptime,
      uploadOverride: ({required baseUrl, required username, required password, required file, required onProgress}) async {
        boardDown = true; // the board starts restarting right after the upload
        return const OtaUploadResult(statusCode: 200, body: 'Update Successful!', succeeded: true, explicitFail: false);
      },
    );
    await ota.refreshStatus();
    expect(ota.leftValue, '1.0.0');
    picker.nextFile = tmp;
    await ota.pickBinFile();

    final pending = ota.uploadSelectedFile();
    // Let the confirm loop run through many failed polls while the board
    // is "rebooting"; it must keep Confirming instead of failing.
    for (var i = 0; i < 30; i++) {
      await Future<void>.delayed(Duration.zero);
    }
    expect(ota.phase, OtaPhase.confirming);
    expect(ota.badge, 'Confirming…');

    // Board finally comes back on the new version, past the boot check.
    boardDown = false;
    reportedVer = '1.2.0';
    uptime = 90;
    await pending;
    expect(ota.phase, OtaPhase.updated);
    expect(ota.badge, 'Updated');
    expect(ota.leftValue, '1.2.0');
    ota.dispose();
    session.dispose();
  });

  test('Dropped connection mid-confirm and sub-boot-check uptime never declare failure', () async {
    final session = await _makeSession();
    var statusCalls = 0;
    var uptime = 100;
    final client = RyvoOtaClient(
      httpClient: MockClient((req) async {
        if (req.url.path == '/update/Firmware%20Update') {
          statusCalls++;
          if (statusCalls == 1) {
            // Pre-upload live version read: board still on the old firmware.
            return http.Response('{"state":"NO UPDATE","current_version":"1.0.0"}', 200);
          }
          if (statusCalls == 2) {
            // First status poll drops while the board restarts.
            throw const SocketException('connection dropped');
          }
          // From here the board is back on the new firmware, but the phone
          // keeps losing the connection every third poll.
          if (statusCalls % 3 == 0) {
            throw const SocketException('connection dropped');
          }
          return http.Response('{"state":"NO UPDATE","current_version":"1.2.0"}', 200);
        }
        return http.Response('{"value":""}', 200);
      }),
    );
    final picker = _FakePicker();
    final tmp = PickedFirmwareFile(
      name: 'ryvo.bin',
      sizeBytes: 1200000,
      path: '${Directory.systemTemp.path}/ryvo_drop.bin',
    );
    final ota = RyvoOtaController(
      session: session,
      client: client,
      filePicker: picker,
      reconnectPollInterval: Duration.zero,
      uptimeGetter: () => uptime,
      uploadOverride: ({required baseUrl, required username, required password, required file, required onProgress}) async {
        uptime = 12; // board is up but still inside its boot check window
        return const OtaUploadResult(statusCode: 200, body: 'Update Successful!', succeeded: true, explicitFail: false);
      },
    );
    await ota.refreshStatus();
    picker.nextFile = tmp;
    await ota.pickBinFile();

    final pending = ota.uploadSelectedFile();
    for (var i = 0; i < 40; i++) {
      await Future<void>.delayed(Duration.zero);
      if (i % 8 == 7) {
        // Still confirming; a new version inside the boot check is NOT yet
        // an Updated verdict, and dropped requests never flip to Failed.
        expect(ota.phase == OtaPhase.failed, isFalse);
        expect(ota.phase, anyOf(OtaPhase.installing, OtaPhase.confirming));
      }
    }
    expect(ota.phase, OtaPhase.confirming);
    expect(ota.badge, 'Confirming…');

    // Board finally reports uptime past the boot check.
    uptime = 75;
    await pending;
    expect(ota.phase, OtaPhase.updated);
    expect(ota.leftValue, '1.2.0');
    ota.dispose();
    session.dispose();
  });

  test('Rolled back: OTA install that lands back on the old version shows Rolled back', () async {
    final session = await _makeSession();
    var step = 0;
    var uptime = 300;
    final client = RyvoOtaClient(
      httpClient: MockClient((req) async {
        if (req.method == 'POST' && req.url.path == '/button/Check%20for%20Updates/press') {
          step = 1;
          return http.Response('', 200);
        }
        if (req.method == 'POST' && req.url.path == '/update/Firmware%20Update/install') {
          step = 2;
          uptime = 90;
          return http.Response('', 200);
        }
        if (req.url.path == '/update/Firmware%20Update') {
          if (step == 0) {
            return http.Response('{"state":"NO UPDATE","current_version":"1.0.0","value":"1.0.0"}', 200);
          }
          if (step == 1) {
            return http.Response(
              '{"state":"UPDATE AVAILABLE","current_version":"1.0.0","value":"1.1.0","summary":"Fixes","release_url":"https://github.com/x/y"}',
              200,
            );
          }
          // step >= 2: the board restarted and came back on the OLD version.
          return http.Response('{"state":"UPDATE AVAILABLE","current_version":"1.0.0","value":"1.1.0"}', 200);
        }
        if (req.url.path == '/text_sensor/Update%20Status') {
          if (step == 2) {
            step = 3;
            return http.Response('{"value":"Installing - restarting"}', 200);
          }
          return http.Response('{"value":"Downloading"}', 200);
        }
        return http.Response('{"value":""}', 200);
      }),
    );
    final ota = RyvoOtaController(
      session: session,
      client: client,
      checkPollInterval: Duration.zero,
      installPollInterval: Duration.zero,
      reconnectPollInterval: Duration.zero,
      uptimeGetter: () => uptime,
    );
    await ota.checkForUpdates();
    expect(ota.phase, OtaPhase.available);

    await ota.installUpdate();
    expect(ota.phase, OtaPhase.rolledBack);
    expect(ota.badge, 'Rolled back');
    expect(ota.headline, 'Update rolled back');
    expect(ota.leftValue, '1.0.0');
    ota.dispose();
    session.dispose();
  });

  test('Boot check patience: new version alone is not Updated until uptime passes the check', () async {
    final session = await _makeSession();
    var step = 0;
    var uptime = 300;
    final client = RyvoOtaClient(
      httpClient: MockClient((req) async {
        if (req.method == 'POST' && req.url.path == '/button/Check%20for%20Updates/press') {
          step = 1;
          return http.Response('', 200);
        }
        if (req.method == 'POST' && req.url.path == '/update/Firmware%20Update/install') {
          step = 2;
          return http.Response('', 200);
        }
        if (req.url.path == '/update/Firmware%20Update') {
          if (step == 0) {
            return http.Response('{"state":"NO UPDATE","current_version":"1.0.0","value":"1.0.0"}', 200);
          }
          if (step == 1) {
            return http.Response(
              '{"state":"UPDATE AVAILABLE","current_version":"1.0.0","value":"1.1.0","summary":"Fixes"}',
              200,
            );
          }
          return http.Response('{"state":"NO UPDATE","current_version":"1.1.0","value":"1.1.0"}', 200);
        }
        if (req.url.path == '/text_sensor/Update%20Status') {
          if (step == 2) {
            step = 3;
            return http.Response('{"value":"Installing - restarting"}', 200);
          }
          return http.Response('{"value":""}', 200);
        }
        if (req.url.path == '/sensor/Update%20Download%20Progress') {
          if (step == 2) {
            uptime = 20; // rebooted, still inside the boot check
            return http.Response('{"value":100}', 200);
          }
          return http.Response('{"value":null}', 200);
        }
        return http.Response('{"value":""}', 200);
      }),
    );
    final ota = RyvoOtaController(
      session: session,
      client: client,
      checkPollInterval: Duration.zero,
      installPollInterval: Duration.zero,
      reconnectPollInterval: Duration.zero,
      uptimeGetter: () => uptime,
    );
    await ota.checkForUpdates();
    expect(ota.phase, OtaPhase.available);

    final pending = ota.installUpdate();
    for (var i = 0; i < 30; i++) {
      await Future<void>.delayed(Duration.zero);
    }
    // The new version is running but has not survived the boot check yet:
    // the card must stay on Confirming, not claim Updated.
    expect(ota.phase, OtaPhase.confirming);
    expect(ota.badge, 'Confirming…');

    // The board crosses the 60 s boot-check mark.
    uptime = 61;
    await pending;
    expect(ota.phase, OtaPhase.updated);
    expect(ota.leftValue, '1.1.0');
    ota.dispose();
    session.dispose();
  });

  testWidgets('FirmwareUpdateCard renders approved update mockup cleanly at 412x915', (tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final session = await _makeSession();
    final ota = RyvoOtaController(
      session: session,
      client: RyvoOtaClient(
        httpClient: MockClient((req) async {
          if (req.url.path == '/update/Firmware%20Update') {
            return http.Response(
              '{"state":"UPDATE AVAILABLE","current_version":"1.0.0","value":"1.1.0","summary":"Fixes reconnect","release_url":"https://github.com/org/ryvo/releases/v1.1.0"}',
              200,
            );
          }
          return http.Response('{"value":""}', 200);
        }),
      ),
    );
    await ota.refreshStatus();

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(14),
            child: FirmwareUpdateCard(ota: ota),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Update available'), findsWidgets);
    expect(find.text('Fixes reconnect'), findsOneWidget);
    expect(find.textContaining('Restart warning'), findsOneWidget);
    expect(find.text('INSTALL FROM A FILE'), findsOneWidget);

    await tester.tap(find.text('Install update'));
    await tester.pumpAndSettle();
    expect(find.text('Install & restart'), findsOneWidget);
    expect(find.text('Not now'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
