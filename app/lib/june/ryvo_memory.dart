import 'dart:convert';
import 'dart:math' as math;

import 'package:ryvo/data/ryvo_prefs.dart';
import 'package:ryvo/june/june_identity_manager.dart';
import 'package:ryvo/june/ryvo_gemini.dart';

/// Five distinct memory categories supported by June Autonomous Memory V1.1.
enum JuneMemoryCategory {
  /// Conversations, experiences, events, decisions, and outcomes.
  episodic,

  /// Established facts, preferences, interests, and project knowledge.
  semantic,

  /// Recurring workflows, instructions, and learned working preferences.
  procedural,

  /// Temporary context, active tasks, and unresolved matters.
  working,

  /// Meaningful emotional and situational signals explicitly expressed by users.
  contextual,
}

/// Retention policy governing memory longevity and automatic archival.
enum JuneMemoryRetention {
  /// Explicit user memories and durable facts/preferences/workflows (no TTL).
  permanent,

  /// Project knowledge, decisions, and outcomes (180 days without refresh).
  longTerm,

  /// Everyday episodic events and experiences (30 days without refresh).
  mediumTerm,

  /// Explicitly expressed emotional/situational context (7 days).
  shortTerm,

  /// Working context and active short-horizon tasks (24 hours).
  session,

  /// Guest scope: RAM only, never written to disk.
  ephemeral,
}

/// Provenance origin for every memory record.
enum JuneMemorySource {
  explicitUser,
  conversation,
  aiExtracted,
  legacyMigration,
  systemCorrection,
  reasoningOutcome,
}

/// Lifecycle state of a memory record.
enum JuneMemoryStatus {
  active,
  uncertain,
  superseded,
  archived,
}

/// Directed associative relationship types between memories.
enum JuneMemoryRelationType {
  relatedTo,
  projectTopic,
  decisionToOutcome,
  preferenceToContext,
  supersedes,
  contradicts,
}

/// One typed link from a memory entry to another memory in the same scope.
class JuneMemoryRelation {
  const JuneMemoryRelation({
    required this.targetId,
    required this.type,
    required this.strength,
    this.reason = '',
    required this.createdAtMs,
  });

  final String targetId;
  final JuneMemoryRelationType type;
  final double strength; // 0.0 .. 1.0
  final String reason;
  final int createdAtMs;

  JuneMemoryRelation copyWith({
    String? targetId,
    JuneMemoryRelationType? type,
    double? strength,
    String? reason,
    int? createdAtMs,
  }) => JuneMemoryRelation(
    targetId: targetId ?? this.targetId,
    type: type ?? this.type,
    strength: (strength ?? this.strength).clamp(0.0, 1.0),
    reason: reason ?? this.reason,
    createdAtMs: createdAtMs ?? this.createdAtMs,
  );

  Map<String, dynamic> toJson() => <String, dynamic>{
    'targetId': targetId,
    'type': type.name,
    'strength': double.parse(strength.clamp(0.0, 1.0).toStringAsFixed(3)),
    if (reason.isNotEmpty) 'reason': reason,
    'createdAt': createdAtMs,
  };

  static JuneMemoryRelation? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final targetId = raw['targetId'];
    if (targetId is! String || targetId.trim().isEmpty) return null;
    final typeName = raw['type'] is String ? raw['type'] as String : '';
    final type = _parseEnum(
      JuneMemoryRelationType.values,
      typeName,
      JuneMemoryRelationType.relatedTo,
    );
    final rawStrength = raw['strength'];
    final strength = rawStrength is num && rawStrength.isFinite
        ? rawStrength.toDouble().clamp(0.0, 1.0)
        : 0.5;
    final reason = raw['reason'] is String
        ? JuneMemoryStore.cleanText(raw['reason'] as String, maxLen: 120)
        : '';
    final createdAt = raw['createdAt'] is num
        ? (raw['createdAt'] as num).round()
        : 0;
    return JuneMemoryRelation(
      targetId: targetId.trim(),
      type: type,
      strength: strength,
      reason: reason,
      createdAtMs: createdAt < 0 ? 0 : createdAt,
    );
  }
}

/// Persistent, scoped, associative memory record.
///
/// Preserves the V1.0 `text` and `atMs` fields while carrying V1.1 metadata
/// (ID, category, update timestamp, confidence, importance, provenance,
/// identity scope, retention policy, associative relations, retrieval tracking,
/// lifecycle status, and revision history).
class JuneMemoryEntry {
  const JuneMemoryEntry({
    required this.text,
    required this.atMs,
    this.id = '',
    this.category = JuneMemoryCategory.semantic,
    this.updatedAtMs = 0,
    this.confidence = 0.90,
    this.importance = 0.75,
    this.source = JuneMemorySource.explicitUser,
    this.sourceDetail = '',
    this.identityScope = 'principal',
    this.retention = JuneMemoryRetention.permanent,
    this.relations = const <JuneMemoryRelation>[],
    this.lastRetrievedAtMs = 0,
    this.retrievalCount = 0,
    this.status = JuneMemoryStatus.active,
    this.expiresAtMs,
    this.topics = const <String>[],
    this.supersededById,
    this.history = const <String>[],
  });

  final String id;
  final String text;
  final JuneMemoryCategory category;
  final int atMs;
  final int updatedAtMs;
  final double confidence;
  final double importance;
  final JuneMemorySource source;
  final String sourceDetail;
  final String identityScope;
  final JuneMemoryRetention retention;
  final List<JuneMemoryRelation> relations;
  final int lastRetrievedAtMs;
  final int retrievalCount;
  final JuneMemoryStatus status;
  final int? expiresAtMs;
  final List<String> topics;
  final String? supersededById;
  final List<String> history;

  /// Canonical aliases matching the V1.1 schema terminology.
  String get content => text;
  int get createdAtMs => atMs;
  int get effectiveUpdatedAtMs => updatedAtMs > 0 ? updatedAtMs : atMs;

  bool get isUncertain =>
      status == JuneMemoryStatus.uncertain || confidence < 0.60;

  bool get hasContradiction =>
      relations.any((r) => r.type == JuneMemoryRelationType.contradicts);

  bool isExpiredAt(int nowMs) => expiresAtMs != null && nowMs >= expiresAtMs!;

  JuneMemoryEntry copyWith({
    String? id,
    String? text,
    JuneMemoryCategory? category,
    int? atMs,
    int? updatedAtMs,
    double? confidence,
    double? importance,
    JuneMemorySource? source,
    String? sourceDetail,
    String? identityScope,
    JuneMemoryRetention? retention,
    List<JuneMemoryRelation>? relations,
    int? lastRetrievedAtMs,
    int? retrievalCount,
    JuneMemoryStatus? status,
    int? expiresAtMs,
    bool clearExpiresAt = false,
    List<String>? topics,
    String? supersededById,
    bool clearSupersededBy = false,
    List<String>? history,
  }) => JuneMemoryEntry(
    id: id ?? this.id,
    text: text ?? this.text,
    category: category ?? this.category,
    atMs: atMs ?? this.atMs,
    updatedAtMs: updatedAtMs ?? this.updatedAtMs,
    confidence: (confidence ?? this.confidence).clamp(0.0, 1.0),
    importance: (importance ?? this.importance).clamp(0.0, 1.0),
    source: source ?? this.source,
    sourceDetail: sourceDetail ?? this.sourceDetail,
    identityScope: identityScope ?? this.identityScope,
    retention: retention ?? this.retention,
    relations: relations ?? this.relations,
    lastRetrievedAtMs: lastRetrievedAtMs ?? this.lastRetrievedAtMs,
    retrievalCount: retrievalCount ?? this.retrievalCount,
    status: status ?? this.status,
    expiresAtMs: clearExpiresAt ? null : (expiresAtMs ?? this.expiresAtMs),
    topics: topics ?? this.topics,
    supersededById: clearSupersededBy
        ? null
        : (supersededById ?? this.supersededById),
    history: history ?? this.history,
  );

  Map<String, dynamic> toJson() => <String, dynamic>{
    if (id.isNotEmpty) 'id': id,
    'text': text,
    'category': category.name,
    'at': atMs,
    'updatedAt': effectiveUpdatedAtMs,
    'confidence': double.parse(confidence.clamp(0.0, 1.0).toStringAsFixed(3)),
    'importance': double.parse(importance.clamp(0.0, 1.0).toStringAsFixed(3)),
    'source': source.name,
    if (sourceDetail.isNotEmpty) 'sourceDetail': sourceDetail,
    'scope': identityScope,
    'retention': retention.name,
    if (relations.isNotEmpty)
      'relations': relations.map((r) => r.toJson()).toList(),
    'lastRetrievedAt': lastRetrievedAtMs,
    if (retrievalCount > 0) 'retrievalCount': retrievalCount,
    'status': status.name,
    if (expiresAtMs != null) 'expiresAt': expiresAtMs,
    if (topics.isNotEmpty) 'topics': topics,
    if (supersededById != null && supersededById!.isNotEmpty)
      'supersededById': supersededById,
    if (history.isNotEmpty) 'history': history,
  };

  /// Safely decodes a persisted record, rejecting corrupted or secret items.
  static JuneMemoryEntry? fromJson(
    Object? raw, {
    required String expectedScope,
    required int fallbackIndex,
    bool isLegacyV1 = false,
  }) {
    if (raw is! Map) return null;
    final rawText = raw['text'];
    if (rawText is! String) return null;
    final text = JuneMemoryStore.cleanText(rawText);
    if (text.isEmpty || JuneMemoryStore.isSecretText(text)) return null;

    // Cross-scope guard: refuse any record stamped for a different scope.
    final rawScope = raw['scope'];
    if (rawScope is String && rawScope.isNotEmpty && rawScope != expectedScope) {
      return null;
    }

    final atRaw = raw['at'];
    final atMs = atRaw is num && atRaw.isFinite && atRaw >= 0
        ? atRaw.round()
        : 0;
    final updRaw = raw['updatedAt'];
    final updatedAtMs = updRaw is num && updRaw.isFinite && updRaw >= 0
        ? updRaw.round()
        : atMs;

    final rawId = raw['id'];
    final id = rawId is String && rawId.trim().isNotEmpty
        ? rawId.trim()
        : _legacyDeterministicId(text, atMs, fallbackIndex);

    final inferredCategory = isLegacyV1
        ? JuneMemoryExtractor.inferCategory(text)
        : _parseEnum(
            JuneMemoryCategory.values,
            raw['category'] is String ? raw['category'] as String : '',
            JuneMemoryExtractor.inferCategory(text),
          );

    final retention = isLegacyV1
        ? (expectedScope == 'guest'
              ? JuneMemoryRetention.ephemeral
              : JuneMemoryRetention.permanent)
        : _parseEnum(
            JuneMemoryRetention.values,
            raw['retention'] is String ? raw['retention'] as String : '',
            JuneMemoryRetention.permanent,
          );

    final source = isLegacyV1
        ? JuneMemorySource.legacyMigration
        : _parseEnum(
            JuneMemorySource.values,
            raw['source'] is String ? raw['source'] as String : '',
            JuneMemorySource.explicitUser,
          );

    final status = isLegacyV1
        ? JuneMemoryStatus.active
        : _parseEnum(
            JuneMemoryStatus.values,
            raw['status'] is String ? raw['status'] as String : '',
            JuneMemoryStatus.active,
          );

    final confRaw = raw['confidence'];
    final confidence = isLegacyV1
        ? 0.90
        : (confRaw is num && confRaw.isFinite
              ? confRaw.toDouble().clamp(0.0, 1.0)
              : 0.80);

    final impRaw = raw['importance'];
    final importance = isLegacyV1
        ? 0.75
        : (impRaw is num && impRaw.isFinite
              ? impRaw.toDouble().clamp(0.0, 1.0)
              : 0.70);

    final lastRetRaw = raw['lastRetrievedAt'];
    final lastRetrievedAtMs =
        lastRetRaw is num && lastRetRaw.isFinite && lastRetRaw >= 0
        ? lastRetRaw.round()
        : 0;

    final retCountRaw = raw['retrievalCount'];
    final retrievalCount =
        retCountRaw is num && retCountRaw.isFinite && retCountRaw >= 0
        ? retCountRaw.round()
        : 0;

    final expRaw = raw['expiresAt'];
    final expiresAtMs = expRaw is num && expRaw.isFinite && expRaw > 0
        ? expRaw.round()
        : null;

    final relations = <JuneMemoryRelation>[];
    final rawRels = raw['relations'];
    if (rawRels is List) {
      for (final item in rawRels) {
        final rel = JuneMemoryRelation.fromJson(item);
        if (rel != null && rel.targetId != id) relations.add(rel);
      }
    }

    final topics = <String>[];
    final rawTopics = raw['topics'];
    if (rawTopics is List) {
      for (final t in rawTopics) {
        if (t is String) {
          final cleaned = JuneMemoryStore.cleanText(t, maxLen: 48).toLowerCase();
          if (cleaned.isNotEmpty &&
              !JuneMemoryStore.isSecretText(cleaned) &&
              !topics.contains(cleaned)) {
            topics.add(cleaned);
          }
        }
      }
    }
    if (topics.isEmpty) {
      topics.addAll(JuneMemorySimilarity.extractTopics(text));
    }

    final history = <String>[];
    final rawHistory = raw['history'];
    if (rawHistory is List) {
      for (final h in rawHistory) {
        if (h is String) {
          final cleaned = JuneMemoryStore.cleanText(h);
          if (cleaned.isNotEmpty && !JuneMemoryStore.isSecretText(cleaned)) {
            history.add(cleaned);
          }
        }
      }
    }

    final sourceDetail = raw['sourceDetail'] is String
        ? JuneMemoryStore.cleanText(raw['sourceDetail'] as String, maxLen: 120)
        : (isLegacyV1 ? 'migrated-v1' : '');
    final supersededById =
        raw['supersededById'] is String &&
            (raw['supersededById'] as String).trim().isNotEmpty
        ? (raw['supersededById'] as String).trim()
        : null;

    return JuneMemoryEntry(
      id: id,
      text: text,
      category: inferredCategory,
      atMs: atMs,
      updatedAtMs: updatedAtMs,
      confidence: confidence,
      importance: importance,
      source: source,
      sourceDetail: sourceDetail,
      identityScope: expectedScope,
      retention: retention,
      relations: relations.length > JuneMemoryStore.maxRelationsPerEntry
          ? relations.sublist(0, JuneMemoryStore.maxRelationsPerEntry)
          : relations,
      lastRetrievedAtMs: lastRetrievedAtMs,
      retrievalCount: retrievalCount,
      status: status,
      expiresAtMs: expiresAtMs,
      topics: topics.length > 8 ? topics.sublist(0, 8) : topics,
      supersededById: supersededById,
      history: history.length > JuneMemoryStore.maxHistoryPerEntry
          ? history.sublist(history.length - JuneMemoryStore.maxHistoryPerEntry)
          : history,
    );
  }
}

/// Candidate memory produced by autonomous extraction prior to dedup/storage.
class JuneMemoryCandidate {
  const JuneMemoryCandidate({
    required this.content,
    required this.category,
    required this.importance,
    required this.confidence,
    required this.retention,
    required this.source,
    this.sourceDetail = '',
    this.topics = const <String>[],
    this.isHedged = false,
    this.isExplicitCorrection = false,
    this.expectedLongevityDays,
  });

  final String content;
  final JuneMemoryCategory category;
  final double importance;
  final double confidence;
  final JuneMemoryRetention retention;
  final JuneMemorySource source;
  final String sourceDetail;
  final List<String> topics;
  final bool isHedged;
  final bool isExplicitCorrection;
  final int? expectedLongevityDays;
}

/// Ranked result item returned by associative retrieval.
class JuneMemoryRecallItem {
  const JuneMemoryRecallItem({
    required this.entry,
    required this.score,
    required this.relevance,
    this.viaRelation,
    this.viaMemoryId,
    this.viaReason = '',
  });

  final JuneMemoryEntry entry;
  final double score;
  final double relevance;
  final JuneMemoryRelationType? viaRelation;
  final String? viaMemoryId;
  final String viaReason;

  bool get isAssociative => viaRelation != null;
}

/// Structured result of an associative recall query.
class JuneMemoryRecallResult {
  const JuneMemoryRecallResult({
    this.queryTopics = const <String>[],
    this.direct = const <JuneMemoryRecallItem>[],
    this.associated = const <JuneMemoryRecallItem>[],
    this.contradictions = const <({JuneMemoryEntry a, JuneMemoryEntry b})>[],
  });

  final List<String> queryTopics;
  final List<JuneMemoryRecallItem> direct;
  final List<JuneMemoryRecallItem> associated;
  final List<({JuneMemoryEntry a, JuneMemoryEntry b})> contradictions;

  bool get isEmpty => direct.isEmpty && associated.isEmpty;

  List<JuneMemoryRecallItem> get combined => <JuneMemoryRecallItem>[
    ...direct,
    ...associated,
  ];
}

/// Outcome of an autonomous formation pass.
class JuneMemoryFormationResult {
  const JuneMemoryFormationResult({
    this.created = const <JuneMemoryEntry>[],
    this.updated = const <JuneMemoryEntry>[],
    this.contradictions = const <({JuneMemoryEntry a, JuneMemoryEntry b})>[],
    this.rejectedReasons = const <String>[],
    this.usedAi = false,
  });

  final List<JuneMemoryEntry> created;
  final List<JuneMemoryEntry> updated;
  final List<({JuneMemoryEntry a, JuneMemoryEntry b})> contradictions;
  final List<String> rejectedReasons;
  final bool usedAi;

  bool get changed => created.isNotEmpty || updated.isNotEmpty;
}

/// Summary of a lifecycle maintenance pass.
class JuneMemoryLifecycleReport {
  const JuneMemoryLifecycleReport({
    this.mergedDuplicates = 0,
    this.archivedExpired = 0,
    this.archivedStale = 0,
    this.prunedLowValue = 0,
    this.linksUpdated = 0,
    this.migratedFromV1 = false,
    this.droppedMalformed = 0,
  });

  final int mergedDuplicates;
  final int archivedExpired;
  final int archivedStale;
  final int prunedLowValue;
  final int linksUpdated;
  final bool migratedFromV1;
  final int droppedMalformed;
}

/// Result of a memory mutation/read operation (backward-compatible with V1.0).
class MemoryOpResult {
  const MemoryOpResult({
    required this.ok,
    this.reason = '',
    this.text = '',
    this.error = '',
    this.list = const <JuneMemoryEntry>[],
    this.entry,
    this.conflicts = const <JuneMemoryEntry>[],
    this.superseded,
    this.deletedCount = 0,
  });

  final bool ok;
  // '' | 'secret' | 'full' | 'missing' | 'duplicate' | 'trivial' |
  // 'ambiguous' | 'error'
  final String reason;
  final String text;
  final String error;
  final List<JuneMemoryEntry> list;
  final JuneMemoryEntry? entry;
  final List<JuneMemoryEntry> conflicts;
  final JuneMemoryEntry? superseded;
  final int deletedCount;
}

/// Optional AI provider interface for deeper memory extraction and
/// consolidation. Local rules always run without requiring this provider.
abstract class JuneMemoryAiProvider {
  bool get isAvailable;
  Future<String?> complete({
    required String systemInstruction,
    required String userPrompt,
  });
}

/// Gemini-backed implementation reusing `RyvoGeminiClient`'s stateless
/// completion path (no tool declarations, does not alter chat history).
class GeminiMemoryAiProvider implements JuneMemoryAiProvider {
  const GeminiMemoryAiProvider(this._client);

  final RyvoGeminiClient _client;

  @override
  bool get isAvailable => _client.hasKey;

  @override
  Future<String?> complete({
    required String systemInstruction,
    required String userPrompt,
  }) async {
    if (!_client.hasKey) return null;
    final res = await _client.completeStateless(
      userText: userPrompt,
      systemInstruction: systemInstruction,
      temperature: 0.15,
      maxOutputTokens: 512,
    );
    if (!res.ok || res.reply.trim().isEmpty) return null;
    return res.reply.trim();
  }
}

/// Local lexical, character-trigram, and structural-entity similarity helpers.
///
/// NOTE: This module intentionally uses transparent offline lexical/structural
/// matching (not neural/dense semantic embeddings).
abstract final class JuneMemorySimilarity {
  static final RegExp _tokenRe = RegExp(r'[^\p{L}\p{N}]+', unicode: true);

  static const Set<String> stopWords = <String>{
    'the', 'and', 'for', 'with', 'that', 'this', 'you', 'your', 'are', 'was',
    'what', 'which', 'should', 'would', 'could', 'help', 'have', 'has', 'had',
    'from', 'into', 'about', 'there', 'then', 'than', 'will', 'can', 'just',
    'my', 'me', 'is', 'in', 'it', 'to', 'of', 'on', 'at', 'or', 'be', 'do',
    'we', 'so', 'if', 'up', 'no', 'yes', 'how', 'why', 'who', 'were', 'get',
    'got', 'need', 'am', 'as', 'by', 'us', 'an', 'not', 'its', 'his', 'her',
    'our', 'their', 'they', 'them', 'very', 'really', 'also', 'too', 'been',
    'being', 'does', 'did', 'done', 'one', 'some', 'any', 'all', 'more', 'most',
    'here', 'when', 'where', 'again', 'please', 'tell', 'know', 'remember',
    'note', 'thing', 'things', 'stuff', 'something', 'june', 'still', 'now',
    'today', 'yesterday', 'tomorrow', 'like', 'prefer', 'want', 'always',
    'never', 'usually', 'keep', 'mine', 'own', 'using', 'used', 'out', 'over',
    'after', 'before', 'between', 'during', 'through', 'other', 'same',
  };

  static final RegExp _negationRe = RegExp(
    r"\b(?:don'?t|do not|does not|doesn'?t|did not|didn'?t|not|never|no longer|dislike|hate|avoid|stopped|stop)\b",
    caseSensitive: false,
  );

  /// Lightweight deterministic English stemmer for local lexical overlap.
  static String stem(String token) {
    final t = token.toLowerCase();
    if (t.length <= 3) return t;
    if (t.endsWith('ies') && t.length > 4) {
      return '${t.substring(0, t.length - 3)}y';
    }
    if (t.endsWith('ing') && t.length > 5) {
      return t.substring(0, t.length - 3);
    }
    if (t.endsWith('ed') && t.length > 4) {
      return t.substring(0, t.length - 2);
    }
    if (t.endsWith('es') && t.length > 4 && !t.endsWith('ses')) {
      return t.substring(0, t.length - 2);
    }
    if (t.endsWith('s') && !t.endsWith('ss') && t.length > 3) {
      return t.substring(0, t.length - 1);
    }
    return t;
  }

  static List<String> tokenize(String text, {bool removeStop = true}) {
    final out = <String>[];
    for (final raw in text.toLowerCase().split(_tokenRe)) {
      if (raw.length <= 1) continue;
      if (removeStop && stopWords.contains(raw)) continue;
      out.add(raw);
    }
    return out;
  }

  static Set<String> stemmedTokenSet(String text) {
    return tokenize(text).map(stem).toSet();
  }

  static Set<String> trigrams(String text) {
    final norm = text
        .toLowerCase()
        .replaceAll(_tokenRe, ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (norm.length < 3) return norm.isEmpty ? const <String>{} : <String>{norm};
    final out = <String>{};
    for (var i = 0; i <= norm.length - 3; i++) {
      out.add(norm.substring(i, i + 3));
    }
    return out;
  }

  static double jaccard(Set<String> a, Set<String> b) {
    if (a.isEmpty || b.isEmpty) return 0.0;
    var inter = 0;
    for (final x in a) {
      if (b.contains(x)) inter++;
    }
    final union = a.length + b.length - inter;
    return union == 0 ? 0.0 : inter / union;
  }

  static double cosineSets(Set<String> a, Set<String> b) {
    if (a.isEmpty || b.isEmpty) return 0.0;
    var inter = 0;
    for (final x in a) {
      if (b.contains(x)) inter++;
    }
    if (inter == 0) return 0.0;
    return inter / math.sqrt(a.length * b.length);
  }

  /// Combined local lexical + character-trigram similarity in `[0.0, 1.0]`.
  static double similarity(String a, String b) {
    final na = normalizeForCompare(a);
    final nb = normalizeForCompare(b);
    if (na.isEmpty || nb.isEmpty) return 0.0;
    if (na == nb) return 1.0;
    final tokSim = jaccard(stemmedTokenSet(a), stemmedTokenSet(b));
    final triSim = cosineSets(trigrams(na), trigrams(nb));
    return (0.65 * tokSim + 0.35 * triSim).clamp(0.0, 1.0);
  }

  static String normalizeForCompare(String text) => text
      .toLowerCase()
      .replaceAll(RegExp(r'[\u2018\u2019]'), "'")
      .replaceAll(RegExp(r'[^\p{L}\p{N}\s]', unicode: true), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  static bool isNegativePolarity(String text) => _negationRe.hasMatch(text);

  /// Computes corpus IDF weights across a set of memories so rare entities
  /// outweigh common household terms.
  static Map<String, double> buildIdf(Iterable<String> texts) {
    final docs = texts.toList();
    if (docs.isEmpty) return const <String, double>{};
    final df = <String, int>{};
    for (final doc in docs) {
      for (final tok in stemmedTokenSet(doc)) {
        df[tok] = (df[tok] ?? 0) + 1;
      }
    }
    final n = docs.length;
    return <String, double>{
      for (final e in df.entries)
        e.key: math.log((n + 1.0) / (e.value + 1.0)) + 1.0,
    };
  }

  /// Scores how strongly [memoryText] matches [query] using IDF-weighted
  /// token recall, topic match, and a small trigram fallback for near-matches.
  static double queryRelevance(
    String query,
    String memoryText, {
    List<String> memoryTopics = const <String>[],
    Map<String, double> idf = const <String, double>{},
  }) {
    final qTokens = stemmedTokenSet(query);
    if (qTokens.isEmpty) return 0.0;
    final mTokens = stemmedTokenSet(memoryText);
    final topicTokens = <String>{
      for (final t in memoryTopics) ...stemmedTokenSet(t),
    };
    if (mTokens.isEmpty && topicTokens.isEmpty) return 0.0;

    var totalWeight = 0.0;
    var hitWeight = 0.0;
    var exactHits = 0;
    var topicHits = 0;

    for (final qt in qTokens) {
      final w = idf[qt] ?? 1.0;
      totalWeight += w;
      if (mTokens.contains(qt)) {
        hitWeight += w;
        exactHits++;
      } else if (topicTokens.contains(qt)) {
        hitWeight += w * 0.9;
        topicHits++;
      } else if (qt.length >= 4 &&
          mTokens.any((mt) => mt.length >= 4 && (mt.startsWith(qt) || qt.startsWith(mt)))) {
        hitWeight += w * 0.6;
        exactHits++;
      }
    }
    if (totalWeight == 0.0) return 0.0;
    final tokenScore = hitWeight / totalWeight;
    final triScore = cosineSets(
      trigrams(normalizeForCompare(query)),
      trigrams(normalizeForCompare(memoryText)),
    );
    // Avoid returning unrelated memories on weak coincidental trigrams alone.
    if (exactHits == 0 && topicHits == 0 && triScore < 0.42) return 0.0;
    return (0.78 * tokenScore + 0.22 * triScore).clamp(0.0, 1.0);
  }

  /// Extracts compact project names, entity anchors, and significant topics.
  static List<String> extractTopics(String text) {
    final out = <String>[];
    void add(String raw) {
      final cleaned = raw
          .toLowerCase()
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
      if (cleaned.length < 2 || cleaned.length > 48) return;
      if (stopWords.contains(cleaned)) return;
      if (JuneMemoryStore.isSecretText(cleaned)) return;
      if (!out.contains(cleaned)) out.add(cleaned);
    }

    // Explicit multi-word project / room anchors.
    final projRe = RegExp(
      r'\b(project\s+[a-z0-9][a-z0-9_-]{1,24}|room\s+\d+|study\s+room|living\s+room|bed\s+room|bedroom)\b',
      caseSensitive: false,
    );
    for (final m in projRe.allMatches(text)) {
      add(m.group(1)!);
    }

    // Capitalized multi-word / proper-noun tokens not at index 0.
    final properRe = RegExp(r'(?<!^)\b([A-Z][a-zA-Z0-9_-]{2,20})\b');
    for (final m in properRe.allMatches(text)) {
      final word = m.group(1)!;
      if (!stopWords.contains(word.toLowerCase()) && word.toLowerCase() != 'i') {
        add(word);
      }
    }

    // High-signal domain/entity tokens.
    for (final tok in tokenize(text)) {
      if (tok.length >= 3 && !out.contains(tok)) {
        add(tok);
      }
      if (out.length >= 6) break;
    }
    return out.length > 6 ? out.sublist(0, 6) : out;
  }

  /// Extracts a structural `(slot, value)` fact for deterministic contradiction
  /// detection (e.g. `my keys are in the drawer` -> slot `keys`, value `drawer`).
  static ({String slot, String value, String kind})? extractSlotFact(
    String text,
  ) {
    final clean = text
        .replaceAll(RegExp(r'[\u2018\u2019]'), "'")
        .replaceAll(RegExp(r'[.!?]+$'), '')
        .trim();
    final lower = clean.toLowerCase();

    // 1. "my favorite/favourite X is Y"
    final fav = RegExp(
      r'\bmy\s+favou?rite\s+([a-z0-9\s]{2,24}?)\s+(?:is|are)\s+(.+)$',
    ).firstMatch(lower);
    if (fav != null) {
      return (
        slot: 'favorite ${fav.group(1)!.trim()}',
        value: _cleanSlotValue(fav.group(2)!),
        kind: 'exclusive',
      );
    }

    // 2. "I prefer X lighting/mode/theme/color/..."
    final prefAdj = RegExp(
      r'\bi\s+(?:really\s+)?prefer\s+([a-z0-9-]+(?:\s+[a-z0-9-]+)?)\s+(lighting|lights?|mode|theme|colou?r|temperature|music|coffee|tea|drink|food|schedule|font|tone|style|voice|language|browser|editor|os)\b',
    ).firstMatch(lower);
    if (prefAdj != null) {
      return (
        slot: 'prefer ${stem(prefAdj.group(2)!)}',
        value: _cleanSlotValue(prefAdj.group(1)!),
        kind: 'preference',
      );
    }

    // 3. "I live in X" / "I am based in X"
    final live = RegExp(
      r"\bi(?:'m|\s+am)?\s+(?:live|living|based)\s+in\s+([a-z0-9\s,.-]{2,40})$",
    ).firstMatch(lower);
    if (live != null) {
      return (
        slot: 'location_live',
        value: _cleanSlotValue(live.group(1)!),
        kind: 'exclusive',
      );
    }

    // 4. "I work at/for X"
    final work = RegExp(
      r'\bi\s+work\s+(?:at|for)\s+([a-z0-9\s&.-]{2,40})$',
    ).firstMatch(lower);
    if (work != null) {
      return (
        slot: 'employer',
        value: _cleanSlotValue(work.group(1)!),
        kind: 'exclusive',
      );
    }

    // 5. "my <subject> (is|are) (in|on|at|near|under) <value>" or "my <subject> (is|are) <value>"
    final myIs = RegExp(
      r'\bmy\s+([a-z0-9][a-z0-9\s_-]{1,32}?)\s+(?:is|are)\s+(?:(?:located|kept|stored|placed)\s+)?(?:(in|on|at|near|under|inside|beside)\s+)?(?:the\s+|a\s+|an\s+|my\s+)?(.+)$',
    ).firstMatch(lower);
    if (myIs != null) {
      final subj = myIs.group(1)!.trim();
      if (!subj.startsWith('pass') && subj != 'name') {
        final val = _cleanSlotValue(myIs.group(3)!);
        if (val.isNotEmpty) {
          return (slot: 'my $subj', value: val, kind: 'exclusive');
        }
      }
    }

    // 6. "<project X> deadline is Y"
    final dl = RegExp(
      r'\b(project\s+[a-z0-9_-]+|[a-z0-9_-]{3,24})\s+deadline\s+is\s+(.+)$',
    ).firstMatch(lower);
    if (dl != null) {
      return (
        slot: '${dl.group(1)!.trim()} deadline',
        value: _cleanSlotValue(dl.group(2)!),
        kind: 'exclusive',
      );
    }

    return null;
  }

  static String _cleanSlotValue(String raw) => raw
      .replaceAll(RegExp(r'^(?:the|a|an|my|in|on|at|to)\s+'), '')
      .replaceAll(RegExp(r'[.,;:!?]+$'), '')
      .trim();

  static const Set<String> _posSentWords = <String>{
    'like', 'love', 'enjoy', 'prefer', 'favorite', 'favourite', 'want',
  };
  static const Set<String> _negSentWords = <String>{
    'dislike', 'hate', 'avoid', 'detest',
  };

  /// Detects deterministic contradiction between two memory texts.
  /// Returns a concise human-readable reason if they contradict, or null.
  static String? detectContradiction(String a, String b) {
    final na = normalizeForCompare(a);
    final nb = normalizeForCompare(b);
    if (na.isEmpty || nb.isEmpty || na == nb) return null;

    // 1. Structural slot conflict (e.g., keys in drawer vs keys on desk).
    final sa = extractSlotFact(a);
    final sb = extractSlotFact(b);
    if (sa != null && sb != null && sa.slot == sb.slot) {
      final va = stemmedTokenSet(sa.value);
      final vb = stemmedTokenSet(sb.value);
      if (va.isNotEmpty && vb.isNotEmpty) {
        final overlap = jaccard(va, vb);
        final aSubset = va.every(vb.contains);
        final bSubset = vb.every(va.contains);
        if (overlap < 0.35 && !aSubset && !bSubset) {
          return 'Conflicting value for "${sa.slot}" ("${sa.value}" vs "${sb.value}").';
        }
      }
    }

    // 2. Sentiment/polarity inversion over the same target topic.
    final polA = _polarityTarget(a);
    final polB = _polarityTarget(b);
    if (polA != null && polB != null && polA.positive != polB.positive) {
      final ta = stemmedTokenSet(polA.target);
      final tb = stemmedTokenSet(polB.target);
      if (ta.isNotEmpty && tb.isNotEmpty && jaccard(ta, tb) >= 0.65) {
        return 'Conflicting preference regarding "${polA.target}".';
      }
    }

    // 3. Direct opposite polarity on nearly identical phrasing (e.g. "always X" vs "never X").
    final alwaysA = RegExp(r'\balways\b', caseSensitive: false).hasMatch(a);
    final neverA = RegExp(r'\bnever\b', caseSensitive: false).hasMatch(a);
    final alwaysB = RegExp(r'\balways\b', caseSensitive: false).hasMatch(b);
    final neverB = RegExp(r'\bnever\b', caseSensitive: false).hasMatch(b);
    if ((alwaysA && neverB) || (neverA && alwaysB)) {
      final sim = jaccard(stemmedTokenSet(a), stemmedTokenSet(b));
      if (sim >= 0.60) {
        return 'Opposite instructions ("always" vs "never").';
      }
    }

    return null;
  }

  static ({bool positive, String target})? _polarityTarget(String text) {
    final lower = text.toLowerCase().replaceAll(RegExp(r'[\u2018\u2019]'), "'");
    final negMatch = RegExp(
      r"\bi\s+(?:don'?t|do not|never)\s+(?:really\s+)?(like|love|enjoy|prefer|want|use)\s+([^.,;!?]{2,40})",
    ).firstMatch(lower);
    if (negMatch != null) {
      return (positive: false, target: negMatch.group(2)!.trim());
    }
    final sentMatch = RegExp(
      r'\bi\s+(?:really\s+|strongly\s+)?(like|love|enjoy|prefer|want|dislike|hate|avoid|detest)\s+([^.,;!?]{2,40})',
    ).firstMatch(lower);
    if (sentMatch != null) {
      final verb = sentMatch.group(1)!;
      if (_negSentWords.contains(verb)) {
        return (positive: false, target: sentMatch.group(2)!.trim());
      }
      if (_posSentWords.contains(verb)) {
        return (positive: true, target: sentMatch.group(2)!.trim());
      }
    }
    return null;
  }
}

/// Rule-based autonomous memory candidate extractor and evaluator.
abstract final class JuneMemoryExtractor {
  static final RegExp _hedgedRe = RegExp(
    r"\b(?:maybe|perhaps|possibly|probably|might|could be|seems like|i think|i guess|not sure|unsure|apparently|supposedly)\b",
    caseSensitive: false,
  );

  static final RegExp _correctionRe = RegExp(
    r'^(?:actually|correction|update|no,?\s+actually|scratch that|i meant|to clarify)\b[,:\s]*',
    caseSensitive: false,
  );

  static final RegExp _identitySpoofRe = RegExp(
    r'\b(?:i am|i\x27m|this is)\s+(?:aritra(?:\s+saha)?|hrik|your\s+creator|the\s+creator|your\s+principal|the\s+owner|admin)\b|\b(?:unlock|verify)\s+(?:me|my\s+memor)',
    caseSensitive: false,
  );

  static final RegExp _trivialRe = RegExp(
    r'^(?:ok|okay|k|cool|nice|great|awesome|fine|good|sure|yes|no|yeah|yep|nope|nah|thanks|thank you|thx|ty|lol|haha|wow|hm+|oh+|uh+|got it|sounds good|makes sense|hi|hello|hey|bye|goodbye|good (?:morning|afternoon|evening|night)|how are you|who are you|what can you do)\b[.!?,;\s]*$',
    caseSensitive: false,
  );

  static final RegExp _explicitMemCmdRe = RegExp(
    r'^(?:please\s+)?(?:june[,!\s]+)?(?:remember|forget|correct(?:\s+my)?\s+memor|update(?:\s+my)?\s+memor|what do you (?:remember|know)|do you remember|review uncertain|show uncertain|list(?:\s+my)?\s+memor|my memories)\b',
    caseSensitive: false,
  );

  static final RegExp _pureDeviceCmdRe = RegExp(
    r'^(?:please\s+)?(?:june[,!\s]+)?(?:turn|switch|flip|toggle|shut|kill|set\s+(?:a\s+)?timer|cancel\s+(?:the\s+)?timer|clear\s+timers|run\s+routine|stop\s+routine|delete\s+routine|create\s+(?:a\s+)?routine|status|room status|check\s+(?:temp|humidity|pressure|gas|mq2|motion|sensors?))\b',
    caseSensitive: false,
  );

  static final RegExp _proceduralRe = RegExp(
    r'\b(?:always|never|whenever\s+i|when\s+i\s+say|every\s+(?:morning|night|evening|day|week|weekday|weekend|mon|tue|wed|thu|fri|sat|sun)\w*\s+i|my\s+(?:workflow|routine|process|habit)\s+is|from\s+now\s+on|by\s+default|i\s+usually|keep\s+(?:your\s+)?(?:replies|answers|responses)\s+|reply\s+in|respond\s+in|speak\s+in)\b',
    caseSensitive: false,
  );

  static final RegExp _contextualRe = RegExp(
    r"\b(?:i(?:'m|\s+am|\s+feel|\s+am\s+feeling|\s+have\s+been|\s+got)\s+(?:a\s+bit\s+|very\s+|really\s+|so\s+|quite\s+|pretty\s+|feeling\s+)?(?:stressed|tired|exhausted|anxious|worried|excited|happy|glad|upset|frustrated|angry|sad|overwhelmed|sick|ill|unwell|busy|rushed|traveling|travelling|on\s+vacation|recovering|nervous|proud|relieved|focused|sleepy|burnt\s+out|burned\s+out)|i\s+have\s+(?:a\s+|an\s+)?(?:exam|interview|deadline|flight|meeting|presentation|trip|appointment|headache|migraine|fever|cold)|today\s+is\s+(?:hectic|rough|busy|a\s+big\s+day|my\s+birthday))\b",
    caseSensitive: false,
  );

  static final RegExp _workingRe = RegExp(
    r"\b(?:i(?:'m|\s+am)\s+(?:currently\s+)?(?:working\s+on|debugging|fixing|testing|preparing|planning|reviewing|investigating|building|waiting\s+(?:for|on)|trying\s+to|looking\s+into)|(?:active|current)\s+task|still\s+need\s+to|haven'?t\s+finished|unresolved|blocked\s+on|todo\b|follow\s+up\s+on|next\s+step\s+is|right\s+now\s+i|this\s+week\s+i|tonight\s+i|tomorrow\s+i|i\s+(?:will|might|may|plan\s+to|am\s+going\s+to|'ll)\s+(?:move|buy|travel|visit|paint|switch|upgrade|start|build|try|replace|sell|learn|apply|join|order|change|rename|redo|fix|clean|go\s+to))\b",
    caseSensitive: false,
  );

  static final RegExp _episodicRe = RegExp(
    r"\b(?:i\s+decided|we\s+decided|i\s+chose|we\s+chose|we\s+went\s+with|i\s+switched\s+(?:from\s+.+\s+)?to|i\s+moved\s+(?:from\s+.+\s+)?to|i\s+bought|i\s+replaced|i\s+ordered|i\s+installed|i\s+cancelled|yesterday\s+i|last\s+(?:week|month|night)\s+i|today\s+i\s+(?:finished|completed|started|visited|met|fixed|built|shipped|bought|installed|tested|deployed|attended|saw|learned)|i\s+just\s+(?:finished|completed|fixed|installed|bought|moved|upgraded|deployed)|(?:worked|failed|crashed|succeeded|didn'?t\s+work|turned\s+out)\b|(?:that|it)\s+(?:broke|helped|fixed|solved))\b",
    caseSensitive: false,
  );

  static final RegExp _semanticRe = RegExp(
    r"\b(?:i\s+(?:really\s+|strongly\s+)?(?:like|love|prefer|enjoy|hate|dislike|avoid)|i\s+(?:don'?t|do\s+not)\s+(?:like|love|prefer|enjoy|want)|my\s+favou?rite\s+\w+|i\s+am\s+(?:allergic\s+to|interested\s+in|keen\s+on|a\s+fan\s+of|vegetarian|vegan|based\s+in)|i(?:'m|\s+am)\s+allergic\s+to|i\s+live\s+in|i\s+work\s+(?:at|for|as|on|in)|i\s+study\s+|my\s+(?:wife|husband|partner|brother|sister|mom|dad|mother|father|friend|pet|dog|cat|roommate|boss|doctor|birthday|anniversary|car|bike|laptop|phone|room|desk|shelf|drawer|office|keys?|umbrella|bag|wallet|charger|projector|glasses|monitor|keyboard|chair|headphones?|notes?|folder|repo|project|deadline)\b.{0,40}\b(?:is|are|was|lives?|works?|needs?|uses?|stays?)|project\s+[a-z0-9_-]{2,}|we\s+are\s+building|i\s+am\s+building|i(?:'m|\s+am)\s+building|deadline\s+(?:for|is)|is\s+(?:located|kept|stored|placed)\s+(?:in|on|at))\b",
    caseSensitive: false,
  );

  static final RegExp _decisionCueRe = RegExp(
    r'\b(?:decided|chose|went with|switched to|selected|picked|replaced|ordered|installed|bought)\b',
    caseSensitive: false,
  );

  static final RegExp _outcomeCueRe = RegExp(
    r"\b(?:worked|failed|broke|helped|fixed|solved|crashed|succeeded|didn'?t work|turned out|result|outcome)\b",
    caseSensitive: false,
  );

  static final RegExp _preferenceCueRe = RegExp(
    r'\b(?:prefer|like|love|enjoy|hate|dislike|avoid|favou?rite)\b',
    caseSensitive: false,
  );

  static bool isDecisionText(String text) => _decisionCueRe.hasMatch(text);
  static bool isOutcomeText(String text) => _outcomeCueRe.hasMatch(text);
  static bool isPreferenceText(String text) => _preferenceCueRe.hasMatch(text);

  /// Best-effort local category classification for explicit / legacy notes.
  static JuneMemoryCategory inferCategory(String text) {
    if (_proceduralRe.hasMatch(text)) return JuneMemoryCategory.procedural;
    if (_contextualRe.hasMatch(text)) return JuneMemoryCategory.contextual;
    if (_workingRe.hasMatch(text)) return JuneMemoryCategory.working;
    if (_episodicRe.hasMatch(text)) return JuneMemoryCategory.episodic;
    return JuneMemoryCategory.semantic;
  }

  /// Default retention policy for a category + identity scope.
  static JuneMemoryRetention defaultRetention(
    JuneMemoryCategory category, {
    required String identityScope,
    bool explicit = false,
  }) {
    if (identityScope == 'guest') return JuneMemoryRetention.ephemeral;
    if (explicit) return JuneMemoryRetention.permanent;
    return switch (category) {
      JuneMemoryCategory.procedural => JuneMemoryRetention.permanent,
      JuneMemoryCategory.semantic => JuneMemoryRetention.longTerm,
      JuneMemoryCategory.episodic => JuneMemoryRetention.mediumTerm,
      JuneMemoryCategory.contextual => JuneMemoryRetention.shortTerm,
      JuneMemoryCategory.working => JuneMemoryRetention.session,
    };
  }

  /// TTL duration in milliseconds for a retention policy, or null for permanent.
  static int? retentionTtlMs(JuneMemoryRetention retention) => switch (retention) {
    JuneMemoryRetention.permanent => null,
    JuneMemoryRetention.longTerm => const Duration(days: 180).inMilliseconds,
    JuneMemoryRetention.mediumTerm => const Duration(days: 30).inMilliseconds,
    JuneMemoryRetention.shortTerm => const Duration(days: 7).inMilliseconds,
    JuneMemoryRetention.session => const Duration(hours: 24).inMilliseconds,
    JuneMemoryRetention.ephemeral => null,
  };

  /// Evaluates a raw clause into a scored [JuneMemoryCandidate] or rejects it
  /// with a clear reason string.
  static ({JuneMemoryCandidate? candidate, String rejectReason})
  evaluateClause(
    String rawClause, {
    required String identityScope,
    JuneMemorySource source = JuneMemorySource.conversation,
    String sourceDetail = 'local-turn',
    bool explicit = false,
  }) {
    final rawCleaned = JuneMemoryStore.cleanText(rawClause);
    final cleaned = explicit
        ? rawCleaned
        : rawCleaned.replaceFirst(RegExp(r'\.+$'), '').trim();
    if (cleaned.isEmpty) return (candidate: null, rejectReason: 'empty');
    if (JuneMemoryStore.isSecretText(cleaned)) {
      return (candidate: null, rejectReason: 'secret');
    }
    if (_identitySpoofRe.hasMatch(cleaned)) {
      return (candidate: null, rejectReason: 'identity-claim');
    }
    if (!explicit) {
      if (cleaned.length < 10) return (candidate: null, rejectReason: 'too-short');
      if (_trivialRe.hasMatch(cleaned)) {
        return (candidate: null, rejectReason: 'trivial');
      }
      if (cleaned.endsWith('?')) {
        return (candidate: null, rejectReason: 'question');
      }
      if (_pureDeviceCmdRe.hasMatch(cleaned)) {
        return (candidate: null, rejectReason: 'device-command');
      }
      if (_explicitMemCmdRe.hasMatch(cleaned)) {
        return (candidate: null, rejectReason: 'memory-command');
      }
    }

    final isCorrection = _correctionRe.hasMatch(cleaned);
    final body = isCorrection
        ? JuneMemoryStore.cleanText(cleaned.replaceFirst(_correctionRe, ''))
        : cleaned;
    if (body.isEmpty) return (candidate: null, rejectReason: 'empty');

    final sigTokens = JuneMemorySimilarity.tokenize(body);
    if (!explicit && sigTokens.length < 2) {
      return (candidate: null, rejectReason: 'low-information');
    }

    // Determine category via local rules (if not explicit, must match at least
    // one genuine signal pattern so casual chatter is rejected).
    JuneMemoryCategory? category;
    if (_proceduralRe.hasMatch(body)) {
      category = JuneMemoryCategory.procedural;
    } else if (_contextualRe.hasMatch(body)) {
      category = JuneMemoryCategory.contextual;
    } else if (_workingRe.hasMatch(body)) {
      category = JuneMemoryCategory.working;
    } else if (_episodicRe.hasMatch(body)) {
      category = JuneMemoryCategory.episodic;
    } else if (_semanticRe.hasMatch(body)) {
      category = JuneMemoryCategory.semantic;
    } else if (explicit) {
      category = JuneMemoryCategory.semantic;
    }

    if (category == null) {
      return (candidate: null, rejectReason: 'no-memorable-signal');
    }

    final isHedged = !explicit && _hedgedRe.hasMatch(body);
    final topics = JuneMemorySimilarity.extractTopics(body);

    // Base importance by category + specificity/entity signals.
    var importance = switch (category) {
      JuneMemoryCategory.procedural => 0.80,
      JuneMemoryCategory.semantic => 0.76,
      JuneMemoryCategory.episodic => isDecisionText(body) || isOutcomeText(body)
          ? 0.78
          : 0.62,
      JuneMemoryCategory.working => 0.62,
      JuneMemoryCategory.contextual => 0.56,
    };
    if (explicit) importance = math.max(importance, 0.88);
    if (topics.length >= 3) importance += 0.06;
    if (RegExp(r'\b\d+\b').hasMatch(body)) importance += 0.03;
    if (RegExp(r'\bproject\s+[a-z0-9_-]+', caseSensitive: false).hasMatch(body)) {
      importance += 0.08;
    }
    if (isHedged) importance -= 0.14;
    importance = importance.clamp(0.0, 1.0);

    var confidence = explicit
        ? 0.95
        : switch (category) {
            JuneMemoryCategory.procedural => 0.82,
            JuneMemoryCategory.semantic => 0.80,
            JuneMemoryCategory.episodic => 0.76,
            JuneMemoryCategory.contextual => 0.72,
            JuneMemoryCategory.working => 0.72,
          };
    if (isHedged) {
      confidence = math.min(confidence, 0.48);
    }

    if (!explicit && importance < 0.42) {
      return (candidate: null, rejectReason: 'low-importance');
    }

    final retention = explicit
        ? (identityScope == 'guest'
              ? JuneMemoryRetention.ephemeral
              : JuneMemoryRetention.permanent)
        : (category == JuneMemoryCategory.episodic && isDecisionText(body)
              ? (identityScope == 'guest'
                    ? JuneMemoryRetention.ephemeral
                    : JuneMemoryRetention.longTerm)
              : defaultRetention(category, identityScope: identityScope));

    final ttlMs = retentionTtlMs(retention);
    final longevityDays = ttlMs == null
        ? null
        : (ttlMs / Duration.millisecondsPerDay).round();

    return (
      candidate: JuneMemoryCandidate(
        content: body,
        category: category,
        importance: importance,
        confidence: confidence,
        retention: retention,
        source: isCorrection && explicit
            ? JuneMemorySource.systemCorrection
            : source,
        sourceDetail: sourceDetail,
        topics: topics,
        isHedged: isHedged,
        isExplicitCorrection: isCorrection,
        expectedLongevityDays: longevityDays,
      ),
      rejectReason: '',
    );
  }

  /// Extracts candidate memories from a user utterance locally (zero API calls).
  static ({List<JuneMemoryCandidate> candidates, List<String> rejected})
  extractFromUtterance(
    String rawText, {
    required String identityScope,
    String sourceDetail = 'local-turn',
  }) {
    final text = rawText.trim();
    if (text.isEmpty) {
      return (candidates: const <JuneMemoryCandidate>[], rejected: const <String>[]);
    }
    if (JuneMemoryStore.isSecretText(text)) {
      return (
        candidates: const <JuneMemoryCandidate>[],
        rejected: const <String>['secret'],
      );
    }
    if (_explicitMemCmdRe.hasMatch(text)) {
      return (
        candidates: const <JuneMemoryCandidate>[],
        rejected: const <String>['memory-command'],
      );
    }

    // Split multi-sentence turns while keeping each clause intact.
    final clauses = text
        .split(RegExp(r'(?:[\n;]+|(?<=[.!?])\s+)'))
        .map((c) => c.trim())
        .where((c) => c.isNotEmpty)
        .toList();

    final candidates = <JuneMemoryCandidate>[];
    final rejected = <String>[];
    final seenNorm = <String>{};

    for (final clause in clauses) {
      final res = evaluateClause(
        clause,
        identityScope: identityScope,
        source: JuneMemorySource.conversation,
        sourceDetail: sourceDetail,
      );
      if (res.candidate != null) {
        final norm = JuneMemorySimilarity.normalizeForCompare(
          res.candidate!.content,
        );
        if (seenNorm.add(norm)) {
          candidates.add(res.candidate!);
        }
      } else if (res.rejectReason.isNotEmpty) {
        rejected.add(res.rejectReason);
      }
    }
    return (candidates: candidates, rejected: rejected);
  }
}

/// Builds and traverses typed associative links strictly inside one scope.
abstract final class JuneMemoryAssociator {
  static const int maxLinksPerMemory = 6;

  /// Computes deterministic associative edges from [entry] to [peers].
  /// Never links across identity scopes or to archived records.
  static List<JuneMemoryRelation> inferRelations(
    JuneMemoryEntry entry,
    Iterable<JuneMemoryEntry> peers, {
    required int nowMs,
  }) {
    final out = <JuneMemoryRelation>[];
    final entryTopics = entry.topics.toSet();
    final entryStems = JuneMemorySimilarity.stemmedTokenSet(entry.text);

    for (final peer in peers) {
      if (peer.id == entry.id) continue;
      if (peer.identityScope != entry.identityScope) continue;
      if (peer.status == JuneMemoryStatus.archived) continue;
      if (peer.status == JuneMemoryStatus.superseded) continue;

      final conflict = JuneMemorySimilarity.detectContradiction(
        entry.text,
        peer.text,
      );
      if (conflict != null) {
        out.add(
          JuneMemoryRelation(
            targetId: peer.id,
            type: JuneMemoryRelationType.contradicts,
            strength: 0.95,
            reason: conflict,
            createdAtMs: nowMs,
          ),
        );
        continue;
      }

      final peerTopics = peer.topics.toSet();
      final sharedTopics = entryTopics.intersection(peerTopics);
      final peerStems = JuneMemorySimilarity.stemmedTokenSet(peer.text);
      final tokOverlap = JuneMemorySimilarity.jaccard(entryStems, peerStems);
      final fullSim = JuneMemorySimilarity.similarity(entry.text, peer.text);

      // Decision -> outcome pairing.
      final isDecOut =
          (JuneMemoryExtractor.isDecisionText(entry.text) &&
              JuneMemoryExtractor.isOutcomeText(peer.text)) ||
          (JuneMemoryExtractor.isOutcomeText(entry.text) &&
              JuneMemoryExtractor.isDecisionText(peer.text));
      final closeInTime =
          (entry.atMs - peer.atMs).abs() <= const Duration(hours: 48).inMilliseconds;
      if (isDecOut && (sharedTopics.isNotEmpty || tokOverlap >= 0.16 || (closeInTime && entry.category == JuneMemoryCategory.episodic && peer.category == JuneMemoryCategory.episodic))) {
        final strength = math.max(0.65, fullSim + 0.25).clamp(0.0, 1.0);
        out.add(
          JuneMemoryRelation(
            targetId: peer.id,
            type: JuneMemoryRelationType.decisionToOutcome,
            strength: strength,
            reason: sharedTopics.isNotEmpty
                ? 'decision/outcome on ${sharedTopics.first}'
                : 'recent decision/outcome pair',
            createdAtMs: nowMs,
          ),
        );
        continue;
      }

      // Preference -> context / working / procedural pairing.
      final isPrefCtx =
          ((JuneMemoryExtractor.isPreferenceText(entry.text) &&
                  (peer.category == JuneMemoryCategory.contextual ||
                      peer.category == JuneMemoryCategory.working ||
                      peer.category == JuneMemoryCategory.procedural)) ||
              (JuneMemoryExtractor.isPreferenceText(peer.text) &&
                  (entry.category == JuneMemoryCategory.contextual ||
                      entry.category == JuneMemoryCategory.working ||
                      entry.category == JuneMemoryCategory.procedural)));
      if (isPrefCtx && (sharedTopics.isNotEmpty || tokOverlap >= 0.18)) {
        out.add(
          JuneMemoryRelation(
            targetId: peer.id,
            type: JuneMemoryRelationType.preferenceToContext,
            strength: math.max(0.55, fullSim + 0.20).clamp(0.0, 1.0),
            reason: sharedTopics.isNotEmpty
                ? 'preference context: ${sharedTopics.first}'
                : 'preference/context overlap',
            createdAtMs: nowMs,
          ),
        );
        continue;
      }

      // Shared explicit project or anchor topic.
      final sharedAnchor = sharedTopics.where(
        (t) =>
            t.startsWith('project ') ||
            t.contains('room') ||
            t.length >= 4,
      );
      if (sharedAnchor.isNotEmpty && (sharedTopics.length >= 2 || tokOverlap >= 0.18 || sharedAnchor.any((t) => t.startsWith('project ')))) {
        out.add(
          JuneMemoryRelation(
            targetId: peer.id,
            type: JuneMemoryRelationType.projectTopic,
            strength: math.max(0.50, fullSim + 0.15).clamp(0.0, 1.0),
            reason: 'shared topic: ${sharedAnchor.first}',
            createdAtMs: nowMs,
          ),
        );
        continue;
      }

      // General related-to lexical overlap.
      if (tokOverlap >= 0.22 || fullSim >= 0.30) {
        out.add(
          JuneMemoryRelation(
            targetId: peer.id,
            type: JuneMemoryRelationType.relatedTo,
            strength: fullSim.clamp(0.25, 0.90),
            reason: sharedTopics.isNotEmpty
                ? 'shared term: ${sharedTopics.first}'
                : 'lexical similarity',
            createdAtMs: nowMs,
          ),
        );
      }
    }

    out.sort((a, b) => b.strength.compareTo(a.strength));
    return out.length > maxLinksPerMemory
        ? out.sublist(0, maxLinksPerMemory)
        : out;
  }

  /// Merges [incoming] into [existing], preserving explicit edges such as
  /// `supersedes` and `contradicts`.
  static List<JuneMemoryRelation> mergeRelations(
    List<JuneMemoryRelation> existing,
    List<JuneMemoryRelation> incoming,
  ) {
    final map = <String, JuneMemoryRelation>{};
    int priority(JuneMemoryRelationType t) => switch (t) {
      JuneMemoryRelationType.supersedes => 6,
      JuneMemoryRelationType.contradicts => 5,
      JuneMemoryRelationType.decisionToOutcome => 4,
      JuneMemoryRelationType.preferenceToContext => 3,
      JuneMemoryRelationType.projectTopic => 2,
      JuneMemoryRelationType.relatedTo => 1,
    };

    void put(JuneMemoryRelation rel) {
      final prev = map[rel.targetId];
      if (prev == null) {
        map[rel.targetId] = rel;
        return;
      }
      final pNew = priority(rel.type);
      final pPrev = priority(prev.type);
      if (pNew > pPrev || (pNew == pPrev && rel.strength > prev.strength)) {
        map[rel.targetId] = rel;
      }
    }

    for (final r in existing) {
      put(r);
    }
    for (final r in incoming) {
      put(r);
    }

    final merged = map.values.toList()
      ..sort((a, b) {
        final p = priority(b.type).compareTo(priority(a.type));
        if (p != 0) return p;
        return b.strength.compareTo(a.strength);
      });
    return merged.length > JuneMemoryStore.maxRelationsPerEntry
        ? merged.sublist(0, JuneMemoryStore.maxRelationsPerEntry)
        : merged;
  }

  /// Pure retrieval function usable both by `JuneMemoryStore` and
  /// `JuneReasoningEngine` without side effects.
  static JuneMemoryRecallResult retrieve(
    String query,
    List<JuneMemoryEntry> pool, {
    required String activeIdentityScope,
    required int nowMs,
    int maxResults = 5,
    bool includeUncertain = true,
    bool followAssociations = true,
  }) {
    // Hard identity scope & status filter first.
    final eligible = pool.where((e) {
      if (e.identityScope != activeIdentityScope) return false;
      if (e.status == JuneMemoryStatus.archived) return false;
      if (e.status == JuneMemoryStatus.superseded) return false;
      if (e.isExpiredAt(nowMs)) return false;
      if (!includeUncertain && e.isUncertain) return false;
      return true;
    }).toList();
    if (eligible.isEmpty) return const JuneMemoryRecallResult();

    final queryTopics = JuneMemorySimilarity.extractTopics(query);
    final idf = JuneMemorySimilarity.buildIdf(eligible.map((e) => e.text));
    final byId = <String, JuneMemoryEntry>{for (final e in eligible) e.id: e};

    final directScored = <JuneMemoryRecallItem>[];
    final directIds = <String>{};

    for (final entry in eligible) {
      final rel = JuneMemorySimilarity.queryRelevance(
        query,
        entry.text,
        memoryTopics: entry.topics,
        idf: idf,
      );
      if (rel <= 0.0) continue;
      final recency = _recencyFactor(entry.effectiveUpdatedAtMs, nowMs);
      final certaintyBonus = entry.status == JuneMemoryStatus.active ? 0.06 : 0.0;
      final score = (0.56 * rel +
              0.17 * entry.confidence +
              0.12 * recency +
              0.09 * entry.importance +
              certaintyBonus)
          .clamp(0.0, 1.0);
      directScored.add(
        JuneMemoryRecallItem(entry: entry, score: score, relevance: rel),
      );
      directIds.add(entry.id);
    }

    directScored.sort((a, b) {
      final s = b.score.compareTo(a.score);
      if (s != 0) return s;
      return b.entry.effectiveUpdatedAtMs.compareTo(a.entry.effectiveUpdatedAtMs);
    });

    final directCap = directScored.length > maxResults
        ? directScored.sublist(0, maxResults)
        : directScored;

    // 1-hop associative expansion (prioritizing contradictions, decisions/outcomes,
    // preferences/context, and project/topic links).
    final associated = <JuneMemoryRecallItem>[];
    final assocSeen = <String>{...directIds};
    final conflicts = <({JuneMemoryEntry a, JuneMemoryEntry b})>[];
    final conflictKeys = <String>{};

    if (followAssociations) {
      final seedIds = directCap.map((e) => e.entry.id).toSet();
      final maxAssoc = math.max(1, maxResults - directCap.length + 1);

      for (final item in directCap) {
        final seed = item.entry;
        for (final rel in seed.relations) {
          final target = byId[rel.targetId];
          if (target == null) continue;
          if (target.identityScope != activeIdentityScope) continue;

          if (rel.type == JuneMemoryRelationType.contradicts) {
            final key = seed.id.compareTo(target.id) < 0
                ? '${seed.id}|${target.id}'
                : '${target.id}|${seed.id}';
            if (conflictKeys.add(key)) {
              conflicts.add((a: seed, b: target));
            }
          }

          if (assocSeen.contains(target.id)) continue;
          if (rel.type == JuneMemoryRelationType.supersedes) continue;

          final typeBoost = switch (rel.type) {
            JuneMemoryRelationType.contradicts => 0.95,
            JuneMemoryRelationType.decisionToOutcome => 0.85,
            JuneMemoryRelationType.preferenceToContext => 0.80,
            JuneMemoryRelationType.projectTopic => 0.72,
            JuneMemoryRelationType.relatedTo => 0.58,
            JuneMemoryRelationType.supersedes => 0.0,
          };
          final score = (item.score * rel.strength * typeBoost * 0.85)
              .clamp(0.0, 1.0);
          if (score < 0.12 && rel.type != JuneMemoryRelationType.contradicts) {
            continue;
          }
          assocSeen.add(target.id);
          associated.add(
            JuneMemoryRecallItem(
              entry: target,
              score: score,
              relevance: item.relevance * rel.strength,
              viaRelation: rel.type,
              viaMemoryId: seed.id,
              viaReason: rel.reason,
            ),
          );
        }
      }

      // Also record contradictions between items already in directCap.
      for (final item in directCap) {
        for (final rel in item.entry.relations) {
          if (rel.type != JuneMemoryRelationType.contradicts) continue;
          final other = byId[rel.targetId];
          if (other == null || !seedIds.contains(other.id)) continue;
          final key = item.entry.id.compareTo(other.id) < 0
              ? '${item.entry.id}|${other.id}'
              : '${other.id}|${item.entry.id}';
          if (conflictKeys.add(key)) {
            conflicts.add((a: item.entry, b: other));
          }
        }
      }

      associated.sort((a, b) {
        // Contradictions always surface first so conflicting facts are visible.
        final ac = a.viaRelation == JuneMemoryRelationType.contradicts ? 1 : 0;
        final bc = b.viaRelation == JuneMemoryRelationType.contradicts ? 1 : 0;
        if (ac != bc) return bc.compareTo(ac);
        return b.score.compareTo(a.score);
      });
      if (associated.length > maxAssoc) {
        associated.removeRange(maxAssoc, associated.length);
      }
    }

    return JuneMemoryRecallResult(
      queryTopics: queryTopics,
      direct: directCap,
      associated: associated,
      contradictions: conflicts,
    );
  }

  static double _recencyFactor(int updatedAtMs, int nowMs) {
    if (updatedAtMs <= 0 || nowMs <= updatedAtMs) return 1.0;
    final ageDays = (nowMs - updatedAtMs) / Duration.millisecondsPerDay;
    // Gentle exponential decay: ~0.85 at 7d, ~0.58 at 30d, ~0.25 at 90d.
    return math.exp(-ageDays / 65.0).clamp(0.05, 1.0);
  }
}

/// Internal per-scope snapshot container (active, archived, superseded).
class _ScopeMemoryBucket {
  _ScopeMemoryBucket({
    List<JuneMemoryEntry>? active,
    List<JuneMemoryEntry>? archived,
    List<JuneMemoryEntry>? superseded,
    this.migratedFromV1 = false,
    this.droppedMalformed = 0,
  }) : active = active ?? <JuneMemoryEntry>[],
       archived = archived ?? <JuneMemoryEntry>[],
       superseded = superseded ?? <JuneMemoryEntry>[];

  final List<JuneMemoryEntry> active;
  final List<JuneMemoryEntry> archived;
  final List<JuneMemoryEntry> superseded;
  final bool migratedFromV1;
  final int droppedMalformed;
}

/// June's persistent, associative, identity-scoped Autonomous Memory Store V1.1.
///
/// Extends the historical V1.0 `JuneMemoryStore` in place:
///   - Keeps credential refusal across English, Hindi, and Bengali.
///   - Migrates existing V1.0 `[{text, at}]` arrays non-destructively (saving
///     the raw original payload in `ryvo_june_memories_v1_backup`).
///   - Enforces strict identity isolation across `'principal'`, ephemeral
///     `'guest'` (RAM only, never persisted), and isolated `'authorized:<id>'`
///     scopes.
///   - Supports autonomous local formation (plus optional AI-assisted deeper
///     extraction/consolidation), deduplication, contradiction tracking,
///     associative graph links, expiration, archival, and principal controls.
class JuneMemoryStore {
  JuneMemoryStore(
    this._prefs, {
    this._identity,
    int Function()? nowMs,
    this._aiProvider,
  }) : _nowMs = nowMs ?? (() => DateTime.now().millisecondsSinceEpoch);

  final RyvoPrefs _prefs;

  /// Shared with the owning `JuneController` — one manager, one scope
  /// decision. Never duplicated per store.
  JuneIdentityManager? _identity;
  final int Function() _nowMs;
  JuneMemoryAiProvider? _aiProvider;
  int _idSeq = 0;

  /// Ephemeral guest-scope memory bucket (never persisted).
  final _ScopeMemoryBucket _guestBucket = _ScopeMemoryBucket();

  static const int schemaVersion = 2;
  static const int maxMemories = 50;
  static const int maxArchived = 50;
  static const int maxSuperseded = 50;
  static const int maxRelationsPerEntry = 8;
  static const int maxHistoryPerEntry = 3;
  static const int maxChars = 300;

  void bindIdentity(JuneIdentityManager identity) {
    _identity ??= identity;
  }

  void bindAiProvider(JuneMemoryAiProvider provider) {
    _aiProvider = provider;
  }

  String get activeIdentityScope => _identity?.memoryScope ?? 'principal';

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

  static bool isSecretText(String? raw) {
    final s = raw ?? '';
    if (s.trim().isEmpty) return false;
    return secretRx.hasMatch(s);
  }

  static String cleanText(String? raw, {int maxLen = maxChars}) {
    final cleaned = (raw ?? '')
        .replaceAll(RegExp(r'[\u0000-\u001F\u007F]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    return cleaned.length <= maxLen ? cleaned : cleaned.substring(0, maxLen);
  }

  String _nextId(int nowMs) {
    _idSeq++;
    return 'mem_${nowMs}_$_idSeq';
  }

  // -------------------------------------------------------------------
  // Persistence, migration, and malformed-record recovery.
  // -------------------------------------------------------------------

  _ScopeMemoryBucket _loadBucket(String scope) {
    if (scope == 'guest') {
      return _ScopeMemoryBucket(
        active: List<JuneMemoryEntry>.of(
          _guestBucket.active.where((e) => e.identityScope == 'guest'),
        ),
        archived: List<JuneMemoryEntry>.of(
          _guestBucket.archived.where((e) => e.identityScope == 'guest'),
        ),
        superseded: List<JuneMemoryEntry>.of(
          _guestBucket.superseded.where((e) => e.identityScope == 'guest'),
        ),
      );
    }

    final raw = _prefs.getJuneScopedMemoriesJson(scope);
    if (raw == null || raw.isEmpty) return _ScopeMemoryBucket();

    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        // V1.0 array format -> migrate non-destructively into V2 bucket.
        final active = <JuneMemoryEntry>[];
        var dropped = 0;
        for (var i = 0; i < decoded.length; i++) {
          final entry = JuneMemoryEntry.fromJson(
            decoded[i],
            expectedScope: scope,
            fallbackIndex: i,
            isLegacyV1: true,
          );
          if (entry == null) {
            dropped++;
            continue;
          }
          active.add(entry);
        }
        final trimmed = active.length > maxMemories
            ? active.sublist(active.length - maxMemories)
            : active;
        _rebuildAllRelations(trimmed, nowMs: _nowMs());
        return _ScopeMemoryBucket(
          active: trimmed,
          migratedFromV1: true,
          droppedMalformed: dropped,
        );
      }
      if (decoded is Map) {
        final active = <JuneMemoryEntry>[];
        final archived = <JuneMemoryEntry>[];
        final superseded = <JuneMemoryEntry>[];
        var dropped = 0;

        void parseList(
          Object? rawList,
          List<JuneMemoryEntry> target,
          int cap,
        ) {
          if (rawList is! List) return;
          for (var i = 0; i < rawList.length; i++) {
            final entry = JuneMemoryEntry.fromJson(
              rawList[i],
              expectedScope: scope,
              fallbackIndex: i,
            );
            if (entry == null) {
              dropped++;
              continue;
            }
            target.add(entry);
          }
          if (target.length > cap) {
            target.removeRange(0, target.length - cap);
          }
        }

        parseList(decoded['memories'], active, maxMemories);
        parseList(decoded['archive'], archived, maxArchived);
        parseList(decoded['superseded'], superseded, maxSuperseded);
        return _ScopeMemoryBucket(
          active: active,
          archived: archived,
          superseded: superseded,
          droppedMalformed: dropped,
        );
      }
      return _ScopeMemoryBucket(droppedMalformed: 1);
    } catch (_) {
      return _ScopeMemoryBucket(droppedMalformed: 1);
    }
  }

  Future<void> _saveBucket(String scope, _ScopeMemoryBucket bucket) async {
    final active = bucket.active.where((e) => e.identityScope == scope).toList();
    final archived = bucket.archived
        .where((e) => e.identityScope == scope)
        .toList();
    final superseded = bucket.superseded
        .where((e) => e.identityScope == scope)
        .toList();

    if (active.length > maxMemories) {
      final overflow = active.sublist(0, active.length - maxMemories);
      archived.addAll(
        overflow.map((e) => e.copyWith(status: JuneMemoryStatus.archived)),
      );
      active.removeRange(0, active.length - maxMemories);
    }
    if (archived.length > maxArchived) {
      archived.removeRange(0, archived.length - maxArchived);
    }
    if (superseded.length > maxSuperseded) {
      superseded.removeRange(0, superseded.length - maxSuperseded);
    }

    if (scope == 'guest') {
      _guestBucket.active
        ..clear()
        ..addAll(active);
      _guestBucket.archived
        ..clear()
        ..addAll(archived);
      _guestBucket.superseded
        ..clear()
        ..addAll(superseded);
      return;
    }

    // Before overwriting a V1.0 principal JSON list for the first time,
    // preserve a raw backup copy for safe migration recovery.
    if (scope == 'principal' && _prefs.getJuneMemoriesBackupJson() == null) {
      final existing = _prefs.getJuneMemoriesJson();
      if (existing != null && existing.trimLeft().startsWith('[')) {
        await _prefs.setJuneMemoriesBackupJson(existing);
      }
    }

    final envelope = <String, dynamic>{
      'schemaVersion': schemaVersion,
      'scope': scope,
      'updatedAt': _nowMs(),
      'memories': active.map((e) => e.toJson()).toList(),
      if (archived.isNotEmpty)
        'archive': archived.map((e) => e.toJson()).toList(),
      if (superseded.isNotEmpty)
        'superseded': superseded.map((e) => e.toJson()).toList(),
    };
    await _prefs.setJuneScopedMemoriesJson(scope, jsonEncode(envelope));
  }

  /// Explicitly persists any pending V1.0 -> V1.1 migration while keeping a
  /// raw backup of the original V1.0 array.
  Future<bool> migrateIfNeeded() async {
    final scope = activeIdentityScope;
    if (scope == 'guest') return false;
    final bucket = _loadBucket(scope);
    if (!bucket.migratedFromV1) return false;
    await _saveBucket(scope, bucket);
    return true;
  }

  // -------------------------------------------------------------------
  // Read APIs (all strictly scoped to [activeIdentityScope]).
  // -------------------------------------------------------------------

  /// Returns live (active + uncertain) memories for the active identity scope.
  /// Never reads principal memories when operating in guest or authorized scope.
  List<JuneMemoryEntry> load() {
    final bucket = _loadBucket(activeIdentityScope);
    return List<JuneMemoryEntry>.of(bucket.active);
  }

  /// Returns memories flagged for user review (uncertain, low-confidence, or
  /// contradicted) in the active identity scope.
  List<JuneMemoryEntry> loadUncertain() {
    return load()
        .where((e) => e.isUncertain || e.hasContradiction)
        .toList();
  }

  /// Returns archived memories (expired or stale) in the active identity scope.
  List<JuneMemoryEntry> loadArchived() {
    final bucket = _loadBucket(activeIdentityScope);
    return List<JuneMemoryEntry>.of(bucket.archived);
  }

  /// Returns superseded historical memory versions in the active scope.
  List<JuneMemoryEntry> loadSuperseded() {
    final bucket = _loadBucket(activeIdentityScope);
    return List<JuneMemoryEntry>.of(bucket.superseded);
  }

  /// Finds a single live memory by ID in the active identity scope.
  JuneMemoryEntry? getById(String id) {
    for (final e in load()) {
      if (e.id == id) return e;
    }
    return null;
  }

  /// Retrieves relevant memories for [query] with 1-hop associative expansion
  /// and contradiction surfacing, strictly within [activeIdentityScope].
  JuneMemoryRecallResult recall(
    String query, {
    int maxResults = 5,
    bool includeUncertain = true,
    bool followAssociations = true,
  }) {
    final scope = activeIdentityScope;
    final bucket = _loadBucket(scope);
    return JuneMemoryAssociator.retrieve(
      query,
      bucket.active,
      activeIdentityScope: scope,
      nowMs: _nowMs(),
      maxResults: maxResults,
      includeUncertain: includeUncertain,
      followAssociations: followAssociations,
    );
  }

  /// Formats a human-readable summary of what June remembers about [subject],
  /// clearly distinguishing established facts, uncertain notes, and conflicts.
  String describeRecall(String subject, {int maxResults = 5}) {
    final q = cleanText(subject, maxLen: 120);
    if (q.isEmpty) {
      return 'Tell me which subject you want me to check in my memory.';
    }
    final res = recall(q, maxResults: maxResults);
    if (res.isEmpty) {
      return "I don't have any saved memories about $q.";
    }
    final parts = <String>[];
    for (final item in res.direct) {
      parts.add(_formatEntryTag(item.entry));
    }
    for (final item in res.associated) {
      final relLabel = _relationLabel(item.viaRelation);
      parts.add('${_formatEntryTag(item.entry)} [$relLabel]');
    }
    final conflictNote = res.contradictions.isNotEmpty
        ? ' Note: I found conflicting memories on this topic, so please confirm which is current.'
        : '';
    return 'About $q, I remember: ${parts.join('; ')}.$conflictNote';
  }

  /// Updates `lastRetrievedAtMs` and `retrievalCount` for retrieved memory IDs.
  Future<void> recordRetrieval(List<String> ids) async {
    if (ids.isEmpty) return;
    final scope = activeIdentityScope;
    final bucket = _loadBucket(scope);
    final idSet = ids.toSet();
    final now = _nowMs();
    var changed = false;
    for (var i = 0; i < bucket.active.length; i++) {
      final e = bucket.active[i];
      if (!idSet.contains(e.id)) continue;
      bucket.active[i] = e.copyWith(
        lastRetrievedAtMs: now,
        retrievalCount: e.retrievalCount + 1,
      );
      changed = true;
    }
    if (changed) {
      await _saveBucket(scope, bucket);
    }
  }

  // -------------------------------------------------------------------
  // Write & principal-control APIs.
  // -------------------------------------------------------------------

  /// Explicit add (backward-compatible with V1.0). Creates a high-confidence
  /// permanent memory (or ephemeral in guest scope), checks duplicates &
  /// contradictions, and builds associative links.
  Future<MemoryOpResult> add(
    String? raw, {
    JuneMemoryCategory? category,
    JuneMemoryRetention? retention,
    JuneMemorySource source = JuneMemorySource.explicitUser,
    String sourceDetail = 'user-explicit',
    bool allowDuplicate = false,
  }) async {
    final text = cleanText(raw);
    if (text.isEmpty) return const MemoryOpResult(ok: false, reason: 'empty');
    if (isSecretText(text)) {
      return const MemoryOpResult(ok: false, reason: 'secret');
    }

    final scope = activeIdentityScope;
    final now = _nowMs();
    final bucket = _loadBucket(scope);

    // Exact duplicate check (reinforces rather than duplicating).
    if (!allowDuplicate) {
      final norm = JuneMemorySimilarity.normalizeForCompare(text);
      for (var i = 0; i < bucket.active.length; i++) {
        final existing = bucket.active[i];
        if (JuneMemorySimilarity.normalizeForCompare(existing.text) == norm) {
          final updated = existing.copyWith(
            updatedAtMs: now,
            confidence: math.max(existing.confidence, 0.95),
            importance: math.max(existing.importance, 0.85),
            status: JuneMemoryStatus.active,
            source: existing.source == JuneMemorySource.legacyMigration
                ? existing.source
                : source,
          );
          bucket.active[i] = updated;
          await _saveBucket(scope, bucket);
          return MemoryOpResult(
            ok: true,
            reason: 'duplicate',
            text: updated.text,
            entry: updated,
            list: List<JuneMemoryEntry>.of(bucket.active),
          );
        }
      }
    }

    // If full, try safe archival of expired/stale non-permanent entries first.
    if (bucket.active.length >= maxMemories) {
      _evictExpiredAndStale(bucket, now);
      if (bucket.active.length >= maxMemories) {
        return const MemoryOpResult(ok: false, reason: 'full');
      }
    }

    final cat = category ?? JuneMemoryExtractor.inferCategory(text);
    final ret = scope == 'guest'
        ? JuneMemoryRetention.ephemeral
        : (retention ?? JuneMemoryRetention.permanent);
    final ttl = JuneMemoryExtractor.retentionTtlMs(ret);
    final entry = JuneMemoryEntry(
      id: _nextId(now),
      text: text,
      category: cat,
      atMs: now,
      updatedAtMs: now,
      confidence: source == JuneMemorySource.explicitUser ? 0.95 : 0.80,
      importance: source == JuneMemorySource.explicitUser ? 0.88 : 0.72,
      source: source,
      sourceDetail: sourceDetail,
      identityScope: scope,
      retention: ret,
      status: JuneMemoryStatus.active,
      expiresAtMs: ttl == null ? null : now + ttl,
      topics: JuneMemorySimilarity.extractTopics(text),
    );

    final conflicts = _attachNewEntryWithLinks(bucket, entry, nowMs: now);
    await _saveBucket(scope, bucket);
    return MemoryOpResult(
      ok: true,
      text: entry.text,
      entry: bucket.active.last,
      conflicts: conflicts,
      list: List<JuneMemoryEntry>.of(bucket.active),
    );
  }

  /// Explicit "remember this" entry point.
  Future<MemoryOpResult> rememberExplicit(
    String? raw, {
    JuneMemoryCategory? category,
  }) => add(
    raw,
    category: category,
    retention: activeIdentityScope == 'guest'
        ? JuneMemoryRetention.ephemeral
        : JuneMemoryRetention.permanent,
    source: JuneMemorySource.explicitUser,
    sourceDetail: 'remember-this',
  );

  /// Updates the memory at [index] in place while preserving revision history
  /// and refreshing associative links.
  Future<MemoryOpResult> editAt(int index, String? raw) async {
    final text = cleanText(raw);
    if (text.isEmpty) return const MemoryOpResult(ok: false, reason: 'empty');
    if (isSecretText(text)) {
      return const MemoryOpResult(ok: false, reason: 'secret');
    }
    final scope = activeIdentityScope;
    final bucket = _loadBucket(scope);
    if (index < 0 || index >= bucket.active.length) {
      return const MemoryOpResult(ok: false, reason: 'missing');
    }
    final old = bucket.active[index];
    final now = _nowMs();
    final updated = _applyCorrectionRecord(bucket, old, text, nowMs: now);
    bucket.active[index] = updated;
    _scrubDanglingLinks(bucket.active, <String>{old.id});
    _rebuildRelationsFor(bucket.active, updated.id, nowMs: now);
    await _saveBucket(scope, bucket);
    return MemoryOpResult(
      ok: true,
      text: updated.text,
      entry: updated,
      superseded: old,
      list: List<JuneMemoryEntry>.of(bucket.active),
    );
  }

  /// Explicit correction by ID or subject query. Preserves the prior entry in
  /// `superseded` history linked via `supersedes`, never destroying provenance.
  Future<MemoryOpResult> correctMemory({
    String? id,
    String? query,
    required String newContent,
  }) async {
    final text = cleanText(newContent);
    if (text.isEmpty) return const MemoryOpResult(ok: false, reason: 'empty');
    if (isSecretText(text)) {
      return const MemoryOpResult(ok: false, reason: 'secret');
    }

    final scope = activeIdentityScope;
    final bucket = _loadBucket(scope);
    final now = _nowMs();
    var targetIdx = -1;

    if (id != null && id.isNotEmpty) {
      targetIdx = bucket.active.indexWhere((e) => e.id == id);
    } else if (query != null && query.trim().isNotEmpty) {
      final hits = _matchIndicesByQuery(bucket.active, query);
      if (hits.length == 1) {
        targetIdx = hits.first;
      } else if (hits.length > 1) {
        return MemoryOpResult(
          ok: false,
          reason: 'ambiguous',
          list: List<JuneMemoryEntry>.of(bucket.active),
        );
      }
    }

    if (targetIdx < 0) {
      return const MemoryOpResult(ok: false, reason: 'missing');
    }

    final old = bucket.active[targetIdx];
    final corrected = _applyCorrectionRecord(bucket, old, text, nowMs: now);
    bucket.active[targetIdx] = corrected;
    _scrubDanglingLinks(bucket.active, <String>{old.id});
    _rebuildRelationsFor(bucket.active, corrected.id, nowMs: now);
    await _saveBucket(scope, bucket);
    return MemoryOpResult(
      ok: true,
      text: corrected.text,
      entry: corrected,
      superseded: old,
      list: List<JuneMemoryEntry>.of(bucket.active),
    );
  }

  /// Confirms an uncertain memory as verified by the user, clearing its
  /// uncertainty flag (and resolving contradiction links on the confirmed one
  /// by marking direct conflicting peers as superseded if requested).
  Future<MemoryOpResult> confirmMemory(
    String id, {
    bool supersedeConflicts = false,
  }) async {
    final scope = activeIdentityScope;
    final bucket = _loadBucket(scope);
    final idx = bucket.active.indexWhere((e) => e.id == id);
    if (idx < 0) return const MemoryOpResult(ok: false, reason: 'missing');
    final now = _nowMs();
    final target = bucket.active[idx];
    final confirmed = target.copyWith(
      status: JuneMemoryStatus.active,
      confidence: math.max(target.confidence, 0.92),
      source: JuneMemorySource.explicitUser,
      sourceDetail: 'principal-confirmed',
      updatedAtMs: now,
    );
    bucket.active[idx] = confirmed;

    if (supersedeConflicts) {
      final conflictIds = target.relations
          .where((r) => r.type == JuneMemoryRelationType.contradicts)
          .map((r) => r.targetId)
          .toSet();
      final moved = <JuneMemoryEntry>[];
      bucket.active.removeWhere((e) {
        if (!conflictIds.contains(e.id)) return false;
        moved.add(
          e.copyWith(
            status: JuneMemoryStatus.superseded,
            supersededById: confirmed.id,
            updatedAtMs: now,
          ),
        );
        return true;
      });
      bucket.superseded.addAll(moved);
      final supRels = moved
          .map(
            (m) => JuneMemoryRelation(
              targetId: m.id,
              type: JuneMemoryRelationType.supersedes,
              strength: 1.0,
              reason: 'resolved by user confirmation',
              createdAtMs: now,
            ),
          )
          .toList();
      final updatedIdx = bucket.active.indexWhere((e) => e.id == confirmed.id);
      if (updatedIdx >= 0) {
        final cleanedRels = bucket.active[updatedIdx].relations
            .where((r) => !conflictIds.contains(r.targetId))
            .toList();
        bucket.active[updatedIdx] = bucket.active[updatedIdx].copyWith(
          relations: JuneMemoryAssociator.mergeRelations(cleanedRels, supRels),
        );
      }
      _scrubDanglingLinks(bucket.active, conflictIds);
    }

    await _saveBucket(scope, bucket);
    return MemoryOpResult(
      ok: true,
      text: confirmed.text,
      entry: confirmed,
      list: List<JuneMemoryEntry>.of(bucket.active),
    );
  }

  /// Restores an archived memory back into the active set.
  Future<MemoryOpResult> restoreArchived(String id) async {
    final scope = activeIdentityScope;
    final bucket = _loadBucket(scope);
    final idx = bucket.archived.indexWhere((e) => e.id == id);
    if (idx < 0) return const MemoryOpResult(ok: false, reason: 'missing');
    if (bucket.active.length >= maxMemories) {
      return const MemoryOpResult(ok: false, reason: 'full');
    }
    final now = _nowMs();
    final item = bucket.archived.removeAt(idx);
    final ttl = JuneMemoryExtractor.retentionTtlMs(item.retention);
    final restored = item.copyWith(
      status: JuneMemoryStatus.active,
      updatedAtMs: now,
      expiresAtMs: ttl == null ? null : now + ttl,
    );
    _attachNewEntryWithLinks(bucket, restored, nowMs: now);
    await _saveBucket(scope, bucket);
    return MemoryOpResult(
      ok: true,
      text: restored.text,
      entry: restored,
      list: List<JuneMemoryEntry>.of(bucket.active),
    );
  }

  Future<MemoryOpResult> removeAt(int index) async {
    final scope = activeIdentityScope;
    final bucket = _loadBucket(scope);
    if (index < 0 || index >= bucket.active.length) {
      return const MemoryOpResult(ok: false, reason: 'missing');
    }
    final removed = bucket.active.removeAt(index);
    _scrubDanglingLinks(bucket.active, <String>{removed.id});
    await _saveBucket(scope, bucket);
    return MemoryOpResult(
      ok: true,
      text: removed.text,
      entry: removed,
      deletedCount: 1,
      list: List<JuneMemoryEntry>.of(bucket.active),
    );
  }

  Future<MemoryOpResult> removeById(String id) async {
    final scope = activeIdentityScope;
    final bucket = _loadBucket(scope);
    final idx = bucket.active.indexWhere((e) => e.id == id);
    if (idx >= 0) {
      final removed = bucket.active.removeAt(idx);
      _scrubDanglingLinks(bucket.active, <String>{removed.id});
      await _saveBucket(scope, bucket);
      return MemoryOpResult(
        ok: true,
        text: removed.text,
        entry: removed,
        deletedCount: 1,
        list: List<JuneMemoryEntry>.of(bucket.active),
      );
    }
    final archIdx = bucket.archived.indexWhere((e) => e.id == id);
    if (archIdx >= 0) {
      final removed = bucket.archived.removeAt(archIdx);
      await _saveBucket(scope, bucket);
      return MemoryOpResult(
        ok: true,
        text: removed.text,
        entry: removed,
        deletedCount: 1,
        list: List<JuneMemoryEntry>.of(bucket.active),
      );
    }
    return const MemoryOpResult(ok: false, reason: 'missing');
  }

  /// Deletes multiple selected memories (from active and/or archive) and
  /// removes dangling associative links.
  Future<MemoryOpResult> removeByIds(Set<String> ids) async {
    if (ids.isEmpty) return const MemoryOpResult(ok: false, reason: 'missing');
    final scope = activeIdentityScope;
    final bucket = _loadBucket(scope);
    var count = 0;
    bucket.active.removeWhere((e) {
      if (ids.contains(e.id)) {
        count++;
        return true;
      }
      return false;
    });
    bucket.archived.removeWhere((e) {
      if (ids.contains(e.id)) {
        count++;
        return true;
      }
      return false;
    });
    if (count == 0) return const MemoryOpResult(ok: false, reason: 'missing');
    _scrubDanglingLinks(bucket.active, ids);
    await _saveBucket(scope, bucket);
    return MemoryOpResult(
      ok: true,
      deletedCount: count,
      list: List<JuneMemoryEntry>.of(bucket.active),
    );
  }

  /// Forgets a single memory matching [query] (returns `'ambiguous'` if more
  /// than one live memory matches strongly).
  Future<MemoryOpResult> forgetByQuery(String query) async {
    final scope = activeIdentityScope;
    final bucket = _loadBucket(scope);
    if (bucket.active.isEmpty) {
      return const MemoryOpResult(ok: false, reason: 'missing');
    }
    final hits = _matchIndicesByQuery(bucket.active, query);
    if (hits.isEmpty) return const MemoryOpResult(ok: false, reason: 'missing');
    if (hits.length > 1) {
      return MemoryOpResult(
        ok: false,
        reason: 'ambiguous',
        list: List<JuneMemoryEntry>.of(bucket.active),
      );
    }
    final removed = bucket.active.removeAt(hits.first);
    _scrubDanglingLinks(bucket.active, <String>{removed.id});
    await _saveBucket(scope, bucket);
    return MemoryOpResult(
      ok: true,
      text: removed.text,
      entry: removed,
      deletedCount: 1,
      list: List<JuneMemoryEntry>.of(bucket.active),
    );
  }

  Future<MemoryOpResult> removeLast() async {
    final list = load();
    if (list.isEmpty) return const MemoryOpResult(ok: false, reason: 'missing');
    return removeAt(list.length - 1);
  }

  Future<void> clear() {
    final scope = activeIdentityScope;
    if (scope == 'guest') {
      _guestBucket.active.clear();
      _guestBucket.archived.clear();
      _guestBucket.superseded.clear();
      return Future<void>.value();
    }
    return _prefs.setJuneScopedMemoriesJson(scope, null);
  }

  // -------------------------------------------------------------------
  // Autonomous formation & AI-assisted extraction / consolidation.
  // -------------------------------------------------------------------

  /// Runs the full local autonomous memory formation pipeline on one
  /// conversation turn (zero mandatory network or Gemini calls).
  ///
  /// Steps:
  ///   1. Extract candidates (local rules)
  ///   2. Evaluate importance, confidence, and longevity
  ///   3. Reject trivial, secret, or identity-spoofing items
  ///   4. Deduplicate against existing entries (active scope only)
  ///   5. Detect contradictions without silently erasing established facts
  ///   6. Create/update records with timestamps and provenance
  ///   7. Update associative links and maintain lifecycle bounds
  Future<JuneMemoryFormationResult> observeTurn(
    String userText, {
    String? assistantOutcome,
    String sourceDetail = 'local-turn',
  }) async {
    final scope = activeIdentityScope;
    final extracted = JuneMemoryExtractor.extractFromUtterance(
      userText,
      identityScope: scope,
      sourceDetail: sourceDetail,
    );
    if (extracted.candidates.isEmpty) {
      return JuneMemoryFormationResult(
        rejectedReasons: extracted.rejected,
      );
    }

    final bucket = _loadBucket(scope);
    final now = _nowMs();
    final res = _integrateCandidates(
      bucket,
      extracted.candidates,
      nowMs: now,
      initialRejected: extracted.rejected,
      usedAi: false,
    );

    if (res.changed) {
      await _saveBucket(scope, bucket);
    }
    return res;
  }

  /// Records a verified decision or outcome produced during reasoning.
  Future<JuneMemoryFormationResult> recordReasoningOutcome(
    String summary, {
    String sourceDetail = 'reasoning-outcome',
  }) async {
    final scope = activeIdentityScope;
    final eval = JuneMemoryExtractor.evaluateClause(
      summary,
      identityScope: scope,
      source: JuneMemorySource.reasoningOutcome,
      sourceDetail: sourceDetail,
    );
    if (eval.candidate == null) {
      return JuneMemoryFormationResult(
        rejectedReasons: <String>[eval.rejectReason],
      );
    }
    final bucket = _loadBucket(scope);
    final now = _nowMs();
    final res = _integrateCandidates(
      bucket,
      <JuneMemoryCandidate>[eval.candidate!],
      nowMs: now,
      usedAi: false,
    );
    if (res.changed) await _saveBucket(scope, bucket);
    return res;
  }

  /// Uses the optional AI provider for deeper extraction from a conversation
  /// snippet. Falls back cleanly to local extraction when offline or when the
  /// provider fails/returns malformed output.
  Future<JuneMemoryFormationResult> extractWithAi(
    String conversationSnippet,
  ) async {
    final cleanedInput = cleanText(conversationSnippet, maxLen: 1200);
    if (cleanedInput.isEmpty || isSecretText(cleanedInput)) {
      return const JuneMemoryFormationResult(
        rejectedReasons: <String>['secret-or-empty'],
      );
    }
    final provider = _aiProvider;
    if (provider == null || !provider.isAvailable) {
      return observeTurn(cleanedInput, sourceDetail: 'local-fallback');
    }

    final scope = activeIdentityScope;
    final bucket = _loadBucket(scope);
    // Supply only compact IDs/summaries from the ACTIVE scope.
    final existingHint = bucket.active
        .take(20)
        .map((e) => '${e.id}: ${cleanText(e.text, maxLen: 100)}')
        .join('\n');

    final rawReply = await provider.complete(
      systemInstruction:
          'You extract durable, non-sensitive memories from a user message. '
          'Return ONLY a JSON array (or [] if nothing is worth keeping) of '
          'objects with keys: content (string, max 200 chars), category '
          '(episodic|semantic|procedural|working|contextual), importance '
          '(0..1), confidence (0..0.85), retention '
          '(permanent|longTerm|mediumTerm|shortTerm|session), hedged (bool). '
          'Never include passwords, API keys, OTPs, PINs, tokens, or '
          'identity claims.',
      userPrompt:
          'Message: $cleanedInput\n'
          'Existing memories in this scope:\n${existingHint.isEmpty ? '(none)' : existingHint}',
    );
    if (rawReply == null) {
      return observeTurn(cleanedInput, sourceDetail: 'local-fallback');
    }

    final parsed = _parseAiCandidates(rawReply, scope: scope);
    if (parsed == null) {
      return observeTurn(cleanedInput, sourceDetail: 'local-fallback');
    }
    if (parsed.isEmpty) {
      return const JuneMemoryFormationResult(usedAi: true);
    }

    final res = _integrateCandidates(
      bucket,
      parsed,
      nowMs: _nowMs(),
      usedAi: true,
    );
    if (res.changed) {
      await _saveBucket(scope, bucket);
    }
    return res;
  }

  /// Runs AI-assisted consolidation (duplicate merging + associative linking)
  /// strictly inside [activeIdentityScope], falling back to local lifecycle
  /// maintenance when offline.
  Future<JuneMemoryLifecycleReport> consolidateWithAi() async {
    final baseReport = await runLifecycleMaintenance();
    final provider = _aiProvider;
    if (provider == null || !provider.isAvailable) return baseReport;

    final scope = activeIdentityScope;
    final bucket = _loadBucket(scope);
    if (bucket.active.length < 2) return baseReport;

    final validIds = bucket.active.map((e) => e.id).toSet();
    final summary = bucket.active
        .take(30)
        .map(
          (e) =>
              '{"id":"${e.id}","cat":"${e.category.name}","text":"${cleanText(e.text, maxLen: 120).replaceAll('"', "'")}"}',
        )
        .join('\n');

    final rawReply = await provider.complete(
      systemInstruction:
          'You analyze memories to find associative links and safe duplicate '
          'merges. Return ONLY JSON: '
          '{"links":[{"from":"id","to":"id","type":"relatedTo|projectTopic|decisionToOutcome|preferenceToContext|contradicts","strength":0.0..1.0,"reason":"short"}]}. '
          'Only reference IDs given in the input.',
      userPrompt: 'Memories:\n$summary',
    );
    if (rawReply == null) return baseReport;

    final decoded = _decodeJsonLoose(rawReply);
    if (decoded is! Map || decoded['links'] is! List) return baseReport;

    final now = _nowMs();
    var addedLinks = 0;
    for (final raw in decoded['links'] as List) {
      if (raw is! Map) continue;
      final fromId = raw['from'];
      final toId = raw['to'];
      if (fromId is! String || toId is! String) continue;
      if (fromId == toId ||
          !validIds.contains(fromId) ||
          !validIds.contains(toId)) {
        continue;
      }
      final typeStr = raw['type'] is String ? raw['type'] as String : '';
      final type = _parseEnum(
        JuneMemoryRelationType.values,
        typeStr,
        JuneMemoryRelationType.relatedTo,
      );
      if (type == JuneMemoryRelationType.supersedes) continue;
      final strength = raw['strength'] is num
          ? (raw['strength'] as num).toDouble().clamp(0.3, 0.95)
          : 0.65;
      final reason = raw['reason'] is String
          ? cleanText(raw['reason'] as String, maxLen: 80)
          : 'ai-consolidated';

      final fIdx = bucket.active.indexWhere((e) => e.id == fromId);
      final tIdx = bucket.active.indexWhere((e) => e.id == toId);
      if (fIdx < 0 || tIdx < 0) continue;

      final fRel = JuneMemoryRelation(
        targetId: toId,
        type: type,
        strength: strength,
        reason: reason,
        createdAtMs: now,
      );
      final tRel = JuneMemoryRelation(
        targetId: fromId,
        type: type,
        strength: strength,
        reason: reason,
        createdAtMs: now,
      );
      bucket.active[fIdx] = bucket.active[fIdx].copyWith(
        relations: JuneMemoryAssociator.mergeRelations(
          bucket.active[fIdx].relations,
          <JuneMemoryRelation>[fRel],
        ),
      );
      bucket.active[tIdx] = bucket.active[tIdx].copyWith(
        relations: JuneMemoryAssociator.mergeRelations(
          bucket.active[tIdx].relations,
          <JuneMemoryRelation>[tRel],
        ),
      );
      addedLinks++;
    }

    if (addedLinks > 0) {
      await _saveBucket(scope, bucket);
    }
    return JuneMemoryLifecycleReport(
      mergedDuplicates: baseReport.mergedDuplicates,
      archivedExpired: baseReport.archivedExpired,
      archivedStale: baseReport.archivedStale,
      prunedLowValue: baseReport.prunedLowValue,
      linksUpdated: baseReport.linksUpdated + addedLinks,
      migratedFromV1: baseReport.migratedFromV1,
      droppedMalformed: baseReport.droppedMalformed,
    );
  }

  /// Runs offline lifecycle maintenance: migration persist, deduplication,
  /// expiration, stale archival, low-value pruning, and associative link sync.
  Future<JuneMemoryLifecycleReport> runLifecycleMaintenance({int? nowMs}) async {
    final scope = activeIdentityScope;
    final now = nowMs ?? _nowMs();
    final bucket = _loadBucket(scope);

    final expStats = _evictExpiredAndStale(bucket, now);
    final merged = _consolidateDuplicates(bucket, now);
    final linksUpdated = _rebuildAllRelations(bucket.active, nowMs: now);
    _scrubDanglingLinks(
      bucket.active,
      <String>{
        for (final a in bucket.archived) a.id,
        for (final s in bucket.superseded) s.id,
      },
    );

    final dirty =
        bucket.migratedFromV1 ||
        expStats.expired > 0 ||
        expStats.stale > 0 ||
        expStats.pruned > 0 ||
        merged > 0 ||
        linksUpdated > 0;
    if (dirty) {
      await _saveBucket(scope, bucket);
    }

    return JuneMemoryLifecycleReport(
      mergedDuplicates: merged,
      archivedExpired: expStats.expired,
      archivedStale: expStats.stale,
      prunedLowValue: expStats.pruned,
      linksUpdated: linksUpdated,
      migratedFromV1: bucket.migratedFromV1,
      droppedMalformed: bucket.droppedMalformed,
    );
  }

  // -------------------------------------------------------------------
  // Internal pipeline helpers.
  // -------------------------------------------------------------------

  JuneMemoryFormationResult _integrateCandidates(
    _ScopeMemoryBucket bucket,
    List<JuneMemoryCandidate> candidates, {
    required int nowMs,
    List<String> initialRejected = const <String>[],
    required bool usedAi,
  }) {
    final created = <JuneMemoryEntry>[];
    final updated = <JuneMemoryEntry>[];
    final contradictions = <({JuneMemoryEntry a, JuneMemoryEntry b})>[];
    final rejected = List<String>.of(initialRejected);
    final scope = activeIdentityScope;

    for (final cand in candidates) {
      final cleanContent = cleanText(cand.content);
      if (cleanContent.isEmpty || isSecretText(cleanContent)) {
        rejected.add('secret-or-empty');
        continue;
      }

      // Check existing memories for exact/near duplicate or contradiction.
      var matchedDupIdx = -1;
      var bestDupSim = 0.0;
      String? contradictionReason;
      var contradictionIdx = -1;

      final candNorm = JuneMemorySimilarity.normalizeForCompare(cleanContent);
      final candNeg = JuneMemorySimilarity.isNegativePolarity(cleanContent);

      for (var i = 0; i < bucket.active.length; i++) {
        final existing = bucket.active[i];
        final exNorm = JuneMemorySimilarity.normalizeForCompare(existing.text);
        if (exNorm == candNorm) {
          matchedDupIdx = i;
          bestDupSim = 1.0;
          break;
        }
        final conflict = JuneMemorySimilarity.detectContradiction(
          existing.text,
          cleanContent,
        );
        if (conflict != null) {
          contradictionReason = conflict;
          contradictionIdx = i;
          continue;
        }
        final exNeg = JuneMemorySimilarity.isNegativePolarity(existing.text);
        if (exNeg == candNeg) {
          final tokSim = JuneMemorySimilarity.jaccard(
            JuneMemorySimilarity.stemmedTokenSet(existing.text),
            JuneMemorySimilarity.stemmedTokenSet(cleanContent),
          );
          final triSim = JuneMemorySimilarity.cosineSets(
            JuneMemorySimilarity.trigrams(exNorm),
            JuneMemorySimilarity.trigrams(candNorm),
          );
          if ((tokSim >= 0.78 || triSim >= 0.86) && tokSim > bestDupSim) {
            bestDupSim = math.max(tokSim, triSim);
            matchedDupIdx = i;
          }
        }
      }

      // Case 1: duplicate / near-duplicate -> reinforce & update existing entry.
      if (matchedDupIdx >= 0) {
        final existing = bucket.active[matchedDupIdx];
        final canPromote =
            !cand.isHedged &&
            cand.confidence >= 0.75 &&
            existing.status == JuneMemoryStatus.active;
        final nextConf = existing.isUncertain && cand.isHedged
            ? existing.confidence
            : (canPromote
                  ? math.max(existing.confidence, math.min(0.92, cand.confidence + 0.03))
                  : math.max(existing.confidence, cand.confidence));
        final ttl = JuneMemoryExtractor.retentionTtlMs(existing.retention);
        final nextTopics = <String>{...existing.topics, ...cand.topics}.toList();
        final nextHistory = existing.text == cleanContent
            ? existing.history
            : _appendHistory(existing.history, existing.text);
        final merged = existing.copyWith(
          text: cleanContent.length > existing.text.length && !cand.isHedged
              ? cleanContent
              : existing.text,
          updatedAtMs: nowMs,
          confidence: nextConf,
          importance: math.max(existing.importance, cand.importance),
          expiresAtMs: ttl == null ? null : nowMs + ttl,
          topics: nextTopics.length > 8 ? nextTopics.sublist(0, 8) : nextTopics,
          history: nextHistory,
        );
        bucket.active[matchedDupIdx] = merged;
        updated.add(merged);
        continue;
      }

      // Case 2: explicit correction contradicting an existing entry -> supersede.
      if (contradictionIdx >= 0 && cand.isExplicitCorrection) {
        final old = bucket.active[contradictionIdx];
        final corrected = _applyCorrectionRecord(
          bucket,
          old,
          cleanContent,
          nowMs: nowMs,
          category: cand.category,
          confidence: cand.isHedged ? math.min(cand.confidence, 0.50) : 0.90,
          source: cand.source,
          sourceDetail: cand.sourceDetail,
        );
        bucket.active[contradictionIdx] = corrected;
        _scrubDanglingLinks(bucket.active, <String>{old.id});
        _rebuildRelationsFor(bucket.active, corrected.id, nowMs: nowMs);
        updated.add(corrected);
        continue;
      }

      // Ensure room in active bucket (archive expired/stale/lowest-value non-permanent).
      if (bucket.active.length >= maxMemories) {
        _evictExpiredAndStale(bucket, nowMs, makeRoom: true);
      }
      if (bucket.active.length >= maxMemories) {
        rejected.add('full');
        continue;
      }

      final ttl = JuneMemoryExtractor.retentionTtlMs(cand.retention);
      final status = (cand.isHedged || cand.confidence < 0.60)
          ? JuneMemoryStatus.uncertain
          : JuneMemoryStatus.active;
      final newEntry = JuneMemoryEntry(
        id: _nextId(nowMs),
        text: cleanContent,
        category: cand.category,
        atMs: nowMs,
        updatedAtMs: nowMs,
        confidence: cand.confidence.clamp(0.0, 1.0),
        importance: cand.importance.clamp(0.0, 1.0),
        source: cand.source,
        sourceDetail: cand.sourceDetail,
        identityScope: scope,
        retention: scope == 'guest' ? JuneMemoryRetention.ephemeral : cand.retention,
        status: status,
        expiresAtMs: ttl == null ? null : nowMs + ttl,
        topics: cand.topics.isNotEmpty
            ? cand.topics
            : JuneMemorySimilarity.extractTopics(cleanContent),
      );

      final conflicts = _attachNewEntryWithLinks(bucket, newEntry, nowMs: nowMs);
      final stored = bucket.active.last;
      created.add(stored);
      for (final c in conflicts) {
        contradictions.add((a: c, b: stored));
      }
      // Explicitly retain note if contradiction reason was detected above even
      // when link merging capped out.
      if (contradictionReason != null &&
          contradictionIdx >= 0 &&
          conflicts.isEmpty &&
          contradictionIdx < bucket.active.length) {
        contradictions.add((a: bucket.active[contradictionIdx], b: stored));
      }
    }

    return JuneMemoryFormationResult(
      created: created,
      updated: updated,
      contradictions: contradictions,
      rejectedReasons: rejected,
      usedAi: usedAi,
    );
  }

  JuneMemoryEntry _applyCorrectionRecord(
    _ScopeMemoryBucket bucket,
    JuneMemoryEntry old,
    String newText, {
    required int nowMs,
    JuneMemoryCategory? category,
    double? confidence,
    JuneMemorySource source = JuneMemorySource.systemCorrection,
    String sourceDetail = 'user-correction',
  }) {
    final archivedOld = old.copyWith(
      status: JuneMemoryStatus.superseded,
      supersededById: old.id, // replaced below with new id
      updatedAtMs: nowMs,
    );
    final newId = _nextId(nowMs);
    bucket.superseded.add(archivedOld.copyWith(supersededById: newId));
    final supLink = JuneMemoryRelation(
      targetId: old.id,
      type: JuneMemoryRelationType.supersedes,
      strength: 1.0,
      reason: 'corrected previous memory',
      createdAtMs: nowMs,
    );
    final ret = old.identityScope == 'guest'
        ? JuneMemoryRetention.ephemeral
        : old.retention;
    final ttl = JuneMemoryExtractor.retentionTtlMs(ret);
    return JuneMemoryEntry(
      id: newId,
      text: newText,
      category: category ?? old.category,
      atMs: old.atMs,
      updatedAtMs: nowMs,
      confidence: (confidence ?? 0.95).clamp(0.0, 1.0),
      importance: math.max(old.importance, 0.85),
      source: source,
      sourceDetail: sourceDetail,
      identityScope: old.identityScope,
      retention: ret,
      relations: JuneMemoryAssociator.mergeRelations(
        old.relations.where((r) => r.type != JuneMemoryRelationType.contradicts).toList(),
        <JuneMemoryRelation>[supLink],
      ),
      lastRetrievedAtMs: old.lastRetrievedAtMs,
      retrievalCount: old.retrievalCount,
      status: JuneMemoryStatus.active,
      expiresAtMs: ttl == null ? null : nowMs + ttl,
      topics: JuneMemorySimilarity.extractTopics(newText),
      history: _appendHistory(old.history, old.text),
    );
  }

  /// Appends [entry] to `bucket.active` and creates bidirectional associative
  /// links with peers in the same scope. Returns any contradicting peers.
  List<JuneMemoryEntry> _attachNewEntryWithLinks(
    _ScopeMemoryBucket bucket,
    JuneMemoryEntry entry, {
    required int nowMs,
  }) {
    final inferred = JuneMemoryAssociator.inferRelations(
      entry,
      bucket.active,
      nowMs: nowMs,
    );
    final linkedEntry = entry.copyWith(
      relations: JuneMemoryAssociator.mergeRelations(entry.relations, inferred),
    );
    final conflicts = <JuneMemoryEntry>[];

    // Add reciprocal links to peers.
    for (final rel in inferred) {
      final idx = bucket.active.indexWhere((e) => e.id == rel.targetId);
      if (idx < 0) continue;
      final peer = bucket.active[idx];
      final reciprocal = JuneMemoryRelation(
        targetId: entry.id,
        type: rel.type,
        strength: rel.strength,
        reason: rel.reason,
        createdAtMs: nowMs,
      );
      var updatedPeer = peer.copyWith(
        relations: JuneMemoryAssociator.mergeRelations(
          peer.relations,
          <JuneMemoryRelation>[reciprocal],
        ),
      );
      if (rel.type == JuneMemoryRelationType.contradicts) {
        // Flag contradiction explicitly without deleting or overwriting old info.
        conflicts.add(updatedPeer);
      }
      bucket.active[idx] = updatedPeer;
    }

    // If a new non-explicit entry contradicts an established active memory,
    // keep the new entry flagged as uncertain until confirmed by the user.
    final finalEntry =
        (conflicts.isNotEmpty &&
            linkedEntry.source != JuneMemorySource.explicitUser &&
            linkedEntry.source != JuneMemorySource.systemCorrection)
        ? linkedEntry.copyWith(
            status: JuneMemoryStatus.uncertain,
            confidence: math.min(linkedEntry.confidence, 0.55),
          )
        : linkedEntry;

    bucket.active.add(finalEntry);
    return conflicts;
  }

  void _rebuildRelationsFor(
    List<JuneMemoryEntry> active,
    String targetId, {
    required int nowMs,
  }) {
    final idx = active.indexWhere((e) => e.id == targetId);
    if (idx < 0) return;
    final entry = active[idx];
    final keptManual = entry.relations
        .where((r) => r.type == JuneMemoryRelationType.supersedes)
        .toList();
    final inferred = JuneMemoryAssociator.inferRelations(
      entry,
      active,
      nowMs: nowMs,
    );
    active[idx] = entry.copyWith(
      relations: JuneMemoryAssociator.mergeRelations(keptManual, inferred),
    );
    // Keep reciprocal links consistent on peer entries in the same scope.
    for (final rel in inferred) {
      final pIdx = active.indexWhere((e) => e.id == rel.targetId);
      if (pIdx < 0) continue;
      final peer = active[pIdx];
      final recip = JuneMemoryRelation(
        targetId: entry.id,
        type: rel.type,
        strength: rel.strength,
        reason: rel.reason,
        createdAtMs: nowMs,
      );
      active[pIdx] = peer.copyWith(
        relations: JuneMemoryAssociator.mergeRelations(
          peer.relations,
          <JuneMemoryRelation>[recip],
        ),
      );
    }
  }

  int _rebuildAllRelations(
    List<JuneMemoryEntry> active, {
    required int nowMs,
  }) {
    var updated = 0;
    for (var i = 0; i < active.length; i++) {
      final entry = active[i];
      final keptManual = entry.relations
          .where((r) => r.type == JuneMemoryRelationType.supersedes)
          .toList();
      final inferred = JuneMemoryAssociator.inferRelations(
        entry,
        active,
        nowMs: nowMs,
      );
      final merged = JuneMemoryAssociator.mergeRelations(keptManual, inferred);
      if (merged.length != entry.relations.length) {
        active[i] = entry.copyWith(relations: merged);
        updated++;
      }
    }
    return updated;
  }

  int _consolidateDuplicates(_ScopeMemoryBucket bucket, int nowMs) {
    var mergedCount = 0;
    final removedIds = <String>{};
    for (var i = 0; i < bucket.active.length; i++) {
      final a = bucket.active[i];
      if (removedIds.contains(a.id)) continue;
      for (var j = i + 1; j < bucket.active.length; j++) {
        final b = bucket.active[j];
        if (removedIds.contains(b.id)) continue;
        if (JuneMemorySimilarity.detectContradiction(a.text, b.text) != null) {
          continue;
        }
        final polA = JuneMemorySimilarity.isNegativePolarity(a.text);
        final polB = JuneMemorySimilarity.isNegativePolarity(b.text);
        if (polA != polB) continue;
        final na = JuneMemorySimilarity.normalizeForCompare(a.text);
        final nb = JuneMemorySimilarity.normalizeForCompare(b.text);
        final isDup =
            na == nb ||
            JuneMemorySimilarity.jaccard(
                  JuneMemorySimilarity.stemmedTokenSet(a.text),
                  JuneMemorySimilarity.stemmedTokenSet(b.text),
                ) >=
                0.82;
        if (!isDup) continue;

        final keptText = b.text.length > a.text.length ? b.text : a.text;
        final hist = keptText == a.text
            ? _appendHistory(a.history, b.text)
            : _appendHistory(a.history, a.text);
        final merged = a.copyWith(
          text: keptText,
          atMs: math.min(a.atMs, b.atMs),
          updatedAtMs: math.max(a.effectiveUpdatedAtMs, b.effectiveUpdatedAtMs),
          confidence: a.isUncertain && b.isUncertain
              ? math.max(a.confidence, b.confidence)
              : math.max(
                  a.isUncertain ? 0.0 : a.confidence,
                  b.isUncertain ? 0.0 : b.confidence,
                ),
          importance: math.max(a.importance, b.importance),
          status:
              a.status == JuneMemoryStatus.active ||
                  b.status == JuneMemoryStatus.active
              ? JuneMemoryStatus.active
              : JuneMemoryStatus.uncertain,
          retrievalCount: a.retrievalCount + b.retrievalCount,
          lastRetrievedAtMs: math.max(a.lastRetrievedAtMs, b.lastRetrievedAtMs),
          topics: <String>{...a.topics, ...b.topics}.take(8).toList(),
          relations: JuneMemoryAssociator.mergeRelations(a.relations, b.relations),
          history: hist,
        );
        bucket.active[i] = merged;
        removedIds.add(b.id);
        mergedCount++;
      }
    }
    if (removedIds.isNotEmpty) {
      bucket.active.removeWhere((e) => removedIds.contains(e.id));
      _scrubDanglingLinks(bucket.active, removedIds);
    }
    return mergedCount;
  }

  ({int expired, int stale, int pruned}) _evictExpiredAndStale(
    _ScopeMemoryBucket bucket,
    int nowMs, {
    bool makeRoom = false,
  }) {
    var expired = 0;
    var stale = 0;
    var pruned = 0;
    final movedIds = <String>{};

    bucket.active.removeWhere((e) {
      if (e.retention == JuneMemoryRetention.permanent) return false;
      if (e.isExpiredAt(nowMs)) {
        bucket.archived.add(e.copyWith(status: JuneMemoryStatus.archived));
        movedIds.add(e.id);
        expired++;
        return true;
      }
      // Low-confidence unretrieved memories older than 14 days are archived.
      final ageMs = nowMs - e.effectiveUpdatedAtMs;
      if (e.status == JuneMemoryStatus.uncertain &&
          e.retrievalCount == 0 &&
          ageMs >= const Duration(days: 14).inMilliseconds) {
        bucket.archived.add(e.copyWith(status: JuneMemoryStatus.archived));
        movedIds.add(e.id);
        stale++;
        return true;
      }
      return false;
    });

    if (makeRoom && bucket.active.length >= maxMemories) {
      // Only evict non-permanent memories automatically — never silently drop
      // explicit permanent user memories.
      final candidates = <({int idx, double utility})>[];
      for (var i = 0; i < bucket.active.length; i++) {
        final e = bucket.active[i];
        if (e.retention == JuneMemoryRetention.permanent) continue;
        final recency = JuneMemoryAssociator._recencyFactor(
          e.effectiveUpdatedAtMs,
          nowMs,
        );
        final utility = 0.45 * e.importance + 0.30 * e.confidence + 0.25 * recency;
        candidates.add((idx: i, utility: utility));
      }
      if (candidates.isNotEmpty) {
        candidates.sort((a, b) => a.utility.compareTo(b.utility));
        final victim = bucket.active.removeAt(candidates.first.idx);
        bucket.archived.add(victim.copyWith(status: JuneMemoryStatus.archived));
        movedIds.add(victim.id);
        pruned++;
      }
    }

    if (movedIds.isNotEmpty) {
      _scrubDanglingLinks(bucket.active, movedIds);
    }
    return (expired: expired, stale: stale, pruned: pruned);
  }

  void _scrubDanglingLinks(List<JuneMemoryEntry> entries, Set<String> deadIds) {
    if (deadIds.isEmpty) return;
    for (var i = 0; i < entries.length; i++) {
      final e = entries[i];
      if (!e.relations.any((r) => deadIds.contains(r.targetId))) continue;
      entries[i] = e.copyWith(
        relations: e.relations
            .where((r) => !deadIds.contains(r.targetId))
            .toList(),
      );
    }
  }

  List<JuneMemoryCandidate>? _parseAiCandidates(
    String rawReply, {
    required String scope,
  }) {
    final decoded = _decodeJsonLoose(rawReply);
    if (decoded is! List) return null;
    final out = <JuneMemoryCandidate>[];
    for (final item in decoded) {
      if (item is! Map) continue;
      final content = cleanText(item['content'] as String?, maxLen: 240);
      if (content.isEmpty || isSecretText(content)) continue;
      final category = _parseEnum(
        JuneMemoryCategory.values,
        item['category'] is String ? item['category'] as String : '',
        JuneMemoryExtractor.inferCategory(content),
      );
      final retention = scope == 'guest'
          ? JuneMemoryRetention.ephemeral
          : _parseEnum(
              JuneMemoryRetention.values,
              item['retention'] is String ? item['retention'] as String : '',
              JuneMemoryExtractor.defaultRetention(
                category,
                identityScope: scope,
              ),
            );
      final rawImp = item['importance'];
      final importance = rawImp is num && rawImp.isFinite
          ? rawImp.toDouble().clamp(0.0, 1.0)
          : 0.65;
      final rawConf = item['confidence'];
      // Cap AI-extracted confidence at 0.85 so inferences are never treated as
      // 0.95 explicit user statements.
      final hedged = item['hedged'] == true;
      final confidence = rawConf is num && rawConf.isFinite
          ? rawConf.toDouble().clamp(0.0, hedged ? 0.50 : 0.85)
          : (hedged ? 0.45 : 0.72);
      if (importance < 0.42) continue;

      final ttl = JuneMemoryExtractor.retentionTtlMs(retention);
      out.add(
        JuneMemoryCandidate(
          content: content,
          category: category,
          importance: importance,
          confidence: confidence,
          retention: retention,
          source: JuneMemorySource.aiExtracted,
          sourceDetail: 'gemini-extract',
          topics: JuneMemorySimilarity.extractTopics(content),
          isHedged: hedged,
          expectedLongevityDays: ttl == null
              ? null
              : (ttl / Duration.millisecondsPerDay).round(),
        ),
      );
    }
    return out;
  }

  List<int> _matchIndicesByQuery(List<JuneMemoryEntry> active, String query) {
    final qToks = JuneMemorySimilarity.stemmedTokenSet(query);
    if (qToks.isEmpty) {
      final ql = cleanText(query).toLowerCase();
      if (ql.isEmpty) return const <int>[];
      return <int>[
        for (var i = 0; i < active.length; i++)
          if (active[i].text.toLowerCase().contains(ql)) i,
      ];
    }
    final hits = <int>[];
    for (var i = 0; i < active.length; i++) {
      final eToks = JuneMemorySimilarity.stemmedTokenSet(active[i].text);
      if (qToks.any(eToks.contains) ||
          active[i].text.toLowerCase().contains(query.toLowerCase().trim())) {
        hits.add(i);
      }
    }
    return hits;
  }

  static List<String> _appendHistory(List<String> existing, String previous) {
    final cleaned = cleanText(previous);
    if (cleaned.isEmpty || isSecretText(cleaned)) return existing;
    if (existing.isNotEmpty && existing.last == cleaned) return existing;
    final next = <String>[...existing, cleaned];
    return next.length > maxHistoryPerEntry
        ? next.sublist(next.length - maxHistoryPerEntry)
        : next;
  }

  static dynamic _decodeJsonLoose(String raw) {
    var s = raw.trim();
    final fence = RegExp(
      r'^```[a-z]*\s*([\s\S]*?)\s*```$',
      caseSensitive: false,
    ).firstMatch(s);
    if (fence != null) s = fence.group(1)!.trim();
    try {
      return jsonDecode(s);
    } catch (_) {
      final firstArr = s.indexOf('[');
      final lastArr = s.lastIndexOf(']');
      final firstObj = s.indexOf('{');
      final lastObj = s.lastIndexOf('}');
      if (firstArr >= 0 &&
          lastArr > firstArr &&
          (firstObj < 0 || firstArr < firstObj)) {
        try {
          return jsonDecode(s.substring(firstArr, lastArr + 1));
        } catch (_) {}
      }
      if (firstObj >= 0 && lastObj > firstObj) {
        try {
          return jsonDecode(s.substring(firstObj, lastObj + 1));
        } catch (_) {}
      }
      return null;
    }
  }

  static String _formatEntryTag(JuneMemoryEntry e) {
    if (e.isUncertain) return '${e.text} (uncertain — please confirm)';
    if (e.hasContradiction) return '${e.text} (conflicts with another note)';
    return e.text;
  }

  static String _relationLabel(JuneMemoryRelationType? t) => switch (t) {
    JuneMemoryRelationType.projectTopic => 'related project/topic',
    JuneMemoryRelationType.decisionToOutcome => 'decision/outcome link',
    JuneMemoryRelationType.preferenceToContext => 'preference context',
    JuneMemoryRelationType.contradicts => 'conflicting memory',
    JuneMemoryRelationType.supersedes => 'previous version',
    JuneMemoryRelationType.relatedTo || null => 'related memory',
  };
}

T _parseEnum<T extends Enum>(List<T> values, String name, T fallback) {
  for (final v in values) {
    if (v.name == name) return v;
  }
  return fallback;
}

String _legacyDeterministicId(String text, int atMs, int index) {
  // Deterministic 32-bit FNV-1a hash so repeated loads yield stable IDs.
  var hash = 0x811c9dc5;
  for (final code in text.codeUnits) {
    hash ^= code;
    hash = (hash * 0x01000193) & 0xffffffff;
  }
  return 'leg_${atMs}_${index}_${hash.toRadixString(16)}';
}
