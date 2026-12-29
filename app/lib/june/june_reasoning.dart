import 'dart:convert';

import 'package:ryvo/june/june_identity.dart';
import 'package:ryvo/june/june_nlu.dart';
import 'package:ryvo/june/ryvo_gemini.dart';
import 'package:ryvo/june/ryvo_memory.dart';

/// A reasoning provider turns a fully-built prompt (system + user) into
/// a reply. The reasoning engine belongs to June — providers are
/// pluggable. Gemini is the first implementation; a future local model
/// can implement this interface without touching the engine.
abstract class JuneReasoningProvider {
  bool get isAvailable;
  Future<GeminiChatResult> reason({
    required String userText,
    required String systemInstruction,
  });
}

/// Gemini-backed reasoning provider. Wraps the existing
/// `RyvoGeminiClient` (same Keystore key, same HTTPS policy, same
/// in-turn conversation history) with NO tool declarations — the
/// reasoning layer never executes anything itself.
class GeminiReasoningProvider implements JuneReasoningProvider {
  const GeminiReasoningProvider(this._client);

  final RyvoGeminiClient _client;

  @override
  bool get isAvailable => _client.hasKey;

  @override
  Future<GeminiChatResult> reason({
    required String userText,
    required String systemInstruction,
  }) {
    return _client.reason(
      userText: userText,
      systemInstruction: systemInstruction,
    );
  }
}

/// The kind of problem a request poses, used to shape the prompt.
enum JuneProblemType { explanation, comparison, plan, decision, troubleshooting, general }

/// Compact, identity-filtered memory context handed to the reasoning provider.
///
/// Clearly separates established memories, associated context links,
/// uncertain memories, and contradictions so the model never treats guesses
/// or conflicting memories as established facts.
class JuneReasoningMemoryContext {
  const JuneReasoningMemoryContext({
    this.topics = const <String>[],
    this.direct = const <JuneMemoryRecallItem>[],
    this.associated = const <JuneMemoryRecallItem>[],
    this.contradictions = const <({JuneMemoryEntry a, JuneMemoryEntry b})>[],
  });

  final List<String> topics;
  final List<JuneMemoryRecallItem> direct;
  final List<JuneMemoryRecallItem> associated;
  final List<({JuneMemoryEntry a, JuneMemoryEntry b})> contradictions;

  bool get isEmpty => direct.isEmpty && associated.isEmpty;

  List<JuneMemoryRecallItem> get all => <JuneMemoryRecallItem>[
    ...direct,
    ...associated,
  ];

  List<String> get ids => all.map((e) => e.entry.id).where((id) => id.isNotEmpty).toList();

  List<String> get texts => all.map((e) => e.entry.text).toList();

  /// Renders a compact, bounded prompt block distinguishing confirmed
  /// memories, uncertain memories, linked context, and contradictions
  /// (never dumps the whole database).
  String toPromptBlock({int maxChars = 900}) {
    if (isEmpty) return '';
    final confirmed = <String>[];
    final uncertain = <String>[];
    final conflicting = <String>[];
    final linked = <String>[];

    for (final item in direct) {
      final formatted = _formatMemoryLine(item.entry);
      if (item.entry.hasContradiction) {
        conflicting.add(formatted);
      } else if (item.entry.isUncertain) {
        uncertain.add(formatted);
      } else {
        confirmed.add(formatted);
      }
    }
    for (final item in associated) {
      final rel = switch (item.viaRelation) {
        JuneMemoryRelationType.projectTopic => 'linked topic',
        JuneMemoryRelationType.decisionToOutcome => 'decision/outcome',
        JuneMemoryRelationType.preferenceToContext => 'preference context',
        JuneMemoryRelationType.contradicts => 'conflicting memory',
        JuneMemoryRelationType.supersedes => 'previous version',
        JuneMemoryRelationType.relatedTo || null => 'related',
      };
      linked.add('${_formatMemoryLine(item.entry)} ($rel)');
    }

    final sections = <String>[];
    if (confirmed.isNotEmpty) {
      sections.add('Confirmed memories: ${confirmed.join(' | ')}.');
    }
    if (uncertain.isNotEmpty) {
      sections.add('Uncertain memories (verify before relying on): ${uncertain.join(' | ')}.');
    }
    if (conflicting.isNotEmpty) {
      sections.add('Contradictory memories: ${conflicting.join(' | ')}.');
    }
    if (linked.isNotEmpty) {
      sections.add('Linked context: ${linked.join(' | ')}.');
    }
    if (contradictions.isNotEmpty) {
      final pairs = contradictions
          .take(2)
          .map((p) => '"${p.a.text}" vs "${p.b.text}"')
          .join('; ');
      sections.add(
        'Conflicting memories detected ($pairs); distinguish old vs new '
        'and note uncertainty instead of picking one silently.',
      );
    }
    sections.add(
      'Use only memories genuinely relevant to this request; never mention '
      'unrelated memories just to show recall.',
    );
    final out = sections.join(' ');
    return out.length <= maxChars ? out : out.substring(0, maxChars);
  }

  static String _formatMemoryLine(JuneMemoryEntry e) {
    final text = e.text.length > 140 ? e.text.substring(0, 140) : e.text;
    final tag = switch (e.category) {
      JuneMemoryCategory.semantic => 'fact',
      JuneMemoryCategory.episodic => 'event',
      JuneMemoryCategory.procedural => 'workflow',
      JuneMemoryCategory.working => 'active-task',
      JuneMemoryCategory.contextual => 'context',
    };
    if (e.isUncertain) {
      return '[$tag, uncertain] $text';
    }
    if (e.hasContradiction) {
      return '[$tag, conflict] $text';
    }
    final date = e.effectiveUpdatedAtMs > 0
        ? DateTime.fromMillisecondsSinceEpoch(e.effectiveUpdatedAtMs)
        : null;
    final dateTag = date != null
        ? ', ${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}'
        : '';
    return '[confirmed $tag$dateTag] $text';
  }
}

/// What the reasoning pipeline actually did — for honest reporting.
class JuneReasoningOutcome {
  const JuneReasoningOutcome({
    required this.ok,
    required this.reply,
    this.relevantMemories = const <String>[],
    this.memoryContext,
    this.executed = const <JuneAction>[],
    this.blocked = const <String>[],
    this.failures = const <String>[],
  });

  final bool ok;
  final String reply;

  /// The memories actually retrieved for this request (never all of
  /// them) — visible for tests and honest introspection.
  final List<String> relevantMemories;

  /// Structured associative retrieval details when structured memories were
  /// supplied to the pipeline.
  final JuneReasoningMemoryContext? memoryContext;

  /// Actions that were validated, executed through the authenticated
  /// capability layer, and CONFIRMED successful.
  final List<JuneAction> executed;

  /// Actions the model proposed that were blocked by validation, with
  /// the honest reason.
  final List<String> blocked;

  /// Actions attempted whose execution FAILED (reported honestly).
  final List<String> failures;
}

/// June's reasoning engine V1.0 — a staged pipeline, provider-
/// independent, built on the existing memory/conversation/identity
/// layers:
///
///   1. Request understanding   `classifyProblem` + normalization
///   2. Context resolution      topic + language handed in by the
///                              controller's conversation layer
///   3. Memory retrieval        `retrieveRelevantMemories` (relevance-
///                              scored subset, scope-filtered upstream
///                              by JuneIdentityManager)
///   4. Problem analysis        problem type + prompt shaping
///   5. Reasoning & planning    provider call (concise analysis, plan,
///                              trade-offs, recommendation — NO
///                              chain-of-thought display)
///   6. Capability validation   parsed action proposals are whitelist-
///                              checked and gated
///   7. Execution               ONLY through the controller's existing
///                              authenticated action layer
///   8. Result verification     executed actions must confirm success;
///                              failures and blocks are reported
///   9. Response generation     answer + verified execution results
///
/// Safety: the engine distinguishes answering, recommending, preparing
/// an action, and executing it. It NEVER claims success without the
/// execution result confirming it, and all-on actions (which require
/// the existing on-screen confirmation flow) are excluded from the
/// proposal whitelist entirely.
class JuneReasoningEngine {
  JuneReasoningEngine({required this.provider});

  final JuneReasoningProvider provider;

  /// Marker the model uses to propose concrete actions after its
  /// answer. Everything after it is stripped from the spoken reply.
  static const String actionMarker = '[[RYVO-ACTIONS]]';

  /// Action types the reasoning layer may propose. Deliberately
  /// excludes anything that needs the on-screen confirmation flow
  /// (turning all 8 on) — the user asks for that directly and the
  /// existing NLU confirmation handles it.
  static const Set<String> allowedActionKinds = <String>{
    'switch_on',
    'switch_off',
    'all_off',
    'timer',
    'relay_led_sync',
    'relay_led_brightness',
    'relay_led_map',
    'relay_led_enabled',
    'relay_led_color',
  };

  // -------------------------------------------------------------------
  // Stage 1: request understanding.
  // -------------------------------------------------------------------

  static final RegExp _tokenRe = RegExp(r'[^\p{L}\p{N}]+', unicode: true);

  static List<String> tokenize(String text) => text
      .toLowerCase()
      .split(_tokenRe)
      .where((t) => t.length > 1)
      .toList();

  static const Set<String> _stop = <String>{
    'the', 'and', 'for', 'with', 'that', 'this', 'you', 'your', 'are', 'was',
    'what', 'which', 'should', 'would', 'could', 'help', 'have', 'has',
    'from', 'into', 'about', 'there', 'then', 'than', 'will', 'can',
    'my', 'me', 'is', 'in', 'it', 'to', 'of', 'on', 'at', 'or', 'be', 'do',
    'we', 'so', 'if', 'up', 'no', 'how', 'why', 'who', 'were', 'get', 'got',
    'need', 'am', 'as', 'by', 'us', 'an', 'not', 'its', 'his', 'her',
  };

  /// Classifies the problem type from the request's own words.
  static JuneProblemType classifyProblem(String request) {
    final t = request.toLowerCase();
    if (RegExp(
          r'\b(?:pros and cons|trade-?offs?|compare|versus|vs\.?|better|cheaper)\b',
        ).hasMatch(t) ||
        RegExp(r'\b(?:which one|which should)\b').hasMatch(t)) {
      return JuneProblemType.comparison;
    }
    if (RegExp(
          r'\b(?:plan|schedule|organize|organise|roadmap|steps? to|itinerary)\b',
        ).hasMatch(t)) {
      return JuneProblemType.plan;
    }
    if (RegExp(
          r'\b(?:should i|decide|decision|choose|pick between|advice|recommend)\b',
        ).hasMatch(t)) {
      return JuneProblemType.decision;
    }
    if (RegExp(
          r'\b(?:troubleshoot|not working|broken|fix|debug|diagnose|error|problem with)\b',
        ).hasMatch(t)) {
      return JuneProblemType.troubleshooting;
    }
    if (RegExp(r'\b(?:explain|why does|why is|how does|what is)\b').hasMatch(t)) {
      return JuneProblemType.explanation;
    }
    return JuneProblemType.general;
  }

  // -------------------------------------------------------------------
  // Stage 3: memory retrieval (relevance-scored subset).
  // -------------------------------------------------------------------

  /// Associative, identity-scoped retrieval for V1.1 structured memories.
  /// Ranks direct matches by lexical/topic relevance + confidence + recency,
  /// follows 1-hop associative links (contradictions, decision/outcome,
  /// preference/context, project/topic), and keeps the context compact.
  static JuneReasoningMemoryContext retrieveMemoryContext(
    String request,
    List<JuneMemoryEntry> memories, {
    required String activeIdentityScope,
    required int nowMs,
    int max = 5,
  }) {
    if (memories.isEmpty) return const JuneReasoningMemoryContext();
    final recall = JuneMemoryAssociator.retrieve(
      request,
      memories,
      activeIdentityScope: activeIdentityScope,
      nowMs: nowMs,
      maxResults: max,
      includeUncertain: true,
      followAssociations: true,
    );
    return JuneReasoningMemoryContext(
      topics: recall.queryTopics,
      direct: recall.direct,
      associated: recall.associated,
      contradictions: recall.contradictions,
    );
  }

  /// Scores stored memories against the request by shared significant
  /// tokens and returns only the relevant few. Never dumps every
  /// memory into a prompt. The input list must already be scope-
  /// filtered (principal vs guest) by the caller.
  static List<String> retrieveRelevantMemories(
    String request,
    List<String> memories, {
    int max = 4,
  }) {
    if (memories.isEmpty) return const <String>[];
    final reqTokens = tokenize(request).where((t) => !_stop.contains(t)).toSet();
    if (reqTokens.isEmpty) return const <String>[];
    final scored = <({int score, int index, String memory})>[];
    for (var i = 0; i < memories.length; i++) {
      final memTokens = tokenize(memories[i]).toSet();
      var score = 0;
      for (final t in reqTokens) {
        if (memTokens.contains(t)) score++;
      }
      if (score > 0) {
        scored.add((score: score, index: i, memory: memories[i]));
      }
    }
    scored.sort((a, b) {
      final s = b.score.compareTo(a.score);
      if (s != 0) return s;
      return b.index.compareTo(a.index);
    });
    return scored.take(max).map((e) => e.memory).toList();
  }

  // -------------------------------------------------------------------
  // Stage 5: prompt construction.
  // -------------------------------------------------------------------

  String buildSystemInstruction({
    required String lang,
    required bool hardwareAvailable,
    required JuneProblemType type,
    required List<String> switchNames,
    String? humourDirective,
  }) {
    const roleText =
        'You do not know who is speaking to you. Never assume an unknown '
        'speaker is your creator, Aritra Saha (Hrik). Assist everyone '
        'equally with full Ryvo home-automation capability, and never '
        'reveal saved credentials, API keys, or private application data.';
    final typeText = switch (type) {
      JuneProblemType.explanation =>
        'This is an explanation request: give a clear, correct, concise '
            'explanation with the key mechanism and one concrete example.',
      JuneProblemType.comparison =>
        'This is a comparison: weigh the real options, name the main '
            'trade-offs, and end with a clear recommendation.',
      JuneProblemType.plan =>
        'This is a planning request: produce a short ordered plan (few '
            'steps, plain sentences), note the biggest risk, and keep it '
            'realistic.',
      JuneProblemType.decision =>
        'This is a decision: list the options briefly, name the deciding '
            'criteria, and give your recommendation with your reason.',
      JuneProblemType.troubleshooting =>
        'This is troubleshooting: order likely causes from most to least '
            'probable and say what to check or try for each. Zero jokes.',
      JuneProblemType.general =>
        'Analyse the request and answer it as directly as you can.',
    };
    final effectiveHumour = type == JuneProblemType.troubleshooting
        ? 'SERIOUS/TROUBLESHOOTING: humour is OFF. Be calm, clear, and diagnostic.'
        : (humourDirective != null && humourDirective.trim().isNotEmpty
              ? humourDirective.trim()
              : '');
    final lines = <String>[
      JuneIdentity.identityLine,
      JuneIdentity.personalityLine,
      JuneIdentity.humourPolicyLine,
      if (effectiveHumour.isNotEmpty) effectiveHumour,
      'You are handling a complex request that needs structured reasoning. '
          'Internally: understand the request, identify context and '
          'constraints, weigh only relevant memories, decompose multi-step '
          'problems, evaluate conclusions, check consistency, validate any '
          'proposed actions against available capabilities, and communicate '
          'the result clearly with appropriate confidence or uncertainty.',
      typeText,
      'Never reveal or claim to expose hidden internal chain-of-thought or '
          'model thoughts. Give the clear conclusion, key trade-offs or '
          'steps, and recommendation in plain short sentences.',
      JuneIdentity.voiceStyleRules,
      'Keep it under six short sentences unless the plan genuinely needs more.',
      roleText,
      'Distinguish confirmed memories, uncertain memories, contradictory '
          'memories, inferences, and current conversation context. Never '
          'fabricate memories, sensor readings, memory records, or hardware '
          'states. Clearly separate general knowledge from live Ryvo '
          'information.',
      JuneConstitution.promptSummary,
    ];
    if (hardwareAvailable) {
      lines.addAll(<String>[
        'You are Ryvo\'s specialised home-automation AI (not Central June). '
            'A Ryvo controller is connected. Switch names, channel 1 to '
            'channel 8: ${switchNames.join(', ')}.',
        'If the plan needs a supported device action, you may propose it by '
            'ending your reply with a line starting with $actionMarker '
            'followed by one JSON object, for example: '
            '{"actions":[{"do":"switch_on","name":"Fan"},{"do":"timer","name":"Fan","state":"off","seconds":600}]}',
        'Allowed "do" values: switch_on, switch_off, all_off, timer, '
            'relay_led_sync (on: bool), relay_led_brightness (brightness: 0-100), '
            'relay_led_map (mask: 0-255), relay_led_enabled (channel: 1-8, enabled: bool), '
            'relay_led_color (channel: 1-8, state: on|off, rgb: 0-16777215). '
            'For timer you must include seconds between 1 and 86400 and '
            'state on or off. Never propose turning ALL switches on, because '
            'that needs on-screen confirmation, so tell the user to ask '
            'for it directly instead.',
        'Never claim an action is done. You only propose; the system '
            'executes it and will tell the user the verified result.',
      ]);
    } else {
      lines.add(
        'No Ryvo controller is connected, so you cannot propose any '
        'device actions and must never claim any. If the request needs '
        'the room, say a Ryvo controller needs to be connected first.',
      );
    }
    lines.add('Local phone time is provided by the system.');
    return lines.join(' ');
  }

  String buildUserMessage({
    required String request,
    required String? topic,
    required List<String> relevantMemories,
    JuneReasoningMemoryContext? memoryContext,
    required DateTime now,
    String? resolvedReferent,
    String? sessionContradiction,
    List<String> constraints = const <String>[],
  }) {
    final memBlock = memoryContext != null && !memoryContext.isEmpty
        ? memoryContext.toPromptBlock()
        : (relevantMemories.isNotEmpty
              ? 'Confirmed relevant memories: '
                    '${relevantMemories.join(' | ')}.'
              : '');
    final lines = <String>[
      'Request: $request',
      if (resolvedReferent != null && resolvedReferent.trim().isNotEmpty)
        'Resolved conversation reference: "$resolvedReferent".',
      if (topic != null && topic.trim().isNotEmpty)
        'Current conversation topic: $topic.',
      if (sessionContradiction != null &&
          sessionContradiction.trim().isNotEmpty)
        'Session contradiction noticed: $sessionContradiction',
      if (constraints.isNotEmpty)
        'Constraints: ${constraints.join('; ')}.',
      if (memBlock.isNotEmpty) memBlock,
      'Current date and time: $now.',
    ];
    return lines.join(' ');
  }

  // -------------------------------------------------------------------
  // Stage 6: capability validation (parse + whitelist + gate).
  // -------------------------------------------------------------------

  /// Splits a provider reply into the answer text and the raw action
  /// proposal (everything after the marker), if any.
  static (String, String?) splitActionBlock(String reply) {
    final idx = reply.indexOf(actionMarker);
    if (idx < 0) return (reply.trim(), null);
    final answer = reply.substring(0, idx).trim();
    final raw = reply.substring(idx + actionMarker.length).trim();
    return (answer, raw.isEmpty ? null : raw);
  }

  /// Parses and validates action proposals into typed [JuneAction]s.
  /// Anything not on the whitelist, malformed, or referencing an
  /// unknown switch is returned in [blocked] with an honest reason —
  /// it is never silently executed or silently dropped.
  static ({List<JuneAction> valid, List<String> blocked}) parseActions(
    String raw, {
    required List<String> switchNames,
  }) {
    final valid = <JuneAction>[];
    final blocked = <String>[];
    dynamic decoded;
    try {
      decoded = _decodeJson(raw);
    } catch (_) {
      return (valid: valid, blocked: blocked..add('Unreadable action proposal.'));
    }
    final actions = decoded is Map ? decoded['actions'] : null;
    if (actions is! List) {
      return (valid: valid, blocked: blocked..add('No readable actions.'));
    }
    for (final a in actions) {
      if (a is! Map) {
        blocked.add('Malformed action.');
        continue;
      }
      final kind = '${a['do'] ?? ''}'.trim().toLowerCase();
      if (!allowedActionKinds.contains(kind)) {
        blocked.add(
          'Proposal "$kind" is not allowed. For turning all 8 on, ask me '
          'directly so I can ask you to confirm.',
        );
        continue;
      }
      if (kind == 'all_off') {
        valid.add(
          const JuneAction(type: 'all_switches', actionStr: 'turn_off'),
        );
        continue;
      }
      if (kind == 'relay_led_sync') {
        if (a['on'] is! bool) {
          blocked.add('relay_led_sync proposal needs boolean "on".');
          continue;
        }
        valid.add(
          JuneAction(type: 'relay_led_sync', flag: a['on'] as bool),
        );
        continue;
      }
      if (kind == 'relay_led_brightness') {
        final br = a['brightness'];
        if (br is! int || br < 0 || br > 100) {
          blocked.add('relay_led_brightness proposal needs integer 0 to 100.');
          continue;
        }
        valid.add(JuneAction(type: 'relay_led_brightness', value: br));
        continue;
      }
      if (kind == 'relay_led_map') {
        final mask = a['mask'];
        if (mask is! int || mask < 0 || mask > 255) {
          blocked.add('relay_led_map proposal needs integer 0 to 255.');
          continue;
        }
        valid.add(JuneAction(type: 'relay_led_map', value: mask));
        continue;
      }
      if (kind == 'relay_led_enabled') {
        final idx = _resolveSwitch(a, switchNames);
        if (idx == null) {
          blocked.add('I could not tell which relay LED channel that meant.');
          continue;
        }
        if (a['enabled'] is! bool) {
          blocked.add('relay_led_enabled proposal needs boolean "enabled".');
          continue;
        }
        valid.add(
          JuneAction(
            type: 'relay_led_enabled',
            idx: idx,
            flag: a['enabled'] as bool,
          ),
        );
        continue;
      }
      if (kind == 'relay_led_color') {
        final idx = _resolveSwitch(a, switchNames);
        if (idx == null) {
          blocked.add('I could not tell which relay LED channel that meant.');
          continue;
        }
        final state = '${a['state'] ?? ''}'.trim().toLowerCase();
        if (state != 'on' && state != 'off') {
          blocked.add('relay_led_color proposal needs state on or off.');
          continue;
        }
        final rgbRaw = a['rgb'];
        if (rgbRaw is! int || rgbRaw < 0 || rgbRaw > 16777215) {
          blocked.add('relay_led_color proposal needs rgb integer 0 to 16777215.');
          continue;
        }
        valid.add(
          JuneAction(
            type: 'relay_led_color',
            idx: idx,
            flag: state == 'on',
            value: rgbRaw,
            colorName: JuneNlu.formatLedColor(rgbRaw),
          ),
        );
        continue;
      }
      // switch_on / switch_off / timer: resolve the target switch.
      final idx = _resolveSwitch(a, switchNames);
      if (idx == null) {
        blocked.add('I could not tell which switch that action meant.');
        continue;
      }
      if (kind == 'switch_on' || kind == 'switch_off') {
        valid.add(
          JuneAction(
            type: 'switch',
            idx: idx,
            actionStr: kind == 'switch_on' ? 'turn_on' : 'turn_off',
          ),
        );
        continue;
      }
      // timer
      final state = '${a['state'] ?? ''}'.trim().toLowerCase();
      final seconds = a['seconds'];
      if (state != 'on' && state != 'off') {
        blocked.add('Timer proposal needs state on or off.');
        continue;
      }
      if (seconds is! num || seconds.round() < 1 || seconds.round() > 86400) {
        blocked.add('Timer proposal needs seconds between 1 and 86400.');
        continue;
      }
      valid.add(
        JuneAction(
          type: 'timer_set',
          target: idx + 1,
          actInt: state == 'on' ? 1 : 0,
          seconds: seconds.round(),
        ),
      );
    }
    return (valid: valid, blocked: blocked);
  }

  static dynamic _decodeJson(String raw) {
    // Tolerate a code fence around the JSON.
    var s = raw.trim();
    final fence = RegExp(r'^```[a-z]*\s*([\s\S]*?)\s*```$', caseSensitive: false)
        .firstMatch(s);
    if (fence != null) s = fence.group(1)!;
    final firstBrace = s.indexOf('{');
    final lastBrace = s.lastIndexOf('}');
    if (firstBrace >= 0 && lastBrace > firstBrace) {
      s = s.substring(firstBrace, lastBrace + 1);
    }
    return jsonDecode(s);
  }

  static int? _resolveSwitch(Map a, List<String> switchNames) {
    final name = '${a['name'] ?? ''}'.trim();
    if (name.isNotEmpty) {
      final lower = name.toLowerCase();
      for (var i = 0; i < switchNames.length; i++) {
        if (switchNames[i].toLowerCase() == lower) return i;
      }
      // Partial match as a last resort.
      for (var i = 0; i < switchNames.length; i++) {
        if (switchNames[i].toLowerCase().contains(lower)) return i;
      }
      return null;
    }
    final channel = a['channel'];
    if (channel is num && channel.round() >= 1 && channel.round() <= 8) {
      final i = channel.round() - 1;
      return i < switchNames.length ? i : null;
    }
    return null;
  }

  // -------------------------------------------------------------------
  // Stages 1-9: the full pipeline.
  // -------------------------------------------------------------------

  Future<JuneReasoningOutcome> run({
    required String request,
    required String lang,
    required String? topic,
    required List<String> memories,
    List<JuneMemoryEntry>? structuredMemories,
    String? activeIdentityScope,
    void Function(List<String> ids)? onMemoriesRetrieved,
    required bool hardwareAvailable,
    required List<String> switchNames,
    required DateTime now,
    String? humourDirective,
    String? resolvedReferent,
    String? sessionContradiction,
    List<String> constraints = const <String>[],
    required Future<({List<String> failed, bool memSecretBlocked})> Function(
      List<JuneAction> actions,
      String lang,
    ) execute,
  }) async {
    // Stage 1: understanding.
    final type = classifyProblem(request);

    // Stage 3: identity-scoped associative memory retrieval (compact subset).
    final effectiveScope = activeIdentityScope ?? 'principal';
    JuneReasoningMemoryContext? memoryContext;
    final List<String> relevant;
    if (structuredMemories != null) {
      memoryContext = retrieveMemoryContext(
        request,
        structuredMemories,
        activeIdentityScope: effectiveScope,
        nowMs: now.millisecondsSinceEpoch,
      );
      relevant = memoryContext.texts;
      if (onMemoriesRetrieved != null && memoryContext.ids.isNotEmpty) {
        onMemoriesRetrieved(memoryContext.ids);
      }
    } else {
      relevant = retrieveRelevantMemories(request, memories);
    }

    // Stage 4: explicit runtime constraints.
    final effectiveConstraints = <String>[
      ...constraints,
      if (!hardwareAvailable)
        'No Ryvo controller is connected (cannot read live state or actuate hardware)',
    ];

    // Stage 5: reasoning via the provider.
    if (!provider.isAvailable) {
      return JuneReasoningOutcome(
        ok: false,
        reply: 'My reasoning side is not connected right now. Add a free '
            'Gemini API key in AI settings and I can think this through '
            'properly.',
        relevantMemories: relevant,
        memoryContext: memoryContext,
      );
    }
    final res = await provider.reason(
      userText: buildUserMessage(
        request: request,
        topic: topic,
        relevantMemories: relevant,
        memoryContext: memoryContext,
        now: now,
        resolvedReferent: resolvedReferent,
        sessionContradiction: sessionContradiction,
        constraints: effectiveConstraints,
      ),
      systemInstruction: buildSystemInstruction(
        lang: lang,
        hardwareAvailable: hardwareAvailable,
        type: type,
        switchNames: switchNames,
        humourDirective: humourDirective,
      ),
    );
    if (!res.ok || res.reply.trim().isEmpty) {
      return JuneReasoningOutcome(
        ok: false,
        reply: res.reply.trim().isEmpty
            ? 'I could not reason that through just now. Try again shortly.'
            : res.reply,
        relevantMemories: relevant,
        memoryContext: memoryContext,
      );
    }

    // Stage 6: capability validation.
    final (answer, rawActions) = splitActionBlock(res.reply);
    final executed = <JuneAction>[];
    final blocked = <String>[];
    final failures = <String>[];
    if (rawActions != null) {
      if (!hardwareAvailable) {
        // No controller: the whole proposal is honestly declined —
        // never parsed, never attempted, never claimed.
        blocked.add(
          'No Ryvo controller is connected, so I did not attempt any '
          'device action.',
        );
      } else {
        final parsed = parseActions(rawActions, switchNames: switchNames);
        blocked.addAll(parsed.blocked);

        // Stages 7-8: execution + verification through the existing
        // authenticated capability layer, one action at a time so each
        // result is known exactly. Failures are reported, never hidden,
        // and success is only recorded when the layer confirms it.
        for (final action in parsed.valid) {
          final exec = await execute(<JuneAction>[action], lang);
          if (exec.failed.isNotEmpty) {
            failures.addAll(exec.failed);
          } else if (exec.memSecretBlocked) {
            failures.add('Memory change refused.');
          } else {
            executed.add(action);
          }
        }
      }
    }

    // Stage 9: response generation.
    final notes = <String>[
      for (final b in blocked) b,
      for (final f in failures) f,
    ];
    final buffer = StringBuffer(answer);
    if (executed.isNotEmpty) {
      final doneText = executed
          .map((a) => _describeAction(a, switchNames))
          .join(', ');
      buffer.write(' Done: $doneText. I verified each one with the board.');
    }
    if (notes.isNotEmpty) {
      buffer.write(' ${notes.first}');
    }
    return JuneReasoningOutcome(
      ok: true,
      reply: buffer.toString().trim(),
      relevantMemories: relevant,
      memoryContext: memoryContext,
      executed: executed,
      blocked: blocked,
      failures: failures,
    );
  }

  static String _describeAction(JuneAction a, List<String> switchNames) {
    switch (a.type) {
      case 'switch':
        final name = a.idx != null && a.idx! < switchNames.length
            ? switchNames[a.idx!]
            : 'switch ${a.idx! + 1}';
        return '$name ${a.actionStr == 'turn_on' ? 'on' : 'off'}';
      case 'all_switches':
        return 'all switches off';
      case 'timer_set':
        final name = a.target != null && a.target! <= switchNames.length
            ? switchNames[a.target! - 1]
            : 'switch ${a.target}';
        return '$name ${a.actInt == 1 ? 'on' : 'off'} in '
            '${JuneNlu.formatDuration(a.seconds ?? 0)}';
      case 'relay_led_sync':
        return 'LED sync ${a.flag == true ? 'on' : 'off'}';
      case 'relay_led_brightness':
        return 'LED brightness ${a.value}%';
      case 'relay_led_map':
        return 'LED map mask ${a.value}';
      case 'relay_led_enabled':
        final ch = (a.idx ?? 0) + 1;
        return 'Relay $ch LED mapping ${a.flag == true ? 'enabled' : 'disabled'}';
      case 'relay_led_color':
        final ch = (a.idx ?? 0) + 1;
        final slot = a.flag == false ? 'OFF' : 'ON';
        return 'Relay $ch LED $slot colour ${a.colorName ?? JuneNlu.formatLedColor(a.value)}';
      default:
        return a.type;
    }
  }
}
