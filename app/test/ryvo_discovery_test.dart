import 'package:flutter_test/flutter_test.dart';
import 'package:ryvo/data/ryvo_device.dart';

void main() {
  group('DiscoveredDeviceRegistry', () {
    test('filters non-Ryvo boards and merges _esphomelib + _http metadata', () {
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

      expect(
        reg.upsert(
          serviceName: 'ryvo-room1',
          serviceType: '_esphomelib._tcp.',
          ip: '192.168.0.225',
          port: 6053,
          txt: const <String, String>{
            'friendly_name': 'Ryvo Room 1',
            'project_name': 'ryvo.room1',
            'project_version': '1.0.0',
            'mac': 'AA:BB:CC:DD:EE:FF',
            'board': 'esp32dev',
          },
        ),
        isTrue,
      );

      expect(
        reg.upsert(
          serviceName: 'ryvo-room1',
          serviceType: '_http._tcp.',
          ip: '192.168.0.225',
          port: 8080,
          txt: const <String, String>{},
        ),
        isTrue,
      );

      expect(reg.devices, hasLength(1));
      final dev = reg.devices.single;
      expect(dev.friendlyName, 'Ryvo Room 1');
      expect(dev.baseUrl, 'http://192.168.0.225:8080');
      expect(dev.projectVersion, '1.0.0');
      expect(dev.mac, 'AA:BB:CC:DD:EE:FF');

      expect(reg.remove('ryvo-room1', '_esphomelib._tcp.'), isFalse);
      expect(reg.devices, hasLength(1));
      expect(reg.remove('ryvo-room1', '_http._tcp.'), isTrue);
      expect(reg.devices, isEmpty);
    });

    test('retains device until last active service type is removed and resets HTTP port', () {
      final reg = DiscoveredDeviceRegistry();
      expect(
        reg.upsert(
          serviceName: 'ryvo-room2',
          serviceType: '_esphomelib._tcp.',
          ip: '192.168.0.226',
          port: 6053,
          txt: const <String, String>{
            'friendly_name': 'Ryvo Room 2',
            'project_name': 'ryvo.room2',
          },
        ),
        isTrue,
      );
      expect(
        reg.upsert(
          serviceName: 'ryvo-room2',
          serviceType: '_http._tcp.',
          ip: '192.168.0.226',
          port: 8080,
          txt: const <String, String>{},
        ),
        isTrue,
      );
      expect(reg.devices.single.httpPort, 8080);

      expect(reg.remove('ryvo-room2', '_http._tcp.'), isTrue);
      expect(reg.devices, hasLength(1));
      expect(reg.devices.single.httpPort, 80);

      expect(reg.remove('ryvo-room2', '_esphomelib._tcp.'), isTrue);
      expect(reg.devices, isEmpty);
    });

    test('ignores records claiming a non-local public IP', () {
      final reg = DiscoveredDeviceRegistry();
      expect(
        reg.upsert(
          serviceName: 'ryvo-spoof',
          serviceType: '_esphomelib._tcp.',
          ip: '8.8.8.8',
          port: 6053,
          txt: const <String, String>{
            'friendly_name': 'Ryvo Spoof',
            'project_name': 'ryvo.room1',
          },
        ),
        isFalse,
      );
      expect(reg.devices, isEmpty);
    });
  });
}
