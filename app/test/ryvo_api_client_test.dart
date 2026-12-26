import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:ryvo/data/ryvo_api_client.dart';

void main() {
  group('RyvoApiClient.verifyLogin', () {
    late HttpServer server;
    late String baseUrl;
    late RyvoApiClient client;

    String expectedAuth = 'Basic ${base64Encode(utf8.encode('ryvo:test-pw'))}';
    bool redirectRelay1 = false;
    int redirectTargetHits = 0;
    bool htmlRelay1 = false;
    bool wrongJsonRelay1 = false;
    bool minimalNode = false;
    bool relay1State = true;

    late HttpServer redirectTarget;

    setUp(() async {
      redirectRelay1 = false;
      redirectTargetHits = 0;
      htmlRelay1 = false;
      wrongJsonRelay1 = false;
      minimalNode = false;
      relay1State = true;

      redirectTarget = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      redirectTarget.listen((req) {
        redirectTargetHits++;
        req.response.statusCode = 200;
        req.response.write('{"name":"Relay 1","value":true}');
        req.response.close();
      });

      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      baseUrl = 'http://127.0.0.1:${server.port}';
      client = RyvoApiClient();

      server.listen((req) async {
        final auth = req.headers.value(HttpHeaders.authorizationHeader);
        if (auth != expectedAuth) {
          req.response.statusCode = 401;
          req.response.write('Unauthorized');
          await req.response.close();
          return;
        }

        final rawPath = req.uri.path;
        if (rawPath == '/switch/Relay%201') {
          if (redirectRelay1) {
            req.response.statusCode = 302;
            req.response.headers.set(
              HttpHeaders.locationHeader,
              'http://127.0.0.1:${redirectTarget.port}/steal',
            );
            await req.response.close();
            return;
          }
          if (htmlRelay1) {
            req.response.statusCode = 200;
            req.response.headers.contentType = ContentType.html;
            req.response.write('<html><body>Router login</body></html>');
            await req.response.close();
            return;
          }
          if (wrongJsonRelay1) {
            req.response.statusCode = 200;
            req.response.write('{"name":"Kitchen Plug","value":true}');
            await req.response.close();
            return;
          }
          req.response.statusCode = 200;
          req.response.write(
            jsonEncode(<String, dynamic>{
              'id': 'switch-relay_1',
              'name': 'Relay 1',
              'value': relay1State,
              'state': relay1State ? 'ON' : 'OFF',
            }),
          );
          await req.response.close();
          return;
        }

        if (rawPath == '/update/Firmware%20Update' && !minimalNode) {
          req.response.statusCode = 200;
          req.response.write(
            jsonEncode(<String, dynamic>{
              'current_version': '1.0.0',
              'state': 'NO UPDATE',
            }),
          );
          await req.response.close();
          return;
        }

        if (rawPath == '/ryvo/wifi/status' && !minimalNode) {
          req.response.statusCode = 200;
          req.response.write(
            jsonEncode(<String, dynamic>{
              'connected': true,
              'ssid': 'HomeWiFi',
              'ip': '192.168.0.225',
              'mdns': 'ryvo-room1.local',
            }),
          );
          await req.response.close();
          return;
        }

        req.response.statusCode = 404;
        await req.response.close();
      });
    });

    tearDown(() async {
      client.close();
      await server.close(force: true);
      await redirectTarget.close(force: true);
    });

    test('verifies login and reads Relay 1 + optional metadata', () async {
      final info = await client.verifyLogin(
        baseUrl: baseUrl,
        username: 'ryvo',
        password: 'test-pw',
        fallbackDeviceName: 'Ryvo Room 1',
      );
      expect(info.baseUrl, baseUrl);
      expect(info.deviceName, 'Ryvo Room 1');
      expect(info.relay1On, isTrue);
      expect(info.projectVersion, '1.0.0');
      expect(info.mdnsHostname, 'ryvo-room1.local');
      expect(info.wifiSsid, 'HomeWiFi');
    });

    test('succeeds on minimal nodes without update/wifi endpoints', () async {
      minimalNode = true;
      relay1State = false;
      final info = await client.verifyLogin(
        baseUrl: baseUrl,
        username: 'ryvo',
        password: 'test-pw',
      );
      expect(info.relay1On, isFalse);
      expect(info.projectVersion, isNull);
      expect(info.wifiSsid, isNull);
    });

    test('rejects wrong password without leaking password text', () async {
      try {
        await client.verifyLogin(
          baseUrl: baseUrl,
          username: 'ryvo',
          password: 'super-secret-wrong-pw',
        );
        fail('Expected RyvoApiException');
      } on RyvoApiException catch (e) {
        expect(e.kind, RyvoAuthErrorKind.invalidCredentials);
        expect(e.message, isNot(contains('super-secret-wrong-pw')));
      }
    });

    test('blocks redirects so Basic Auth is never replayed', () async {
      redirectRelay1 = true;
      try {
        await client.verifyLogin(
          baseUrl: baseUrl,
          username: 'ryvo',
          password: 'test-pw',
        );
        fail('Expected RyvoApiException');
      } on RyvoApiException catch (e) {
        expect(e.kind, RyvoAuthErrorKind.redirectRejected);
        expect(redirectTargetHits, 0);
      }
    });

    test('rejects non-Ryvo HTML and wrong JSON responses', () async {
      htmlRelay1 = true;
      await expectLater(
        client.verifyLogin(
          baseUrl: baseUrl,
          username: 'ryvo',
          password: 'test-pw',
        ),
        throwsA(
          isA<RyvoApiException>().having(
            (e) => e.kind,
            'kind',
            RyvoAuthErrorKind.notRyvoDevice,
          ),
        ),
      );

      htmlRelay1 = false;
      wrongJsonRelay1 = true;
      await expectLater(
        client.verifyLogin(
          baseUrl: baseUrl,
          username: 'ryvo',
          password: 'test-pw',
        ),
        throwsA(
          isA<RyvoApiException>().having(
            (e) => e.kind,
            'kind',
            RyvoAuthErrorKind.notRyvoDevice,
          ),
        ),
      );
    });

    test('rejects external plain HTTP address before connecting', () async {
      await expectLater(
        client.verifyLogin(
          baseUrl: 'http://example.com',
          username: 'ryvo',
          password: 'test-pw',
        ),
        throwsA(
          isA<RyvoApiException>().having(
            (e) => e.kind,
            'kind',
            RyvoAuthErrorKind.invalidAddress,
          ),
        ),
      );
    });
  });
}
