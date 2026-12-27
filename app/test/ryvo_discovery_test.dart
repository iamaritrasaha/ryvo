import 'package:flutter_test/flutter_test.dart';
import 'package:ryvo/data/ryvo_device.dart';

void main() {
  group('DiscoveredDeviceRegistry', () {
    test('accepts strictly _ryvo._tcp ryvo-v1 boards and ignores non-paired services', () {
      final reg = DiscoveredDeviceRegistry();

      expect(
        reg.upsert(
          serviceName: 'kitchen-plug',
          serviceType: '_esphomelib._tcp.',
          ip: '192.168.0.10',
          port: 6053,
          txt: const <String, String>{
            'friendly_name': 'Kitchen Plug',
            'project_name': 'other.plug',
          },
        ),
        isFalse,
      );

      // Non-paired ESPHome and generic HTTP announcements are strictly ignored.
      expect(
        reg.upsert(
          serviceName: 'ryvo-room1',
          serviceType: '_esphomelib._tcp.',
          ip: '192.168.0.225',
          port: 6053,
          txt: const <String, String>{
            'friendly_name': 'Ryvo Room 1',
            'project_name': 'ryvo.room1',
          },
        ),
        isFalse,
      );
      expect(
        reg.upsert(
          serviceName: 'ryvo-room1',
          serviceType: '_http._tcp.',
          ip: '192.168.0.225',
          port: 8080,
          txt: const <String, String>{},
        ),
        isFalse,
      );

      // Wrong protocol tag on _ryvo._tcp is also rejected.
      expect(
        reg.upsert(
          serviceName: 'ryvo-old',
          serviceType: '_ryvo._tcp.',
          ip: '192.168.0.226',
          port: 80,
          txt: const <String, String>{
            'friendly_name': 'Old Ryvo',
            'proto': 'legacy',
          },
        ),
        isFalse,
      );

      expect(
        reg.upsert(
          serviceName: 'ryvo-7d2106',
          serviceType: '_ryvo._tcp.',
          ip: '192.168.0.225',
          port: 80,
          txt: const <String, String>{
            'friendly_name': 'Ryvo Room 1',
            'project_name': 'ryvo.room1',
            'project_version': '1.1.0',
            'proto': 'ryvo-v1',
            'mac': 'AA:BB:CC:DD:EE:FF',
            'board': 'esp32dev',
          },
        ),
        isTrue,
      );

      expect(reg.devices, hasLength(1));
      final dev = reg.devices.single;
      expect(dev.friendlyName, 'Ryvo Room 1');
      expect(dev.baseUrl, 'http://192.168.0.225');
      expect(dev.localHostname, 'ryvo-7d2106.local');
      expect(dev.projectVersion, '1.1.0');
      expect(dev.mac, 'AA:BB:CC:DD:EE:FF');

      // Ignoring loss of non-_ryvo._tcp leaves the paired board intact.
      expect(reg.remove('ryvo-7d2106', '_http._tcp.'), isFalse);
      expect(reg.devices, hasLength(1));
      expect(reg.remove('ryvo-7d2106', '_ryvo._tcp.'), isTrue);
      expect(reg.devices, isEmpty);
    });

    test('ignores records claiming a non-local public IP', () {
      final reg = DiscoveredDeviceRegistry();
      expect(
        reg.upsert(
          serviceName: 'ryvo-spoof',
          serviceType: '_ryvo._tcp.',
          ip: '8.8.8.8',
          port: 80,
          txt: const <String, String>{
            'friendly_name': 'Ryvo Spoof',
            'project_name': 'ryvo.room1',
            'proto': 'ryvo-v1',
          },
        ),
        isFalse,
      );
      expect(reg.devices, isEmpty);
    });
  });
}
