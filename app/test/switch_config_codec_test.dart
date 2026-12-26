import 'package:flutter_test/flutter_test.dart';
import 'package:ryvo/core/switch_config_codec.dart';

void main() {
  group('SwitchConfigCodec', () {
    test('parses and encodes 8 switch names stripping pipes and defaults', () {
      final parsed = SwitchConfigCodec.parseNames('Desk|Ceiling Fan||Lamp|A|B|C|D');
      expect(parsed, <String>[
        'Desk',
        'Ceiling Fan',
        'Spare 3',
        'Lamp',
        'A',
        'B',
        'C',
        'D',
      ]);
      expect(
        SwitchConfigCodec.encodeNames(<String>['Light|1', '  ', 'X']),
        'Light 1|Fan|X|Spare 4|Spare 5|Spare 6|Spare 7|Spare 8',
      );
    });

    test('enforces ESPHome 200-byte UTF-8 limit for Bengali/Hindi names', () {
      final asciiOk = List<String>.filled(8, 'Lamp 1234567890');
      expect(
        SwitchConfigCodec.validateNamesByteLength(
          SwitchConfigCodec.encodeNames(asciiOk),
        ),
        isNull,
      );

      // Each Bengali character takes 3 UTF-8 bytes: 8 * 10 * 3 + 7 pipes = 247 bytes > 200.
      final bengaliTooLong = List<String>.filled(8, 'আলোকিতবাতি');
      final encoded = SwitchConfigCodec.encodeNames(bengaliTooLong);
      expect(SwitchConfigCodec.utf8ByteLength(encoded), greaterThan(200));
      expect(SwitchConfigCodec.validateNamesByteLength(encoded), isNotNull);
    });

    test('converts Hidden Switches bitmask both ways', () {
      final hidden = SwitchConfigCodec.maskToHidden(0xF0);
      expect(hidden, <bool>[false, false, false, false, true, true, true, true]);
      expect(SwitchConfigCodec.hiddenToMask(hidden), 0xF0);
      expect(SwitchConfigCodec.hiddenToMask(SwitchConfigCodec.maskToHidden(5)), 5);
    });
  });
}
