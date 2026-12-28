import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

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

const String _manifestUrlStr = 'https://releases.test/manifest.json';
final Uint8List _fakeDigest = Uint8List.fromList(
  List<int>.generate(32, (i) => (i * 7 + 3) & 0xFF),
);
final String _fakeShaHex = _fakeDigest
    .map((b) => b.toRadixString(16).padLeft(2, '0'))
    .join();
final Uint8List _binBytes = Uint8List.fromList(
  List<int>.generate(2048, (i) => 0xE9),
);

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

/// Release manifest in the exact `tools/make_release.py` shape.
String _manifest({
  String version = '1.2.0',
  String sha256 = '',
  String summary = 'Fixes reconnect',
  String name = 'Ryvo 1.2.0',
  String project = 'ryvo.room1',
  bool signed = true,
  String path = 'ryvo-room1.ota.bin',
}) {
  return jsonEncode(<String, dynamic>{
    'name': name,
    'version': version,
    'project_name': project,
    'proto_ver': 1,
    'min_app_ver': '1.0.0',
    'signed': signed,
    'builds': <Map<String, dynamic>>[
      <String, dynamic>{
        'chipFamily': 'ESP32',
        'ota': <String, dynamic>{
          'path': path,
          'md5': '0123456789abcdef0123456789abcdef',
          'sha256': sha256.isEmpty ? _fakeShaHex : sha256,
          'summary': summary,
          'release_url': 'https://github.com/iamaritrasaha/ryvo/releases',
        },
      },
    ],
  });
}

void main() {
  test('RyvoOtaMeta maps board upload errors to real reasons', () {
    expect(
      RyvoOtaMeta.uploadErrorHint('downgrade_rejected'),
      contains('newer than the running version'),
    );
    expect(
      RyvoOtaMeta.uploadErrorHint('ota_signature_invalid'),
      contains('signature'),
    );
    expect(
      RyvoOtaMeta.uploadErrorHint('wrong_project'),
      contains('different project'),
    );
    expect(RyvoOtaMeta.uploadErrorHint(''), isEmpty);
    expect(RyvoOtaMeta.uploadErrorHint('weird_code'), contains('weird_code'));
    expect(RyvoOtaMeta.formatBytes(1136167), '1.08 MB');
    expect(OtaStatusInfo.safeUrl('javascript:alert(1)'), isEmpty);
    expect(
      OtaStatusInfo.safeUrl('https://github.com/org/repo/releases'),
      startsWith('https://'),
    );
  });

  test('App-driven check: newer manifest shows available with release notes', () async {
    final session = await _makeSession();
    var boardVer = '1.0.0';
    final client = RyvoOtaClient(
      httpClient: MockClient((req) async {
        if (req.url.path == '/update/Firmware%20Update') {
          return http.Response(
            '{"state":"NO UPDATE","current_version":"$boardVer"}',
            200,
          );
        }
        if (req.url.path == '/manifest.json') {
          return http.Response(_manifest(), 200);
        }
        return http.Response('Not found', 404);
      }),
      manifestUrl: Uri.parse(_manifestUrlStr),
    );

    final ota = RyvoOtaController(
      session: session,
      client: client,
      reconnectPollInterval: Duration.zero,
    );

    await ota.refreshStatus();
    expect(ota.phase, OtaPhase.idle);

    await ota.checkForUpdates();
    expect(ota.phase, OtaPhase.available);
    expect(ota.canInstall, isTrue);
    expect(ota.info?.summary, 'Fixes reconnect');
    expect(ota.info?.title, 'Ryvo 1.2.0');
    expect(ota.info?.releaseUrl, startsWith('https://github.com'));
    expect(ota.leftValue, '1.0.0');
    expect(ota.rightValue, '1.2.0');
    ota.dispose();
    session.dispose();
  });

  test('App-driven check: same version shows up to date, no install', () async {
    final session = await _makeSession();
    final client = RyvoOtaClient(
      httpClient: MockClient((req) async {
        if (req.url.path == '/update/Firmware%20Update') {
          return http.Response(
            '{"state":"NO UPDATE","current_version":"1.2.0"}',
            200,
          );
        }
        if (req.url.path == '/manifest.json') {
          return http.Response(_manifest(), 200);
        }
        return http.Response('Not found', 404);
      }),
      manifestUrl: Uri.parse(_manifestUrlStr),
    );

    final ota = RyvoOtaController(
      session: session,
      client: client,
      reconnectPollInterval: Duration.zero,
    );
    await ota.checkForUpdates();
    expect(ota.phase, OtaPhase.upToDate);
    expect(ota.canInstall, isFalse);
    ota.dispose();
    session.dispose();
  });

  test('App-driven check failures surface the real reason', () async {
    final session = await _makeSession();

    // 1) Board unreachable: the reason says the version could not be read.
    final otaBoard = RyvoOtaController(
      session: session,
      client: RyvoOtaClient(
        httpClient: MockClient((req) async {
          if (req.url.path == '/update/Firmware%20Update') {
            throw const SocketException('board offline');
          }
          return http.Response('Not found', 404);
        }),
        manifestUrl: Uri.parse(_manifestUrlStr),
      ),
      reconnectPollInterval: Duration.zero,
    );
    await otaBoard.checkForUpdates();
    expect(otaBoard.phase, OtaPhase.failed);
    expect(otaBoard.badge, 'Check failed');
    expect(otaBoard.errRaw, contains('Could not read the installed version'));
    otaBoard.dispose();

    // 2) Manifest fetch fails with a real HTTP status.
    final otaHttp = RyvoOtaController(
      session: session,
      client: RyvoOtaClient(
        httpClient: MockClient((req) async {
          if (req.url.path == '/update/Firmware%20Update') {
            return http.Response(
              '{"state":"NO UPDATE","current_version":"1.0.0"}',
              200,
            );
          }
          if (req.url.path == '/manifest.json') {
            return http.Response('boom', 500);
          }
          return http.Response('Not found', 404);
        }),
        manifestUrl: Uri.parse(_manifestUrlStr),
      ),
      reconnectPollInterval: Duration.zero,
    );
    await otaHttp.checkForUpdates();
    expect(otaHttp.phase, OtaPhase.failed);
    expect(otaHttp.errRaw, contains('HTTP 500'));
    otaHttp.dispose();

    // 3) Manifest for a different project is refused before any install.
    final otaProj = RyvoOtaController(
      session: session,
      client: RyvoOtaClient(
        httpClient: MockClient((req) async {
          if (req.url.path == '/update/Firmware%20Update') {
            return http.Response(
              '{"state":"NO UPDATE","current_version":"1.0.0"}',
              200,
            );
          }
          if (req.url.path == '/manifest.json') {
            return http.Response(_manifest(project: 'other.project'), 200);
          }
          return http.Response('Not found', 404);
        }),
        manifestUrl: Uri.parse(_manifestUrlStr),
      ),
      reconnectPollInterval: Duration.zero,
    );
    await otaProj.checkForUpdates();
    expect(otaProj.phase, OtaPhase.failed);
    expect(otaProj.errRaw, contains('ryvo.room1'));
    otaProj.dispose();
    session.dispose();
  });

  test('Full app-driven install: download, send, install, restart, confirm', () async {
    final session = await _makeSession();
    var boardVer = '1.0.0';
    var uptime = 100;
    Uint8List? uploadedBytes;
    final client = RyvoOtaClient(
      httpClient: MockClient((req) async {
        if (req.url.path == '/update/Firmware%20Update') {
          return http.Response(
            '{"state":"NO UPDATE","current_version":"$boardVer"}',
            200,
          );
        }
        if (req.url.path == '/manifest.json') {
          return http.Response(_manifest(), 200);
        }
        if (req.url.path == '/ryvo-room1.ota.bin') {
          return http.Response.bytes(_binBytes, 200);
        }
        return http.Response('Not found', 404);
      }),
      manifestUrl: Uri.parse(_manifestUrlStr),
    );

    final ota = RyvoOtaController(
      session: session,
      client: client,
      reconnectPollInterval: Duration.zero,
      uptimeGetter: () => uptime,
      fileHasher: (path) async => _fakeDigest,
      uploadOverride:
          ({required baseUrl, required username, required password, required file, required onProgress}) async {
        uploadedBytes = await File(file.path).readAsBytes();
        expect(file.sizeBytes, _binBytes.length);
        onProgress(_binBytes.length, _binBytes.length);
        boardVer = '1.2.0';
        uptime = 65; // board came back up past its 60 s boot check
        return const OtaUploadResult(
          statusCode: 200,
          body: 'Update Successful!',
          succeeded: true,
          explicitFail: false,
        );
      },
    );

    await ota.checkForUpdates();
    expect(ota.phase, OtaPhase.available);

    await ota.installUpdate();
    expect(uploadedBytes, equals(_binBytes.toList()));
    expect(ota.phase, OtaPhase.updated);
    expect(ota.badge, 'Updated');
    expect(ota.leftValue, '1.2.0');
    expect(
      ota.steps.map((s) => s.label).toList(),
      <String>['Download', 'Send to Ryvo', 'Install', 'Restart', 'Confirm version'],
    );
    expect(ota.steps.last.state, 'done');
    expect(ota.steps.last.detail, '1.2.0');
    ota.dispose();
    session.dispose();
  });

  test('SHA-256 mismatch in the downloaded file fails with the real reason', () async {
    final session = await _makeSession();
    var uploadCalled = false;
    final client = RyvoOtaClient(
      httpClient: MockClient((req) async {
        if (req.url.path == '/update/Firmware%20Update') {
          return http.Response(
            '{"state":"NO UPDATE","current_version":"1.0.0"}',
            200,
          );
        }
        if (req.url.path == '/manifest.json') {
          return http.Response(_manifest(sha256: 'ab' * 32), 200);
        }
        if (req.url.path == '/ryvo-room1.ota.bin') {
          return http.Response.bytes(_binBytes, 200);
        }
        return http.Response('Not found', 404);
      }),
      manifestUrl: Uri.parse(_manifestUrlStr),
    );

    final ota = RyvoOtaController(
      session: session,
      client: client,
      reconnectPollInterval: Duration.zero,
      fileHasher: (path) async => _fakeDigest,
      uploadOverride:
          ({required baseUrl, required username, required password, required file, required onProgress}) async {
        uploadCalled = true;
        return const OtaUploadResult(statusCode: 200, body: '', succeeded: true, explicitFail: false);
      },
    );

    await ota.checkForUpdates();
    await ota.installUpdate();
    expect(uploadCalled, isFalse, reason: 'a bad file must never be sent to the board');
    expect(ota.phase, OtaPhase.failed);
    expect(ota.badge, 'Download failed');
    expect(ota.errRaw, contains('SHA-256 mismatch'));
    expect(ota.steps.first.state, 'fail');
    ota.dispose();
    session.dispose();
  });

  test('Board rejection (downgrade_rejected) fails with its real reason', () async {
    final session = await _makeSession();
    final client = RyvoOtaClient(
      httpClient: MockClient((req) async {
        if (req.url.path == '/update/Firmware%20Update') {
          return http.Response(
            '{"state":"NO UPDATE","current_version":"1.0.0"}',
            200,
          );
        }
        if (req.url.path == '/manifest.json') {
          return http.Response(_manifest(), 200);
        }
        if (req.url.path == '/ryvo-room1.ota.bin') {
          return http.Response.bytes(_binBytes, 200);
        }
        return http.Response('Not found', 404);
      }),
      manifestUrl: Uri.parse(_manifestUrlStr),
    );

    final ota = RyvoOtaController(
      session: session,
      client: client,
      reconnectPollInterval: Duration.zero,
      fileHasher: (path) async => _fakeDigest,
      uploadOverride:
          ({required baseUrl, required username, required password, required file, required onProgress}) async {
        onProgress(_binBytes.length, _binBytes.length);
        return const OtaUploadResult(
          statusCode: 409,
          body: 'downgrade_rejected',
          succeeded: false,
          explicitFail: true,
        );
      },
    );

    await ota.checkForUpdates();
    await ota.installUpdate();
    expect(ota.phase, OtaPhase.failed);
    expect(ota.errRaw, 'Ryvo reported: downgrade_rejected');
    expect(ota.description, contains('newer than the running version'));
    expect(ota.steps[2].state, 'fail'); // Install stage
    ota.dispose();
    session.dispose();
  });

  test('Lost reply after upload is not a failure: board returns on new version', () async {
    final session = await _makeSession();
    var boardDown = false;
    var boardVer = '1.0.0';
    var uptime = 100;
    final client = RyvoOtaClient(
      httpClient: MockClient((req) async {
        if (req.url.path == '/update/Firmware%20Update') {
          if (boardDown) throw const SocketException('board rebooting');
          return http.Response(
            '{"state":"NO UPDATE","current_version":"$boardVer"}',
            200,
          );
        }
        if (req.url.path == '/manifest.json') {
          return http.Response(_manifest(), 200);
        }
        if (req.url.path == '/ryvo-room1.ota.bin') {
          return http.Response.bytes(_binBytes, 200);
        }
        return http.Response('Not found', 404);
      }),
      manifestUrl: Uri.parse(_manifestUrlStr),
    );

    var uploadRan = false;
    final ota = RyvoOtaController(
      session: session,
      client: client,
      reconnectPollInterval: Duration.zero,
      uptimeGetter: () => uptime,
      fileHasher: (path) async => _fakeDigest,
      uploadOverride:
          ({required baseUrl, required username, required password, required file, required onProgress}) async {
        onProgress(_binBytes.length, _binBytes.length);
        boardDown = true; // the board restarts right after the upload
        uploadRan = true;
        throw const SocketException('reply lost during restart');
      },
    );

    await ota.checkForUpdates();
    final pending = ota.installUpdate();
    for (var i = 0; i < 5000 && !uploadRan; i++) {
      await Future<void>.delayed(Duration.zero);
    }
    expect(uploadRan, isTrue);
    for (var i = 0; i < 20; i++) {
      await Future<void>.delayed(Duration.zero);
    }
    // A lost reply must show Confirming, never Failed.
    expect(ota.phase, OtaPhase.confirming);
    expect(ota.badge, 'Confirming…');

    // Board comes back on the new version, past the boot check.
    boardDown = false;
    boardVer = '1.2.0';
    uptime = 90;
    await pending;
    expect(ota.phase, OtaPhase.updated);
    expect(ota.leftValue, '1.2.0');
    ota.dispose();
    session.dispose();
  });

  test('Lost reply without any restart means the update did not complete', () async {
    final session = await _makeSession();
    var uptime = 100; // board never reboots: uptime never resets
    final client = RyvoOtaClient(
      httpClient: MockClient((req) async {
        if (req.url.path == '/update/Firmware%20Update') {
          return http.Response(
            '{"state":"NO UPDATE","current_version":"1.0.0"}',
            200,
          );
        }
        if (req.url.path == '/manifest.json') {
          return http.Response(_manifest(), 200);
        }
        if (req.url.path == '/ryvo-room1.ota.bin') {
          return http.Response.bytes(_binBytes, 200);
        }
        return http.Response('Not found', 404);
      }),
      manifestUrl: Uri.parse(_manifestUrlStr),
    );

    final ota = RyvoOtaController(
      session: session,
      client: client,
      reconnectPollInterval: Duration.zero,
      uptimeGetter: () => uptime,
      fileHasher: (path) async => _fakeDigest,
      uploadOverride:
          ({required baseUrl, required username, required password, required file, required onProgress}) async {
        onProgress(700, _binBytes.length); // dropped mid-stream
        throw const SocketException('connection lost mid-upload');
      },
    );

    await ota.checkForUpdates();
    await ota.installUpdate();
    expect(ota.phase, OtaPhase.failed);
    expect(ota.headline, 'Update did not complete');
    expect(ota.errRaw, contains('connection lost mid-upload'));
    expect(ota.steps[1].state, 'warn'); // Send to Ryvo interrupted
    ota.dispose();
    session.dispose();
  });

  test('App-driven rollback: board restarts back onto the old version', () async {
    final session = await _makeSession();
    var boardDown = false;
    var uptime = 300;
    final client = RyvoOtaClient(
      httpClient: MockClient((req) async {
        if (req.url.path == '/update/Firmware%20Update') {
          if (boardDown) throw const SocketException('board rebooting');
          // Comes back still on 1.0.0: the new image failed its boot check.
          return http.Response(
            '{"state":"NO UPDATE","current_version":"1.0.0"}',
            200,
          );
        }
        if (req.url.path == '/manifest.json') {
          return http.Response(_manifest(), 200);
        }
        if (req.url.path == '/ryvo-room1.ota.bin') {
          return http.Response.bytes(_binBytes, 200);
        }
        return http.Response('Not found', 404);
      }),
      manifestUrl: Uri.parse(_manifestUrlStr),
    );

    var uploadRan = false;
    final ota = RyvoOtaController(
      session: session,
      client: client,
      reconnectPollInterval: Duration.zero,
      uptimeGetter: () => uptime,
      fileHasher: (path) async => _fakeDigest,
      uploadOverride:
          ({required baseUrl, required username, required password, required file, required onProgress}) async {
        onProgress(_binBytes.length, _binBytes.length);
        boardDown = true;
        uploadRan = true;
        return const OtaUploadResult(
          statusCode: 200,
          body: 'Update Successful!',
          succeeded: true,
          explicitFail: false,
        );
      },
    );

    await ota.checkForUpdates();
    final pending = ota.installUpdate();
    for (var i = 0; i < 5000 && !uploadRan; i++) {
      await Future<void>.delayed(Duration.zero);
    }
    expect(uploadRan, isTrue);
    for (var i = 0; i < 20; i++) {
      await Future<void>.delayed(Duration.zero);
    }
    // Board finished rebooting; still on the old version with fresh uptime.
    boardDown = false;
    uptime = 65;
    await pending;
    expect(ota.phase, OtaPhase.rolledBack);
    expect(ota.badge, 'Rolled back');
    expect(ota.headline, 'Update rolled back');
    expect(ota.leftValue, '1.0.0');
    ota.dispose();
    session.dispose();
  });

  test('Boot-check patience: new version alone is not Updated until uptime passes', () async {
    final session = await _makeSession();
    var boardVer = '1.0.0';
    var uptime = 100;
    final client = RyvoOtaClient(
      httpClient: MockClient((req) async {
        if (req.url.path == '/update/Firmware%20Update') {
          return http.Response(
            '{"state":"NO UPDATE","current_version":"$boardVer"}',
            200,
          );
        }
        if (req.url.path == '/manifest.json') {
          return http.Response(_manifest(), 200);
        }
        if (req.url.path == '/ryvo-room1.ota.bin') {
          return http.Response.bytes(_binBytes, 200);
        }
        return http.Response('Not found', 404);
      }),
      manifestUrl: Uri.parse(_manifestUrlStr),
    );

    var uploadRan = false;
    final ota = RyvoOtaController(
      session: session,
      client: client,
      reconnectPollInterval: Duration.zero,
      uptimeGetter: () => uptime,
      fileHasher: (path) async => _fakeDigest,
      uploadOverride:
          ({required baseUrl, required username, required password, required file, required onProgress}) async {
        onProgress(_binBytes.length, _binBytes.length);
        boardVer = '1.2.0';
        uptime = 20; // rebooted, still inside the boot check
        uploadRan = true;
        return const OtaUploadResult(
          statusCode: 200,
          body: 'Update Successful!',
          succeeded: true,
          explicitFail: false,
        );
      },
    );

    await ota.checkForUpdates();
    final pending = ota.installUpdate();
    for (var i = 0; i < 5000 && !uploadRan; i++) {
      await Future<void>.delayed(Duration.zero);
    }
    expect(uploadRan, isTrue);
    for (var i = 0; i < 20; i++) {
      await Future<void>.delayed(Duration.zero);
    }
    expect(ota.phase, OtaPhase.confirming);
    expect(ota.badge, 'Confirming…');

    // The board crosses the 60 s boot-check mark.
    uptime = 61;
    await pending;
    expect(ota.phase, OtaPhase.updated);
    expect(ota.leftValue, '1.2.0');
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
          return http.Response(
            '{"state":"NO UPDATE","current_version":"$reportedVer"}',
            200,
          );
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
      uploadOverride:
          ({required baseUrl, required username, required password, required file, required onProgress}) async {
        onProgress(600000, 1200000);
        return const OtaUploadResult(
          statusCode: 200,
          body: 'Update Failed!',
          succeeded: false,
          explicitFail: true,
        );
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
      uploadOverride:
          ({required baseUrl, required username, required password, required file, required onProgress}) async {
        uptime = 5; // simulated reboot
        return const OtaUploadResult(
          statusCode: 200,
          body: 'Update Successful!',
          succeeded: true,
          explicitFail: false,
        );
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
      uploadOverride:
          ({required baseUrl, required username, required password, required file, required onProgress}) async {
        uptime = 65; // board came back up past its 60 s boot check
        reportedVer = '1.2.0';
        return const OtaUploadResult(
          statusCode: 200,
          body: 'Update Successful!',
          succeeded: true,
          explicitFail: false,
        );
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

  test('Slow reboot: file upload Confirming survives a long outage', () async {
    final session = await _makeSession();
    var boardDown = false;
    var reportedVer = '1.0.0';
    var uptime = 100;
    final client = RyvoOtaClient(
      httpClient: MockClient((req) async {
        if (req.url.path == '/update/Firmware%20Update') {
          if (boardDown) throw const SocketException('board rebooting');
          return http.Response(
            '{"state":"NO UPDATE","current_version":"$reportedVer"}',
            200,
          );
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
      uploadOverride:
          ({required baseUrl, required username, required password, required file, required onProgress}) async {
        boardDown = true; // the board starts restarting right after the upload
        return const OtaUploadResult(
          statusCode: 200,
          body: 'Update Successful!',
          succeeded: true,
          explicitFail: false,
        );
      },
    );
    await ota.refreshStatus();
    expect(ota.leftValue, '1.0.0');
    picker.nextFile = tmp;
    await ota.pickBinFile();

    final pending = ota.uploadSelectedFile();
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
            return http.Response(
              '{"state":"NO UPDATE","current_version":"1.0.0"}',
              200,
            );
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
          return http.Response(
            '{"state":"NO UPDATE","current_version":"1.2.0"}',
            200,
          );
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
      uploadOverride:
          ({required baseUrl, required username, required password, required file, required onProgress}) async {
        uptime = 12; // board is up but still inside its boot check window
        return const OtaUploadResult(
          statusCode: 200,
          body: 'Update Successful!',
          succeeded: true,
          explicitFail: false,
        );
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
        expect(ota.phase, anyOf(OtaPhase.sending, OtaPhase.installing, OtaPhase.confirming));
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

  testWidgets('FirmwareUpdateCard renders available update cleanly at 412x915', (tester) async {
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
              '{"state":"NO UPDATE","current_version":"1.0.0"}',
              200,
            );
          }
          if (req.url.path == '/manifest.json') {
            return http.Response(_manifest(), 200);
          }
          return http.Response('{"value":""}', 200);
        }),
        manifestUrl: Uri.parse(_manifestUrlStr),
      ),
      reconnectPollInterval: Duration.zero,
    );
    await ota.refreshStatus();
    await ota.checkForUpdates();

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
    ota.dispose();
    session.dispose();
  });
}
