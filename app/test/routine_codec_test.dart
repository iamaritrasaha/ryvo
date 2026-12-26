import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ryvo/core/routine_codec.dart';

void main() {
  group('ActiveTimer.parseList', () {
    test('parses valid entries and drops malformed or expired entries', () {
      final list = ActiveTimer.parseList(
        '[{"ch":2,"act":0,"rem":595},{"ch":9,"act":1,"rem":10},'
        '{"ch":1,"act":1,"rem":0},{"ch":3,"act":2,"rem":50},{"bad":true}]',
      );
      expect(list, hasLength(1));
      expect(list.single.channel, 2);
      expect(list.single.action, 0);
      expect(list.single.remainingSeconds, 595);
      expect(ActiveTimer.parseList('not-json'), isEmpty);
    });
  });

  group('RoutineCodec', () {
    test('round-trips canonical Mon..Sun day mask matching routines.yaml', () {
      // Bit 0 = Mon -> "1000000"
      final monOnly = RoutineCodec.encode(
        name: 'morning',
        steps: const <RoutineStep>[
          RoutineStep.switchAction(channel: 1, turnOn: true),
          RoutineStep.wait(waitSeconds: 30), // exact seconds preserved
          RoutineStep.allOff(),
        ],
        time: '07:05',
        daysMask: 1 << 0,
      );
      expect(monOnly.error, isNull);
      expect(monOnly.encoded, 'morning|0705;1000000|1:1,w30,0:0');

      final decoded = RoutineCodec.decode(monOnly.encoded);
      expect(decoded, isNotNull);
      expect(decoded!.name, 'morning');
      expect(decoded.time, '07:05');
      expect(decoded.daysMask, 1 << 0);
      expect(decoded.steps[1].waitSeconds, 30);
      expect(decoded.steps[2].kind, RoutineStepKind.allOff);

      // Weekdays (bits 0..4) -> 1111100
      final wd = RoutineCodec.encode(
        name: 'work',
        steps: const <RoutineStep>[RoutineStep.switchAction(channel: 2, turnOn: true)],
        time: '09:00',
        daysMask: 0x1F,
      );
      expect(wd.encoded, 'work|0900;1111100|2:1');
      expect(RoutineCodec.decode(wd.encoded)!.daysMask, 0x1F);
    });

    test('strips unsafe characters from name and rejects invalid schedules/steps', () {
      final clean = RoutineCodec.encode(
        name: 'bad|name"here/\\now',
        steps: const <RoutineStep>[RoutineStep.allOff()],
      );
      expect(clean.encoded, 'bad name here now|-|0:0');

      expect(
        RoutineCodec.encode(
          name: 'x',
          steps: const <RoutineStep>[RoutineStep.allOff()],
          time: '22:00',
          daysMask: 0,
        ).encoded,
        isNull,
      );
      expect(
        RoutineCodec.encode(
          name: 'x',
          steps: const <RoutineStep>[RoutineStep.wait(waitSeconds: 0)],
        ).encoded,
        isNull,
      );
      expect(
        RoutineCodec.encode(
          name: 'x',
          steps: List<RoutineStep>.filled(17, const RoutineStep.allOff()),
        ).encoded,
        isNull,
      );
    });

    test('keeps encoded routines within 255-byte UTF-8 cap and rejects all-on wire tokens', () {
      final maxBn = RoutineCodec.encode(
        name: 'রাতের ঘুমের সময় বাতি বন্ধ',
        steps: List<RoutineStep>.filled(
          16,
          const RoutineStep.wait(waitSeconds: 86400),
        ),
        time: '23:59',
        daysMask: 0x7F,
      );
      expect(maxBn.encoded, isNotNull);
      expect(utf8.encode(maxBn.encoded!).length, lessThanOrEqualTo(255));

      expect(RoutineCodec.decode('bad|-|0:1'), isNull);
      expect(RoutineCodec.decode('bad|-|9:1'), isNull);
      expect(RoutineCodec.decode('bad|-|all:1'), isNull);
    });

    test('formatDuration matches web UI style', () {
      expect(formatDuration(45), '45s');
      expect(formatDuration(582), '9m 42s');
      expect(formatDuration(3665), '1h 1m 5s');
    });
  });
}
