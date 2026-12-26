import 'package:flutter_test/flutter_test.dart';
import 'package:ryvo/core/local_http_policy.dart';

void main() {
  group('LocalHttpPolicy', () {
    test('allows local .local hostnames and private LAN IPv4 addresses', () {
      expect(
        LocalHttpPolicy.normalizeDeviceBaseUrl('ryvo-room1.local').toString(),
        'http://ryvo-room1.local',
      );
      expect(
        LocalHttpPolicy.normalizeDeviceBaseUrl('http://RYVO-ROOM1.LOCAL:80/')
            .toString(),
        'http://ryvo-room1.local',
      );
      expect(
        LocalHttpPolicy.normalizeDeviceBaseUrl('192.168.0.225').toString(),
        'http://192.168.0.225',
      );
      expect(
        LocalHttpPolicy.normalizeDeviceBaseUrl('192.168.4.1').toString(),
        'http://192.168.4.1',
      );
      expect(
        LocalHttpPolicy.normalizeDeviceBaseUrl('10.0.0.5:8080').toString(),
        'http://10.0.0.5:8080',
      );
      expect(
        LocalHttpPolicy.normalizeDeviceBaseUrl('172.16.1.2').toString(),
        'http://172.16.1.2',
      );
      expect(
        LocalHttpPolicy.normalizeDeviceBaseUrl('127.0.0.1:1234').toString(),
        'http://127.0.0.1:1234',
      );
      expect(
        LocalHttpPolicy.normalizeDeviceBaseUrl('http://[::1]:8080').toString(),
        'http://[::1]:8080',
      );
    });

    test('rejects plain HTTP to public hosts and malformed addresses', () {
      for (final bad in <String>[
        '',
        'http://example.com',
        'generativelanguage.googleapis.com',
        'http://8.8.8.8',
        'http://172.32.0.1',
        'http://192.169.0.1',
        'ftp://192.168.0.225',
        'http://user:pass@192.168.0.225',
        'http://192.168.0.225/switch/Relay%201',
        'http://192.168.0.225?foo=1',
        'http://ryvo-room1.local\r\nX: y',
      ]) {
        expect(
          () => LocalHttpPolicy.normalizeDeviceBaseUrl(bad),
          throwsA(isA<InsecureUrlException>()),
          reason: 'Expected rejection for "$bad"',
        );
      }
    });

    test('permits HTTPS for external cloud hosts and rejects HTTP', () {
      expect(
        () => LocalHttpPolicy.validateCloudHttpsUri(
          Uri.parse('https://generativelanguage.googleapis.com/v1beta/models'),
        ),
        returnsNormally,
      );
      expect(
        () => LocalHttpPolicy.validateCloudHttpsUri(
          Uri.parse('http://generativelanguage.googleapis.com/v1beta/models'),
        ),
        throwsA(isA<InsecureUrlException>()),
      );
      expect(
        () => LocalHttpPolicy.validateCloudHttpsUri(
          Uri.parse('http://api.open-meteo.com/v1/forecast'),
        ),
        throwsA(isA<InsecureUrlException>()),
      );
    });

    test('refuses to build Basic Auth header for off-LAN plain HTTP', () {
      expect(
        () => LocalHttpPolicy.buildBasicAuthHeader(
          targetUri: Uri.parse('http://example.com/switch/Relay%201'),
          username: 'ryvo',
          password: 'secret',
        ),
        throwsA(isA<InsecureUrlException>()),
      );
      expect(
        LocalHttpPolicy.buildBasicAuthHeader(
          targetUri: Uri.parse('http://192.168.0.225/switch/Relay%201'),
          username: 'ryvo',
          password: 'secret',
        ),
        'Basic cnl2bzpzZWNyZXQ=',
      );
      expect(
        LocalHttpPolicy.buildBasicAuthHeader(
          targetUri: Uri.parse('https://example.com/switch/Relay%201'),
          username: 'ryvo',
          password: 'secret',
        ),
        'Basic cnl2bzpzZWNyZXQ=',
      );
    });

    test('isXmlCleartextHost mirrors network_security_config.xml', () {
      expect(LocalHttpPolicy.isXmlCleartextHost('ryvo-room1.local'), isTrue);
      expect(LocalHttpPolicy.isXmlCleartextHost('192.168.4.1'), isTrue);
      expect(LocalHttpPolicy.isXmlCleartextHost('192.168.0.225'), isFalse);
      expect(LocalHttpPolicy.isXmlCleartextHost('example.com'), isFalse);
    });
  });
}
