import 'dart:convert';

import 'package:ryvo/data/ryvo_prefs.dart';

class JuneMemoryEntry {
  const JuneMemoryEntry({required this.text, required this.atMs});

  final String text;
  final int atMs;

  Map<String, dynamic> toJson() => <String, dynamic>{'text': text, 'at': atMs};
}

class MemoryOpResult {
  const MemoryOpResult({
    required this.ok,
    this.reason = '',
    this.text = '',
    this.error = '',
    this.list = const <JuneMemoryEntry>[],
  });

  final bool ok;
  final String reason; // empty | secret | full | missing | error
  final String text;
  final String error;
  final List<JuneMemoryEntry> list;
}

/// Pure-Dart port of `firmware/web/src/ryvo_memory.js`.
/// Refuses credential-like text across English, Hindi, and Bengali while
/// allowing plain phrases like "my keys are in the drawer" or "pass the salt".
class JuneMemoryStore {
  JuneMemoryStore(this._prefs, {int Function()? nowMs})
    : _nowMs = nowMs ?? (() => DateTime.now().millisecondsSinceEpoch);

  static const int maxMemories = 50;
  static const int maxChars = 300;

  static final RegExp secretRx = RegExp(
    <String>[
      r'\bpass\s*words?\b',
      r'\bpass\s*codes?\b',
      r'\bpass\s*phrases?\b',
      r'\bpasswd\b',
      r'\bpwd\b',
      r'\bpw\b',
      r'\bpass\b[^.!?]{0,30}\d{3,}',
      r'\bpasscode\b',
      r'\bpassphrase\b',
      r'\bcredential\w*\b',
      r'\bapi[\s-]?key\b',
      r'\bsecret\s+key\b',
      r'\bprivate\s+key\b',
      r'\bssh[\s-]?key\b',
      r'\bpgp[\s-]?key\b',
      r'\baccess[\s-]?key\b',
      r'\bencryption[\s-]?key\b',
      r'\btoken\b',
      r'\botp\b',
      r'\bpin\s*(?:code|number|no)?\b',
      r'\bauth\s*key\b',
      r'\bbearer\b',
      r'-----begin',
      r'\bsk-[a-z0-9]{16,}\b',
      r'\bghp_[a-z0-9]{20,}\b',
      r'\baka[a-z0-9]{16,}\b',
      // Bengali / Hindi
      '\u09aa\u09be\u09b8\u0993\u09df\u09be\u09b0\u09cd\u09a1',
      '\u09aa\u09be\u09b8\u0993\u09af\u09bc\u09be\u09b0\u09a1',
      '\u09aa\u09be\u09b8\u0993\u09af\u09bc\u09be\u09b0\u09cd\u09a1',
      '\u09aa\u09be\u0989\u09df\u09be\u09b0\u09a1',
      '\u09aa\u09be\u09b6\u0993\u09df\u09be\u09b0\u09a1',
      '\u092a\u093e\u0938\u0935\u0930\u094d\u0921',
      '\u0917\u0941\u092a\u094d\u0924\u0915\u0941\u0902\u091c\u0940',
      '\u0917\u0941\u092a\u094d\u0924\u0915\u0941\u0902\u091c\u093c\u0940',
      '\u0915\u0941\u0902\u091c\u0940\\s*(?:\u0939\u0948|\u0939\u0948\u0902)?\\s*(?:\u092a\u093e\u0938\u0935\u0930\u094d\u0921|\u0917\u0941\u092a\u094d\u0924)',
      '\u09aa\u09bf\u09a8\\s*(?:\u0995\u09cb\u09a1|\u09a8\u09ae\u09cd\u09ac\u09b0|\u09a8\u09ae\u09cd\u09ac\u09b0\u09c7\u09b0)',
      '\u092a\u093f\u0928\\s*(?:\u0915\u094b\u0921|\u0928\u0902\u092c\u0930)',
    ].join('|'),
    caseSensitive: false,
    unicode: true,
  );

  final RyvoPrefs _prefs;
  final int Function() _nowMs;

  static bool isSecretText(String? raw) {
    final s = raw ?? '';
    if (s.trim().isEmpty) return false;
    return secretRx.hasMatch(s);
  }

  static String cleanText(String? raw) {
    final cleaned = (raw ?? '')
        .replaceAll(RegExp(r'[\u0000-\u001F\u007F]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    return cleaned.length <= maxChars ? cleaned : cleaned.substring(0, maxChars);
  }

  List<JuneMemoryEntry> load() {
    final raw = _prefs.getJuneMemoriesJson();
    if (raw == null || raw.isEmpty) return const <JuneMemoryEntry>[];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const <JuneMemoryEntry>[];
      final out = <JuneMemoryEntry>[];
      for (final item in decoded) {
        if (item is! Map) continue;
        final text = cleanText(item['text'] as String?);
        if (text.isEmpty) continue;
        final at = item['at'] is num ? (item['at'] as num).round() : 0;
        out.add(JuneMemoryEntry(text: text, atMs: at));
      }
      if (out.length > maxMemories) {
        return out.sublist(out.length - maxMemories);
      }
      return out;
    } catch (_) {
      return const <JuneMemoryEntry>[];
    }
  }

  Future<void> _persist(List<JuneMemoryEntry> list) async {
    final trimmed = list.length > maxMemories
        ? list.sublist(list.length - maxMemories)
        : list;
    await _prefs.setJuneMemoriesJson(
      jsonEncode(trimmed.map((e) => e.toJson()).toList()),
    );
  }

  Future<MemoryOpResult> add(String? raw) async {
    final text = cleanText(raw);
    if (text.isEmpty) return const MemoryOpResult(ok: false, reason: 'empty');
    if (isSecretText(text)) {
      return const MemoryOpResult(ok: false, reason: 'secret');
    }
    final list = List<JuneMemoryEntry>.of(load());
    if (list.length >= maxMemories) {
      return const MemoryOpResult(ok: false, reason: 'full');
    }
    list.add(JuneMemoryEntry(text: text, atMs: _nowMs()));
    await _persist(list);
    return MemoryOpResult(ok: true, text: text, list: list);
  }

  Future<MemoryOpResult> removeAt(int index) async {
    final list = List<JuneMemoryEntry>.of(load());
    if (index < 0 || index >= list.length) {
      return const MemoryOpResult(ok: false, reason: 'missing');
    }
    final removed = list.removeAt(index);
    await _persist(list);
    return MemoryOpResult(ok: true, text: removed.text, list: list);
  }

  Future<MemoryOpResult> removeLast() async {
    final list = load();
    if (list.isEmpty) {
      return const MemoryOpResult(ok: false, reason: 'missing');
    }
    return removeAt(list.length - 1);
  }

  Future<MemoryOpResult> editAt(int index, String? raw) async {
    final text = cleanText(raw);
    if (text.isEmpty) return const MemoryOpResult(ok: false, reason: 'empty');
    if (isSecretText(text)) {
      return const MemoryOpResult(ok: false, reason: 'secret');
    }
    final list = List<JuneMemoryEntry>.of(load());
    if (index < 0 || index >= list.length) {
      return const MemoryOpResult(ok: false, reason: 'missing');
    }
    list[index] = JuneMemoryEntry(text: text, atMs: _nowMs());
    await _persist(list);
    return MemoryOpResult(ok: true, text: text, list: list);
  }

  Future<void> clear() => _prefs.setJuneMemoriesJson(null);
}
