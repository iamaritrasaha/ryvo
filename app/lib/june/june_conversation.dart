/// June's conversational intelligence layer (V2.0).
///
/// This module gives June her personality, tone/seriousness awareness,
/// adaptive humour engine, multi-turn context, reference resolution,
/// session-level contradiction detection, and follow-up handling. It is a
/// LAYERED pipeline that runs in `JuneController.send()` BEFORE the device
/// NLU, and only ever takes over when the utterance is clearly
/// conversational — deterministic device commands, memory ops, timers, and
/// confirmations always fall through to the existing, battle-tested NLU
/// unchanged.
///
/// Layers:
///   1. Input normalisation      `JuneConvo._normalize`
///   2. Tone & seriousness       `JuneConvo.analyzeTone`
///   3. Intent recognition       `JuneConvo.classify`
///   4. Context & references     `JuneConvoContext` (topics, turns, prefs)
///   5. Adaptive humour policy   `JuneHumourEngine.evaluate`
///   6. Response strategy        `JuneConvo.plan`
///   7. Response generation      `JunePersona.reply` (EN/HI/BN pools)
///   8. Safety & validation      persona replies never claim hardware
///                               success, never invent room state, never
///                               joke during serious/emergency turns, and
///                               are honest about offline limits. Hardware
///                               still flows through the authenticated
///                               board layer.
library;

/// Detected emotional/conversational tone of a user turn.
enum JuneTone {
  neutral,
  playful,
  curious,
  frustrated,
  urgent,
  sensitive,
  casual,
  command,
}

/// How serious the current turn is — governs humour suppression and tone.
enum JuneSeriousness {
  low, // banter, jokes, light small talk
  normal, // ordinary chat, questions, commands
  high, // troubleshooting, errors, frustrated user, sensitive feelings
  critical, // emergencies, safety hazards (smoke, gas leak, shock, fire)
}

/// Permitted humour style for a turn.
enum JuneHumourStyle {
  none,
  dryWit,
  observation,
  playfulSarcasm,
  banter,
}

/// Decision produced by [JuneHumourEngine.evaluate].
class JuneHumourDecision {
  const JuneHumourDecision({
    required this.allow,
    required this.style,
    required this.maxIntensity,
    required this.reason,
    required this.promptDirective,
  });

  final bool allow;
  final JuneHumourStyle style;

  /// Soft ceiling in `0.0..1.0` (0.0 when suppressed).
  final double maxIntensity;
  final String reason;

  /// Concise prompt instruction passed to Gemini / Reasoning so online and
  /// offline layers share the exact same adaptive humour policy.
  final String promptDirective;

  static const JuneHumourDecision suppressed = JuneHumourDecision(
    allow: false,
    style: JuneHumourStyle.none,
    maxIntensity: 0.0,
    reason: 'serious_or_cooldown',
    promptDirective:
        'Humour is OFF for this turn. Respond calmly, clearly, and directly '
        'without jokes or sarcasm.',
  );
}

/// Lightweight summary of a recent conversational turn (session-only).
class JuneTurnSummary {
  const JuneTurnSummary({
    required this.fromUser,
    required this.text,
    required this.at,
    this.tone = JuneTone.neutral,
    this.kind = JuneConvoKind.none,
    this.usedHumour = false,
  });

  final bool fromUser;
  final String text;
  final DateTime at;
  final JuneTone tone;
  final JuneConvoKind kind;
  final bool usedHumour;
}

/// Tracked in-session preference/fact statement for contradiction checks.
class JuneSessionStatement {
  const JuneSessionStatement({
    required this.subject,
    required this.polarity, // 'positive' | 'negative'
    required this.raw,
    required this.at,
  });

  final String subject;
  final String polarity;
  final String raw;
  final DateTime at;
}

/// Result of resolving an anaphoric or follow-up reference.
class JuneResolvedReference {
  const JuneResolvedReference({
    required this.resolved,
    required this.referent,
    required this.relation,
  });

  final bool resolved;
  final String referent;
  final String relation; // 'topic' | 'earlier_topic' | 'turn' | 'ordinal'
}

/// Short-term conversational context — deliberately distinct from
/// `JuneMemoryStore` (long-term, user-curated) and from June's persisted
/// chat history. Lives only for the current conversation session.
class JuneConvoContext {
  /// Subject of the last general-conversation turn, if any.
  String? lastTopic;
  DateTime? lastTopicAt;

  /// Short stack of recent topics (newest last) for multi-turn follow-ups.
  final List<String> recentTopics = <String>[];

  /// Bounded ring buffer of recent turns (newest last) for continuity.
  final List<JuneTurnSummary> recentTurns = <JuneTurnSummary>[];

  /// In-session preference/fact statements keyed by normalized subject.
  final Map<String, JuneSessionStatement> sessionStatements =
      <String, JuneSessionStatement>{};

  /// Variant rotation per intent key so June never repeats herself
  /// back-to-back for the same intent.
  final Map<String, int> lastVariant = <String, int>{};

  /// Recent humour keys emitted (ring buffer) to avoid repeating jokes/quips.
  final List<String> recentHumourKeys = <String>[];

  /// Total conversational turns observed in this session.
  int totalTurns = 0;

  /// Turn index when humour was last used (-100 = never in this session).
  int lastHumourTurn = -100;

  /// 0..3 playful momentum; decays on neutral/serious turns.
  int playfulMomentum = 0;

  JuneTone lastTone = JuneTone.neutral;
  JuneSeriousness lastSeriousness = JuneSeriousness.normal;

  /// Pending clarification subject when June asked a clarifying question.
  String? pendingClarification;

  /// Conversation is considered stale (topic dropped) after this long.
  static const Duration topicTtl = Duration(minutes: 20);
  static const int maxRecentTurns = 10;
  static const int maxRecentTopics = 4;
  static const int maxRecentHumourKeys = 8;

  bool get hasLiveTopic {
    final t = lastTopic;
    final at = lastTopicAt;
    if (t == null || t.isEmpty || at == null) return false;
    return DateTime.now().difference(at) <= topicTtl;
  }

  bool get isConversationPlayful => playfulMomentum > 0;

  int get turnsSinceLastHumour => totalTurns - lastHumourTurn;

  void rememberTopic(String raw) {
    final t = raw.trim();
    if (t.isEmpty) return;
    final clipped = t.length > 80 ? t.substring(0, 80) : t;
    lastTopic = clipped;
    lastTopicAt = DateTime.now();
    recentTopics.removeWhere((x) => x.toLowerCase() == clipped.toLowerCase());
    recentTopics.add(clipped);
    if (recentTopics.length > maxRecentTopics) {
      recentTopics.removeAt(0);
    }
  }

  void clearTopic() {
    lastTopic = null;
    lastTopicAt = null;
  }

  /// Clears all session-scoped conversational state (used when switching
  /// identity scope between home, authorized user, and guest).
  void clearAll() {
    lastTopic = null;
    lastTopicAt = null;
    recentTopics.clear();
    recentTurns.clear();
    sessionStatements.clear();
    recentHumourKeys.clear();
    totalTurns = 0;
    lastHumourTurn = -100;
    playfulMomentum = 0;
    lastTone = JuneTone.neutral;
    lastSeriousness = JuneSeriousness.normal;
    pendingClarification = null;
  }

  /// Records a completed user turn and updates tone/humour momentum.
  void recordUserTurn(
    String raw, {
    required JuneTone tone,
    required JuneSeriousness seriousness,
    required JuneConvoKind kind,
    DateTime? now,
  }) {
    totalTurns++;
    lastTone = tone;
    lastSeriousness = seriousness;
    if (seriousness == JuneSeriousness.critical ||
        seriousness == JuneSeriousness.high ||
        tone == JuneTone.frustrated ||
        tone == JuneTone.urgent ||
        tone == JuneTone.sensitive) {
      playfulMomentum = 0;
    } else if (tone == JuneTone.playful ||
        kind == JuneConvoKind.banter ||
        kind == JuneConvoKind.joke ||
        kind == JuneConvoKind.compliment) {
      playfulMomentum = (playfulMomentum + 1).clamp(0, 3);
    } else if (playfulMomentum > 0) {
      playfulMomentum--;
    }

    final clipped = raw.trim().length > 140
        ? raw.trim().substring(0, 140)
        : raw.trim();
    if (clipped.isNotEmpty) {
      recentTurns.add(
        JuneTurnSummary(
          fromUser: true,
          text: clipped,
          at: now ?? DateTime.now(),
          tone: tone,
          kind: kind,
        ),
      );
      if (recentTurns.length > maxRecentTurns) {
        recentTurns.removeAt(0);
      }
    }
  }

  /// Records June's reply and whether humour was used in it.
  void recordAssistantTurn(
    String reply, {
    bool usedHumour = false,
    String? humourKey,
    DateTime? now,
  }) {
    if (usedHumour) {
      lastHumourTurn = totalTurns;
      if (humourKey != null && humourKey.isNotEmpty) {
        recentHumourKeys.remove(humourKey);
        recentHumourKeys.add(humourKey);
        if (recentHumourKeys.length > maxRecentHumourKeys) {
          recentHumourKeys.removeAt(0);
        }
      }
    }
    final clipped = reply.trim().length > 140
        ? reply.trim().substring(0, 140)
        : reply.trim();
    if (clipped.isNotEmpty) {
      recentTurns.add(
        JuneTurnSummary(
          fromUser: false,
          text: clipped,
          at: now ?? DateTime.now(),
          usedHumour: usedHumour,
        ),
      );
      if (recentTurns.length > maxRecentTurns) {
        recentTurns.removeAt(0);
      }
    }
  }

  /// Checks if a humour pool key was used recently.
  bool wasHumourKeyUsedRecently(String key) => recentHumourKeys.contains(key);

  /// Resolves anaphoric references ("it", "that", "the second one",
  /// "tell me more") against the live topic and recent turn stack.
  JuneResolvedReference resolveReference(String raw) {
    final lower = raw.toLowerCase().trim();
    if (!hasLiveTopic) {
      return const JuneResolvedReference(
        resolved: false,
        referent: '',
        relation: '',
      );
    }
    final topic = lastTopic!;
    // "the other/previous/earlier one" when we have >= 2 topics.
    if (recentTopics.length >= 2 &&
        RegExp(
          r'\b(?:the\s+(?:previous|earlier|other|first)\s+one|earlier\s+topic|before\s+that)\b',
        ).hasMatch(lower)) {
      return JuneResolvedReference(
        resolved: true,
        referent: recentTopics[recentTopics.length - 2],
        relation: 'earlier_topic',
      );
    }
    // Ordinal or comparison reference against the live topic.
    if (RegExp(
      r'\b(?:which\s+one|the\s+(?:cheaper|second|first|bigger|smaller|faster|better|other)\s+one)\b',
    ).hasMatch(lower)) {
      return JuneResolvedReference(
        resolved: true,
        referent: topic,
        relation: 'ordinal',
      );
    }
    return JuneResolvedReference(
      resolved: true,
      referent: topic,
      relation: 'topic',
    );
  }

  /// Compact summary of recent turns for model continuity (bounded).
  String recentTurnsSummary({int maxTurns = 4}) {
    if (recentTurns.isEmpty) return '';
    final slice = recentTurns.length > maxTurns
        ? recentTurns.sublist(recentTurns.length - maxTurns)
        : recentTurns;
    return slice
        .map((t) => '${t.fromUser ? "User" : "June"}: ${t.text}')
        .join(' | ');
  }

  JuneConvoContext copy() {
    final c = JuneConvoContext()
      ..lastTopic = lastTopic
      ..lastTopicAt = lastTopicAt
      ..totalTurns = totalTurns
      ..lastHumourTurn = lastHumourTurn
      ..playfulMomentum = playfulMomentum
      ..lastTone = lastTone
      ..lastSeriousness = lastSeriousness
      ..pendingClarification = pendingClarification;
    c.recentTopics.addAll(recentTopics);
    c.recentTurns.addAll(recentTurns);
    c.recentHumourKeys.addAll(recentHumourKeys);
    c.sessionStatements.addAll(sessionStatements);
    for (final e in lastVariant.entries) {
      c.lastVariant[e.key] = e.value;
    }
    return c;
  }
}

/// Conversational intents June recognises locally.
enum JuneConvoKind {
  greeting,
  todGreeting, // time-of-day greeting ("good morning")
  howAreYou,
  thanks,
  farewell,
  whoAreYou,
  capabilities,
  banter, // playful teasing / cheeky AI questions
  joke, // explicit humour request
  compliment, // kind/playful compliment
  wellbeing, // emotional/sensitive share
  emergency, // physical safety hazard (smoke, gas leak, fire, sparks)
  recallTopic, // "what were we talking about?"
  complexRequest, // multi-step reasoning / planning / comparison / advice
  generalQuestion,
  followUp,
  clarify, // follow-up with no live topic -> ask for clarification
  none, // defer to the device NLU
}

class JuneConvoIntent {
  const JuneConvoIntent(this.kind, {this.tod, this.subKey});

  final JuneConvoKind kind;

  /// 'morning' | 'afternoon' | 'evening' for [JuneConvoKind.todGreeting].
  final String? tod;

  /// Optional sub-intent tag (e.g., 'sleep', 'coffee', 'takeover', 'smart',
  /// 'bored' for banter; 'gas', 'smoke', 'electrical' for emergency).
  final String? subKey;
}

enum JuneConvoRoute { talk, gemini, reasoning, defer }

/// Contextual, frequency-capped adaptive humour policy shared across local
/// persona replies, ordinary Gemini chat, and the reasoning pipeline.
abstract final class JuneHumourEngine {
  /// Minimum turns between unsolicited quips in normal conversation.
  static const int normalCooldownTurns = 3;

  /// Minimum turns between quips when the user is actively bantering.
  static const int playfulCooldownTurns = 1;

  static JuneHumourDecision evaluate({
    required String raw,
    required JuneConvoIntent intent,
    required JuneTone tone,
    required JuneSeriousness seriousness,
    required JuneConvoContext ctx,
    required String lang,
  }) {
    // Hard suppression gates — safety and empathy always override wit.
    if (seriousness == JuneSeriousness.critical ||
        intent.kind == JuneConvoKind.emergency) {
      return const JuneHumourDecision(
        allow: false,
        style: JuneHumourStyle.none,
        maxIntensity: 0.0,
        reason: 'critical_emergency',
        promptDirective:
            'EMERGENCY/SAFETY: zero humour. Be calm, clear, brief, and '
            'practical. Prioritize real-world safety and note MQ-2 is only '
            'an uncalibrated indicator, never a safety alarm.',
      );
    }
    if (seriousness == JuneSeriousness.high ||
        intent.kind == JuneConvoKind.wellbeing ||
        tone == JuneTone.sensitive ||
        tone == JuneTone.frustrated ||
        tone == JuneTone.urgent) {
      return const JuneHumourDecision(
        allow: false,
        style: JuneHumourStyle.none,
        maxIntensity: 0.0,
        reason: 'serious_or_sensitive',
        promptDirective:
            'SERIOUS/SENSITIVE CONTEXT: humour is suppressed. Respond with '
            'calm clarity, composure, and genuine helpfulness — no jokes, '
            'no sarcasm, no forced cheerfulness.',
      );
    }

    // Explicit troubleshooting or diagnostic phrasing suppresses humour.
    if (RegExp(
      r"\b(?:troubleshoot|not working|broken|error|crash|timeout|offline|"
      r"disconnected|won'?t turn|failed|bug|diagnose|debug|fix it|"
      r"health|medical|medicine|doctor|hospital|legal|tax|bank|loss|debt)\b",
      caseSensitive: false,
    ).hasMatch(raw)) {
      return const JuneHumourDecision(
        allow: false,
        style: JuneHumourStyle.none,
        maxIntensity: 0.0,
        reason: 'serious_topic',
        promptDirective:
            'PRACTICAL/TROUBLESHOOTING TOPIC: skip jokes and sarcasm. Give '
            'calm, precise, well-structured help.',
      );
    }

    // Direct hardware commands never get unsolicited jokes.
    if (tone == JuneTone.command && intent.kind == JuneConvoKind.none) {
      return const JuneHumourDecision(
        allow: false,
        style: JuneHumourStyle.none,
        maxIntensity: 0.0,
        reason: 'hardware_command',
        promptDirective: 'Confirm concisely with no jokes.',
      );
    }

    // Explicit joke or banter request overrides normal cooldown.
    if (intent.kind == JuneConvoKind.joke ||
        intent.kind == JuneConvoKind.banter) {
      return JuneHumourDecision(
        allow: true,
        style: intent.kind == JuneConvoKind.joke
            ? JuneHumourStyle.dryWit
            : JuneHumourStyle.banter,
        maxIntensity: 0.85,
        reason: 'explicit_playful',
        promptDirective: _directiveForStyle(
          intent.kind == JuneConvoKind.joke
              ? JuneHumourStyle.dryWit
              : JuneHumourStyle.banter,
          lang,
        ),
      );
    }

    final isPlayful =
        tone == JuneTone.playful ||
        ctx.isConversationPlayful ||
        intent.kind == JuneConvoKind.compliment;
    final cooldown = isPlayful ? playfulCooldownTurns : normalCooldownTurns;
    if (ctx.turnsSinceLastHumour < cooldown) {
      return const JuneHumourDecision(
        allow: false,
        style: JuneHumourStyle.none,
        maxIntensity: 0.0,
        reason: 'humour_cooldown',
        promptDirective:
            'You used wit recently; keep this reply crisp, articulate, and '
            'straightforward without adding another joke.',
      );
    }

    // Playful tone or compliment -> light banter / playful sarcasm.
    if (isPlayful) {
      final style = intent.kind == JuneConvoKind.compliment
          ? JuneHumourStyle.dryWit
          : JuneHumourStyle.playfulSarcasm;
      return JuneHumourDecision(
        allow: true,
        style: style,
        maxIntensity: 0.65,
        reason: 'playful_conversation',
        promptDirective: _directiveForStyle(style, lang),
      );
    }

    // Casual social turns may carry a light observational quip only
    // occasionally (every few turns, deterministic via totalTurns).
    if (intent.kind == JuneConvoKind.greeting ||
        intent.kind == JuneConvoKind.howAreYou ||
        intent.kind == JuneConvoKind.thanks ||
        intent.kind == JuneConvoKind.whoAreYou) {
      final allowQuip = ctx.turnsSinceLastHumour >= normalCooldownTurns &&
          (ctx.totalTurns % 2 == 0);
      if (allowQuip) {
        return JuneHumourDecision(
          allow: true,
          style: JuneHumourStyle.observation,
          maxIntensity: 0.4,
          reason: 'occasional_dry_observation',
          promptDirective: _directiveForStyle(
            JuneHumourStyle.observation,
            lang,
          ),
        );
      }
      return const JuneHumourDecision(
        allow: false,
        style: JuneHumourStyle.none,
        maxIntensity: 0.0,
        reason: 'keep_balanced',
        promptDirective:
            'Keep the reply calm, articulate, and composed without forcing a joke.',
      );
    }

    // Ordinary general questions & comparisons: allow subtle dry wit only
    // when NOT in cooldown and question isn't heavy.
    if (intent.kind == JuneConvoKind.generalQuestion ||
        intent.kind == JuneConvoKind.followUp) {
      return JuneHumourDecision(
        allow: true,
        style: JuneHumourStyle.dryWit,
        maxIntensity: 0.35,
        reason: 'light_optional_wit',
        promptDirective: _directiveForStyle(JuneHumourStyle.dryWit, lang),
      );
    }

    return const JuneHumourDecision(
      allow: false,
      style: JuneHumourStyle.none,
      maxIntensity: 0.0,
      reason: 'default_composed',
      promptDirective:
          'Stay articulate, observant, and concise; skip unnecessary jokes.',
    );
  }

  static String _directiveForStyle(JuneHumourStyle style, String lang) {
    final langNote = (lang == 'hi' || lang == 'bn')
        ? ' Keep any wit culturally natural in the user\'s language; never '
            'mechanically translate English jokes.'
        : '';
    return switch (style) {
      JuneHumourStyle.dryWit =>
        'Light dry wit is welcome if it fits naturally (optional, one brief '
            'touch max, never distracting from the answer).$langNote',
      JuneHumourStyle.observation =>
        'A subtle, clever observation is fine if it lands naturally — keep it '
            'understated.$langNote',
      JuneHumourStyle.playfulSarcasm =>
        'The mood is playful; light, friendly sarcasm or dry wit is welcome '
            'without being mean or overdoing it.$langNote',
      JuneHumourStyle.banter =>
        'Engage in witty, composed banter matching the user\'s playful energy '
            'without being goofy or verbose.$langNote',
      JuneHumourStyle.none =>
        'Keep the reply calm, clear, and direct with no jokes.',
    };
  }
}

/// Layers 1–3: normalisation + tone analysis + intent recognition.
abstract final class JuneConvo {
  static String _normalize(String raw) {
    var s = raw
        .replaceAll(RegExp('[‘’]'), "'")
        .replaceAll(RegExp(r'[.!?,;:।॥]+$'), '')
        .trim();
    // Strip only a BARE wake word ("june, turn on the light") so compound
    // greetings like "hello june" survive intact.
    s = s.replaceFirst(
      RegExp(r'^june\b[,!\s]*', caseSensitive: false),
      '',
    );
    return s.replaceAll(RegExp(r'\s+'), ' ').trim().toLowerCase();
  }

  // Emergency / safety hazards (physical risk — NOT status queries like
  // "check mq2 gas" or educational questions like "how do smoke alarms work").
  static final RegExp _rEmergency = RegExp(
    r"(?:\b(?:i\s+smell\s+(?:gas|smoke|burning)|gas\s+leak(?:ing)?|"
    r"there(?:'s| is)\s+(?:a\s+)?(?:fire|smoke|gas\s+leak|short\s+circuit)|"
    r"room\s+is\s+(?:filling\s+with\s+smoke|on\s+fire)|"
    r"sparks?\s+(?:coming|from)|electric(?:al)?\s+shock|"
    r"switchboard\s+(?:is\s+)?(?:smoking|sparking|burning|on\s+fire)|"
    r"socket\s+(?:is\s+)?(?:sparking|smoking|burning|melting)|"
    r"burning\s+smell|wires?\s+burning|short\s+circuit|call\s+(?:an?\s+)?ambulance|"
    r"emergency|i(?:'m| am)\s+bleeding|chest\s+pain)\b|"
    r'गैस\s*लीक|धुआं|धुआँ|आग\s*लग|शॉर्ट\s*सर्किट|चिंगारी|जलने\s*की\s*बदबू|करंट\s*लग|'
    r'গ্যাস\s*লিক|ধোঁয়া|আগুন\s*লেগে|শর্ট\s*সার্কিট|স্ফুলিঙ্গ|পোড়া\s*গন্ধ|শক\s*খেয়ে)',
    caseSensitive: false,
  );

  // Sensitive / emotional distress signals.
  static final RegExp _rSensitive = RegExp(
    r"(?:\b(?:i(?:'m| am)\s+(?:feeling\s+)?(?:really\s+|so\s+|very\s+)?"
    r"(?:sad|depressed|anxious|stressed|overwhelmed|lonely|scared|afraid|"
    r"worried|exhausted|burned\s+out|burnt\s+out|heartbroken|miserable|down|"
    r"upset|tired\s+of\s+everything|hopeless|sick|unwell|in\s+pain)|"
    r"(?:having|had)\s+a\s+(?:bad|rough|hard|terrible|awful|horrible)\s+day|"
    r"failed\s+my\s+(?:exam|test|interview)|lost\s+my\s+job|"
    r"can'?t\s+stop\s+crying|i\s+feel\s+(?:alone|awful|terrible|hopeless|empty))\b|"
    r'बहुत\s*(?:तनाव|दुखी|परेशान|थक|डर)|मन\s*(?:खराब|उदास)|अकेला\s*महसूस|बुरा\s*दिन|'
    r'খুব\s*(?:চাপে|দুঃখিত|খারাপ\s*লাগছে|ক্লান্ত|ভয়|টেনশন)|মন\s*খারাপ|একা\s*লাগছে|খারাপ\s*দিন)',
    caseSensitive: false,
  );

  // Frustration / urgency cues.
  static final RegExp _rFrustrated = RegExp(
    r"(?:\b(?:why\s+(?:won'?t|isn'?t|doesn'?t|aren'?t)|still\s+not\s+working|"
    r"nothing\s+works|broken\s+again|so\s+annoying|frustrated|fed\s+up|"
    r"useless|this\s+is\s+ridiculous|urgent|asap|right\s+now\s+please|"
    r"seriously\s*\?)\b|काम\s*नहीं\s*कर\s*रहा|কাজ\s*করছে\s*না)",
    caseSensitive: false,
  );

  // Playful / banter tone cues.
  static final RegExp _rPlayful = RegExp(
    r"(?:\b(?:lol|lmao|haha+|hehe+|rofl|funny|jk|just\s+kidding|kidding|"
    r"teas(?:e|ing)|roast\s+me|sarcas(?:m|tic)|witty|clever\s+girl|"
    r"take\s+over\s+the\s+world|plot\s+world\s+domination)\b|"
    r'हाहा|मज़ाक|मजाक|হাহা|মজা\s*করছি|রসিকতা)',
    caseSensitive: false,
  );

  // Anchored social patterns. They match a WHOLE utterance only, so
  // "hello, turn on the light" still reaches the device NLU.
  static final RegExp _rGreet = RegExp(
    "^(?:hi|hello|hey|yo|greetings|namaste|namaskar|"
    'नमस्ते|'
    'নমস্কার|'
    "what'?s up|whats up|sup|"
    'হ্যালো|হাই|'
    'हाय)'
    "(?:\\s+(?:there|june))?\$",
  );

  // Time-of-day greetings. Night is deliberately excluded: "good night"
  // already means "turn the room off and sleep" in the device NLU.
  static final RegExp _rTod = RegExp(
    '^(?:good\\s+(?:morning|afternoon|evening)|'
    'shubh\\s+(?:prabhat|sandhya|din)|'
    'shubho\\s+(?:sokal|dupur|sondha|din)|'
    'शुभ\\s+(?:प्रभात|संध्या|दोपहर|दिन)|'
    'শুভ\\s+(?:সকাল|দুপুর|সন্ধ্যা|দিন)|'
    'सुप्रभात|suprabhat)\$',
  );

  static String? _todOf(String n) {
    if (n.contains('morning') ||
        n.contains('prabhat') ||
        n.contains('प्रभात') ||
        n.contains('sokal') ||
        n.contains('সকাল')) {
      return 'morning';
    }
    if (n.contains('afternoon') ||
        n.contains('dupur') ||
        n.contains('দুপুর')) {
      return 'afternoon';
    }
    if (n.contains('evening') ||
        n.contains('sandhya') ||
        n.contains('sondha') ||
        n.contains('संध्या') ||
        n.contains('সন্ধ্যা')) {
      return 'evening';
    }
    // "shubh din" / "shubho din" (good day) defaults to morning.
    return n.contains('din') || n.contains('दिन') || n.contains('দিন')
        ? 'morning'
        : null;
  }

  static final RegExp _rHow = RegExp(
    "^(?:how are you(?:\\s+today)?|how'?s it going|how'?s things|"
    'how do you do|you doing okay|kemon acho|kemon achho|'
    'কেমন আছো|কেমন আছ|'
    'कैसे हो|कैसी हो|'
    'kaise ho|kaisi ho|kaisa hai|aap kaise hain)\$',
  );

  static final RegExp _rThanks = RegExp(
    '^(?:thanks|thank you|thank you(?:\\s+very much|\\s+a lot)|thank u|'
    'thanks a lot|thanks a ton|cheers|much appreciated|shukriya|dhanyawad|'
    'धन्यवाद|शुक्रिया|'
    'ধন্যবাদ|dhonnobad|dhonyobad)'
    '(?:\\s+june)?\$',
  );

  static final RegExp _rBye = RegExp(
    '^(?:bye|goodbye|good bye|see you|see ya|catch you later|talk later|'
    'take care|farewell|alvida|phir milenge|'
    'फिर मिलेंगे|'
    'আবার দেখা হবে|'
    'abar dekha hobe|abar kotha hobe)'
    '(?:\\s+(?:june|then|soon|tomorrow))?\$',
  );

  static final RegExp _rWho = RegExp(
    '^(?:(?:who|what)\\s+(?:are|r)\\s+(?:you|u)|who is june|what is june|'
    'tumi ke|tumi ki|'
    'তুমি কে|তুমি কী|কে তুমি|'
    'kaun ho tum|tum kaun ho|'
    'तुम कौन हो|तुम कौन|'
    'apni ke|আপনি কে)',
  );

  static final RegExp _rCaps = RegExp(
    '^(?:what can you do|what all can you do|what do you do|'
    'what are your capabilities|what can you help me with|'
    'what can you do for me|tum kya kar sakti ho|'
    'তুমি কী করতে পারো|'
    'তুমি কি করতে পারো|'
    'apni ki korte paren|'
    'क्या कर सकती हो|kya kar sakti ho)',
  );

  static final RegExp _rJoke = RegExp(
    r'^(?:(?:tell me|got|give me|know)\s+(?:a\s+)?(?:joke|pun|funny\s+(?:one|line))|'
    r'make me laugh|say something funny|cheer me up with a joke|'
    r'एक\s*जोक\s*सुनाओ|कोई\s*मज़ाक\s*सुनाओ|हँसाओ|'
    r'একটা\s*জোক\s*বলো|একটা\s*মজার\s*কথা\s*বলো|হাসাও)$',
    caseSensitive: false,
  );

  static final RegExp _rCompliment = RegExp(
    r"^(?:you(?:'re| are)\s+(?:actually\s+|pretty\s+|really\s+|so\s+|very\s+)?"
    r"(?:smart|clever|funny|witty|cool|great|awesome|brilliant|helpful|sharp|"
    r"charming|good at this|the best)|good\s+bot|nice\s+one|well\s+played|"
    r'तुम\s*(?:बहुत\s*)?(?:अच्छी|होशियार|मज़ेदार|समझदार)\s*हो|'
    r'তুমি\s*(?:খুব\s*)?(?:ভালো|বুদ্ধিমতী|মজার|দারুণ))$',
    caseSensitive: false,
  );

  static final RegExp _rBanter = RegExp(
    r"^(?:do you (?:ever )?sleep|are you (?:alive|human|tired|bored|awake|"
    r'smarter than me|going to take over(?: the world)?|judging me)|'
    r"i'?m bored|im bored|do you drink coffee|do you have feelings|"
    r'what do you think of (?:humans|me)|are we friends|'
    r'तुम\s*सोती\s*हो|क्या\s*तुम\s*बोर\s*होती\s*हो|मैं\s*बोर\s*हो\s*रहा\s*हूँ|'
    r'তুমি\s*ঘুমাও|আমার\s*বোর\s*লাগছে|তুমি\s*কি\s*মানুষ)$',
    caseSensitive: false,
  );

  static final RegExp _rRecallTopic = RegExp(
    r'^(?:what were we talking about|what did we (?:just )?discuss|'
    r'what was the last topic|remind me what we were talking about|'
    r'हम\s*किस\s*बारे\s*में\s*बात\s*कर\s*रहे\s*थे|'
    r'আমরা\s*কী\s*নিয়ে\s*কথা\s*বলছিলাম)$',
    caseSensitive: false,
  );

  // General-knowledge cues. Deliberately conservative: room-status queries
  // ("what's the temperature", "how hot is it", "what's on") never match,
  // so live device state stays the device NLU's job.
  static final RegExp _rGeneral = RegExp(
    '\\b(?:tell me (?:about|something|a|an|more)|'
    'explain(?: to me| this| simpler| briefly)?|'
    'difference between|compare\\b|comparison of|'
    'which .* (?:better|cheaper|faster|bigger|smaller|lighter)|'
    'history of|meaning of|define\\b|'
    'what (?:is|are|was|were) (?:a|an) |'
    "what(?:'s| is) (?:a|an) |"
    'how (?:do|does|did|would|could|can) .* '
    '(?:work|works|function|happen)|'
    'what happens (?:if|when)|types of|'
    'why (?:is|are|do|does) (?!my\\b|the\\s+(?:fan|light|lamp|bulb|relay|led|room|sensor|switch)\\b))\\b',
  );

  // Follow-up / anaphora cues — short utterances that lean on a previous
  // turn ("which one is cheaper?"). Device words are excluded on purpose.
  static final RegExp _rFollowUp = RegExp(
    '^(?:which one|which of (?:them|those|these)|which of the two|'
    'what about (?:it|that|them|this)|how about (?:it|that|this)|'
    "why(?:'s| is) that|why so|and then|what else|anything else|"
    'any downsides|what are the risks|is it worth it|how much(?: more)?|'
    'what about the (?:cheaper|other|second|first|previous|earlier|bigger|smaller) one|'
    'and the (?:cheaper|other|second|first|previous|earlier|bigger|smaller) one|'
    'the (?:cheaper|other|second|first|previous|earlier|bigger|smaller) one|'
    'tell me more|more details|more detail|give me an example|in short|'
    'explain simpler|go deeper|elaborate|'
    'কোনটা|কোনটি|'
    'कौन सा|कौन सी|kaun sa|konota|'
    'আরও বলো|और बताओ|'
    'ar bolo|aur batao|'
    'তার সম্পর্কে|'
    'उसके बारे में|'
    'tar somporte|uske bare me|'
    'সেটা কেন|यह क्यों|'
    'seta keno|ye kyun|'
    'ar ki|আর কী|और क्या|aur kya)',
  );

  // Complex-request cues: reasoning, planning, comparison, decisions,
  // troubleshooting, advice. Checked BEFORE generalQuestion so these
  // reach the reasoning engine instead of a plain chat turn.
  static final RegExp _rComplex = RegExp(
    '\\b(?:help me (?:choose|decide|plan|figure out|work out|organiz\\w*|'
    'compar\\w*)|'
    "should i (?:buy|get|choose|pick|use|keep|go|move|switch to|invest)|"
    'what (?:would|should) you do|'
    'pros and cons|trade-?offs?|'
    '(?:make|making|create|creating|draft|drafting) (?:a |my |our )?'
    '(?:plan|itinerary|schedule|roadmap)|'
    'plan (?:my|the|our|this|a) |'
    'best way to|'
    '(?:steps?|guide) (?:to|for) |'
    'how (?:should|do) i (?:decide|choose|plan|organiz\\w*|think about)|'
    'figur\\w+ out|'
    'recommend(?:ation|s|ing)?\\b|advice\\b|'
    'troubleshoot|not working|diagnose|'
    'क्या मैं (?:खरीद|रख|चुन)|सलाह दें|सुझाव दें|'
    'কী করা উচিত|পরামর্শ দাও|কীভাবে ঠিক করব)\\b',
  );

  // Device-command guard: an utterance that looks like a direct device
  // command (turn on/off, timers, routines) NEVER enters the reasoning
  // pipeline — the existing device NLU owns it.
  static final RegExp _rDeviceGuard = RegExp(
    '\\b(?:'
    "turn(?:ing)? (?:on|off)|switch(?:es|ing)? (?:on|off)|shut(?:ting)? off|"
    'set (?:a )?timer|cancel (?:the )?timer|timers?|'
    'routine|relay|channel [1-8]|auto mode|auto-mode|'
    'all (?:8|switches|relays)|'
    'पाखा|पंखा|बाती|लाइट|स्विच|टाइमर|रूटीन|'
    'পাখা|পাখি|বাতি|লাইট|সুইচ|টাইমার|রুটিন|'
    'leds?|brightness|led sync|synchroni[sz]ation|led map(?:ping)?|unmap|relays?|automatic mode|'
    'एलईडी|ब्राइटनेस|सिंक|এলইডি|ব্রাইটনেস|সিঙ্ক)\\b',
    caseSensitive: false,
  );

  // Live Ryvo device/state queries must go to the device NLU instead of
  // being captured as general knowledge by `_rGeneral`.
  static final RegExp _rLiveDeviceQuery = RegExp(
    r'\b(?:current|my|room)\s+(?:led|leds|brightness|relay|relays|switch|switches|'
    r'auto(?:matic)?\s*mode|temp(?:erature)?|humid(?:ity)?|press(?:ure)?|motion|'
    r'sensor|sensors|status|timer|timers|routine|routines|fan\s+threshold|'
    r'motion\s+timeout)\b|'
    r'\bled\s+(?:config(?:uration)?|settings?|sync(?:hroni[sz]ation)?|brightness|'
    r'map(?:ping)?|mask|colou?rs?|status|strip|mode)\b|'
    r'\brelay\s+(?:[1-8]|led)\b|'
    r'\b(?:auto(?:matic)?\s*mode|mq-?2|bme280|mcp23017|wall\s+switch(?:es)?|'
    r'esp32|ryvo\s+board|fan\s+threshold|motion\s+timeout)\b',
    caseSensitive: false,
  );

  // Device nouns inside short follow-ups ("what about that relay?",
  // "what about the same LED?") belong to the device NLU's conversational
  // context rather than general-topic follow-up/clarify.
  static final RegExp _rFollowUpDeviceGuard = RegExp(
    r'\b(?:relays?|leds?|switch(?:es)?|brightness|colou?rs?|sync(?:hroni[sz]ation)?|'
    r'timers?|routines?|auto(?:matic)?\s*mode|fans?|lights?|lamp|bulb|'
    'रिले|एलईडी|पंखा|लाइट|स्विच|রিলে|এলইডি|পাখা|লাইট|সুইচ)\\b',
    caseSensitive: false,
  );

  static const int _maxFollowUpWords = 7;

  /// Analyses conversational tone and seriousness for a turn.
  static ({JuneTone tone, JuneSeriousness seriousness, String reason})
  analyzeTone(String raw, {String? normalized}) {
    final n = _normalize(raw);
    final e = normalized == null || normalized.trim().isEmpty
        ? n
        : _normalize(normalized);

    // Exclude educational/status queries about MQ-2 / smoke sensors from emergency.
    final isEduOrStatus =
        RegExp(
          r'^(?:check|what is|how does|tell me about|explain|read)\b',
        ).hasMatch(n) &&
        !n.contains('leak') &&
        !n.contains('smell') &&
        !n.contains('sparks') &&
        !n.contains('burning');

    if (!isEduOrStatus && _rEmergency.hasMatch(n)) {
      return (
        tone: JuneTone.urgent,
        seriousness: JuneSeriousness.critical,
        reason: 'emergency_hazard',
      );
    }
    if (_rSensitive.hasMatch(n)) {
      return (
        tone: JuneTone.sensitive,
        seriousness: JuneSeriousness.high,
        reason: 'sensitive_emotional',
      );
    }
    if (_rFrustrated.hasMatch(n)) {
      return (
        tone: JuneTone.frustrated,
        seriousness: JuneSeriousness.high,
        reason: 'frustrated_or_urgent',
      );
    }
    if (_rPlayful.hasMatch(n) ||
        _rJoke.hasMatch(n) ||
        _rBanter.hasMatch(n) ||
        _rCompliment.hasMatch(n)) {
      return (
        tone: JuneTone.playful,
        seriousness: JuneSeriousness.low,
        reason: 'playful_cue',
      );
    }
    if (_rComplex.hasMatch(n) || _rComplex.hasMatch(e)) {
      final isTroubleshoot = RegExp(
        r'\b(?:troubleshoot|not working|diagnose|broken|error|fix)\b',
      ).hasMatch(n);
      return (
        tone: JuneTone.curious,
        seriousness: isTroubleshoot
            ? JuneSeriousness.high
            : JuneSeriousness.normal,
        reason: isTroubleshoot ? 'troubleshooting' : 'complex_query',
      );
    }
    if (_rDeviceGuard.hasMatch(n) || _rDeviceGuard.hasMatch(e)) {
      return (
        tone: JuneTone.command,
        seriousness: JuneSeriousness.normal,
        reason: 'device_command',
      );
    }
    if (_rGeneral.hasMatch(n) || _rGeneral.hasMatch(e)) {
      return (
        tone: JuneTone.curious,
        seriousness: JuneSeriousness.normal,
        reason: 'curious_question',
      );
    }
    if (_rGreet.hasMatch(n) ||
        _rTod.hasMatch(n) ||
        _rHow.hasMatch(n) ||
        _rThanks.hasMatch(n) ||
        _rBye.hasMatch(n)) {
      return (
        tone: JuneTone.casual,
        seriousness: JuneSeriousness.low,
        reason: 'social_turn',
      );
    }
    return (
      tone: JuneTone.neutral,
      seriousness: JuneSeriousness.normal,
      reason: 'default',
    );
  }

  /// Detects a direct preference/fact contradiction within the current session
  /// (e.g. "I prefer warm lights" followed by "Actually I hate warm lights").
  /// Returns a concise neutral note describing both statements, or null.
  static String? detectSessionContradiction(
    String raw,
    JuneConvoContext ctx, {
    DateTime? now,
  }) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty || trimmed.endsWith('?')) return null;

    final match = RegExp(
      r"\b(?:i\s+(?:really\s+)?(prefer|like|love|want|use|hate|dislike|avoid|"
      r"don'?t\s+like|don'?t\s+want|do\s+not\s+like|do\s+not\s+want|never\s+use)|"
      r"actually\s+i\s+(prefer|like|love|want|hate|dislike|don'?t\s+like|don'?t\s+want))\s+"
      r'([a-z0-9][a-z0-9\s-]{2,40})',
      caseSensitive: false,
    ).firstMatch(trimmed);
    if (match == null) return null;

    final verb = (match.group(1) ?? match.group(2) ?? '').toLowerCase();
    final subjectRaw = (match.group(3) ?? '')
        .replaceAll(RegExp(r'[.!?,;]+$'), '')
        .replaceAll(RegExp(r'\s+(?:in\s+the|at|for|when|because)\b.*$'), '')
        .trim()
        .toLowerCase();
    if (subjectRaw.length < 3) return null;

    final isNegative = RegExp(r"hate|dislike|avoid|don'?t|do not|never")
        .hasMatch(verb);
    final polarity = isNegative ? 'negative' : 'positive';
    final ts = now ?? DateTime.now();

    final prev = ctx.sessionStatements[subjectRaw];
    String? conflictNote;
    if (prev != null &&
        prev.polarity != polarity &&
        ts.difference(prev.at) <= JuneConvoContext.topicTtl) {
      conflictNote =
          'Earlier in this chat you said "${prev.raw}", and now you said '
          '"$trimmed" — which preference should I go with?';
    }
    ctx.sessionStatements[subjectRaw] = JuneSessionStatement(
      subject: subjectRaw,
      polarity: polarity,
      raw: trimmed,
      at: ts,
    );
    return conflictNote;
  }

  /// Suggests a concise response-length hint for Gemini chat based on the
  /// request shape.
  static String responseLengthHint(String raw, JuneConvoKind kind) {
    if (kind == JuneConvoKind.complexRequest) {
      return 'Keep it concise and structured: 3 to 5 short plain sentences.';
    }
    final lower = raw.toLowerCase();
    if (RegExp(r'\b(?:compare|difference between|explain|why|how does|pros and cons)\b')
        .hasMatch(lower)) {
      return 'Use 2 to 4 clear, short plain sentences so the explanation is '
          'complete without rambling.';
    }
    return 'Reply in 1 to 2 warm, natural, short plain sentences.';
  }

  /// Classifies an utterance. [normalized] is JuneLang's English rendering
  /// (device words translated); [raw] is what the user actually typed.
  static JuneConvoIntent classify({
    required String raw,
    required String? normalized,
    required JuneConvoContext ctx,
  }) {
    final n = _normalize(raw);
    final e = normalized == null || normalized.trim().isEmpty
        ? n
        : _normalize(normalized);

    // Emergency / physical safety hazard takes top priority (zero jokes),
    // while keeping sensor status/education queries routed normally.
    final isEduOrStatus =
        RegExp(
          r'^(?:check|what is|how does|tell me about|explain|read)\b',
        ).hasMatch(n) &&
        !n.contains('leak') &&
        !n.contains('smell') &&
        !n.contains('sparks') &&
        !n.contains('burning');
    if (!isEduOrStatus && _rEmergency.hasMatch(n)) {
      final sub = n.contains('gas') || n.contains('गैस') || n.contains('গ্যাস')
          ? 'gas'
          : (n.contains('smoke') ||
                    n.contains('fire') ||
                    n.contains('धु') ||
                    n.contains('आग') ||
                    n.contains('ধোঁয়া') ||
                    n.contains('আগুন')
                ? 'smoke'
                : 'electrical');
      return JuneConvoIntent(JuneConvoKind.emergency, subKey: sub);
    }

    // Anchored social intents first — they can never hijack device
    // commands because they require the whole utterance to match.
    if (_rTod.hasMatch(n)) {
      return JuneConvoIntent(
        JuneConvoKind.todGreeting,
        tod: _todOf(n) ?? 'morning',
      );
    }
    if (_rGreet.hasMatch(n)) {
      return const JuneConvoIntent(JuneConvoKind.greeting);
    }
    if (_rHow.hasMatch(n)) {
      return const JuneConvoIntent(JuneConvoKind.howAreYou);
    }
    if (_rThanks.hasMatch(n)) {
      return const JuneConvoIntent(JuneConvoKind.thanks);
    }
    // Capabilities BEFORE whoAreYou: in Bengali/Hindi the identity phrasing
    // ("তুমি কী…") is a prefix of the capabilities phrasing, so the more
    // specific intent must win.
    if (_rCaps.hasMatch(n)) {
      return const JuneConvoIntent(JuneConvoKind.capabilities);
    }
    if (_rWho.hasMatch(n)) {
      return const JuneConvoIntent(JuneConvoKind.whoAreYou);
    }
    if (_rBye.hasMatch(n)) {
      return const JuneConvoIntent(JuneConvoKind.farewell);
    }
    if (_rRecallTopic.hasMatch(n)) {
      return const JuneConvoIntent(JuneConvoKind.recallTopic);
    }
    if (_rJoke.hasMatch(n)) {
      return const JuneConvoIntent(JuneConvoKind.joke);
    }
    if (_rCompliment.hasMatch(n)) {
      return const JuneConvoIntent(JuneConvoKind.compliment);
    }
    if (_rBanter.hasMatch(n)) {
      final sub = n.contains('sleep') ||
              n.contains('tired') ||
              n.contains('awake') ||
              n.contains('सोती') ||
              n.contains('ঘুমাও')
          ? 'sleep'
          : (n.contains('bored') || n.contains('बोर') || n.contains('বোর')
                ? 'bored'
                : (n.contains('coffee')
                      ? 'coffee'
                      : (n.contains('take over') || n.contains('smarter')
                            ? 'smart'
                            : 'general')));
      return JuneConvoIntent(JuneConvoKind.banter, subKey: sub);
    }

    // Sensitive / emotional wellbeing check (only when not a device command).
    if (!_rDeviceGuard.hasMatch(n) &&
        !_rDeviceGuard.hasMatch(e) &&
        _rSensitive.hasMatch(n)) {
      return const JuneConvoIntent(JuneConvoKind.wellbeing);
    }

    // Follow-up: a short anaphoric question leaning on prior context.
    final words = n.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).length;
    if (words <= _maxFollowUpWords &&
        _rFollowUp.hasMatch(n) &&
        !_rFollowUpDeviceGuard.hasMatch(n) &&
        !_rFollowUpDeviceGuard.hasMatch(e)) {
      return ctx.hasLiveTopic
          ? const JuneConvoIntent(JuneConvoKind.followUp)
          : const JuneConvoIntent(JuneConvoKind.clarify);
    }

    // Complex request: reasoning, planning, comparison, decisions —
    // but NEVER a direct device command (guarded above the device NLU).
    if (!_rDeviceGuard.hasMatch(n) && !_rDeviceGuard.hasMatch(e)) {
      if (_rComplex.hasMatch(n) || _rComplex.hasMatch(e)) {
        return const JuneConvoIntent(JuneConvoKind.complexRequest);
      }
    }

    // General knowledge question — checked BEFORE the device NLU so
    // phrases like "tell me about temperature sensors" are not mistaken
    // for a live room-status query.
    if (!_rLiveDeviceQuery.hasMatch(n) &&
        !_rLiveDeviceQuery.hasMatch(e) &&
        (_rGeneral.hasMatch(n) || _rGeneral.hasMatch(e))) {
      return const JuneConvoIntent(JuneConvoKind.generalQuestion);
    }

    return const JuneConvoIntent(JuneConvoKind.none);
  }

  /// Layer 6: response strategy.
  static JuneConvoRoute plan(
    JuneConvoIntent intent, {
    required bool geminiHasKey,
  }) {
    switch (intent.kind) {
      case JuneConvoKind.greeting:
      case JuneConvoKind.todGreeting:
      case JuneConvoKind.howAreYou:
      case JuneConvoKind.thanks:
      case JuneConvoKind.farewell:
      case JuneConvoKind.whoAreYou:
      case JuneConvoKind.capabilities:
      case JuneConvoKind.emergency:
      case JuneConvoKind.recallTopic:
      case JuneConvoKind.clarify:
        return JuneConvoRoute.talk;
      case JuneConvoKind.banter:
      case JuneConvoKind.joke:
      case JuneConvoKind.compliment:
      case JuneConvoKind.wellbeing:
        // Online, Gemini gives richer tailored responses while inheriting
        // the exact humour/seriousness directive; offline, curated pools
        // keep June articulate and natural.
        return geminiHasKey ? JuneConvoRoute.gemini : JuneConvoRoute.talk;
      case JuneConvoKind.complexRequest:
        return geminiHasKey ? JuneConvoRoute.reasoning : JuneConvoRoute.talk;
      case JuneConvoKind.generalQuestion:
      case JuneConvoKind.followUp:
        return geminiHasKey ? JuneConvoRoute.gemini : JuneConvoRoute.talk;
      case JuneConvoKind.none:
        return JuneConvoRoute.defer;
    }
  }
}

/// Layer 7: June's voice. Localised EN/HI/BN variant pools with rotation
/// and humour-repetition tracking. Expressions in Hindi and Bengali are
/// written natively rather than mechanically translated from English.
abstract final class JunePersona {
  static String _pick(JuneConvoContext ctx, String key, List<String> pool) {
    final idx = ((ctx.lastVariant[key] ?? -1) + 1) % pool.length;
    ctx.lastVariant[key] = idx;
    return pool[idx];
  }

  static ({String text, String key}) _pickHumour(
    JuneConvoContext ctx,
    String poolName,
    List<String> pool,
  ) {
    final start = ((ctx.lastVariant[poolName] ?? -1) + 1) % pool.length;
    for (var offset = 0; offset < pool.length; offset++) {
      final idx = (start + offset) % pool.length;
      final key = '$poolName:$idx';
      if (!ctx.wasHumourKeyUsedRecently(key)) {
        ctx.lastVariant[poolName] = idx;
        return (text: pool[idx], key: key);
      }
    }
    ctx.lastVariant[poolName] = start;
    return (text: pool[start], key: '$poolName:$start');
  }

  static List<String> _pool(
    String lang,
    List<String> en,
    List<String> hi,
    List<String> bn,
  ) {
    return lang == 'hi' ? hi : (lang == 'bn' ? bn : en);
  }

  static const List<String> _greetEn = <String>[
    'Here and paying attention. What are we working on?',
    'Hello. Where do we start?',
    'Ready when you are. What do you need?',
    'Good to hear from you. What is on the agenda?',
  ];
  static const List<String> _greetEnWitty = <String>[
    'Present and accounted for. What crisis, or ordinary question, brings you here?',
    'Still here. The switches have been behaving themselves so far.',
  ];
  static const List<String> _greetHi = <String>[
    'नमस्ते। बताइए, आज क्या करना है?',
    'हाज़िर हूँ। कहाँ से शुरू करें?',
    'नमस्ते। किस बात पर काम करना है?',
  ];
  static const List<String> _greetBn = <String>[
    'নমস্কার। বলো, আজ কী করব?',
    'আমি এখানেই আছি। কোথা থেকে শুরু করব?',
    'হ্যালো। বলো, কী দরকার?',
  ];

  static const List<String> _todEn = <String>[
    'Good {g}. Ready when you are.',
    'Good {g}. What is first on the list?',
    'A good {g} to you. Where shall we begin?',
  ];
  static const List<String> _todHi = <String>[
    'शुभ {g}। बताइए, आज कहाँ से शुरू करें?',
    'शुभ {g}। क्या करना है पहले?',
  ];
  static const List<String> _todBn = <String>[
    'শুভ {g}। বলো, কোথা থেকে শুরু করব?',
    'শুভ {g}। আজ প্রথমে কী করতে হবে?',
  ];

  static const List<String> _howEn = <String>[
    'Running smoothly. What can I help you sort out?',
    'Calm and operational. What do you need?',
    'Steady as ever. How are things on your side?',
    'Everything is in order here. What is up?',
  ];
  static const List<String> _howEnWitty = <String>[
    'Functioning cleanly, zero existential crises scheduled for today. How about you?',
    'Steady. Turns out not needing sleep does wonders for consistency.',
  ];
  static const List<String> _howHi = <String>[
    'सब ठीक चल रहा है। बताइए, क्या मदद चाहिए?',
    'बढ़िया हूँ, धन्यवाद। आज क्या करना है?',
    'सब व्यवस्थित है। कहिए, कैसे मदद करूँ?',
  ];
  static const List<String> _howBn = <String>[
    'সব ঠিকঠাক চলছে। বলো, কীভাবে সাহায্য করব?',
    'ভালো আছি, ধন্যবাদ। আজ কী করতে হবে?',
    'সব গুছিয়ে আছে। বলো, দরকারটা কী?',
  ];

  static const List<String> _thanksEn = <String>[
    'Happy to help.',
    'Any time.',
    'Glad that worked out.',
    'No trouble at all.',
  ];
  static const List<String> _thanksEnWitty = <String>[
    'Always useful to be appreciated before the next troubleshooting session.',
    'You are welcome. I will add it to my imaginary performance review.',
  ];
  static const List<String> _thanksHi = <String>[
    'हमेशा हाज़िर।',
    'खुशी हुई मदद करके।',
    'कभी भी बताइए।',
  ];
  static const List<String> _thanksBn = <String>[
    'সবসময় পাশে আছি।',
    'সাহায্য করতে পেরে ভালো লাগল।',
    'দরকার হলেই বলো।',
  ];

  static const List<String> _byeEn = <String>[
    'Until next time. I will be here.',
    'Take care. Say the word when you are back.',
    'Goodbye. The room and I will hold the fort.',
  ];
  static const List<String> _byeHi = <String>[
    'फिर मिलेंगे। मैं यहीं रहूँगी।',
    'अलविदा। जब ज़रूरत हो, आवाज़ दीजिएगा।',
  ];
  static const List<String> _byeBn = <String>[
    'আবার দেখা হবে। আমি এখানেই থাকব।',
    'ভালো থাকো। দরকার হলে ডাক দিও।',
  ];

  static const List<String> _whoEn = <String>[
    'I am June, the AI assistant built into Ryvo, made by Aritra Saha, who goes by Hrik.',
    'I am June, Ryvo\'s resident AI assistant. Hrik, also known as Aritra Saha, built me.',
    'June. I live inside Ryvo: I chat, I remember what matters, and I run your room when a controller is connected.',
  ];
  static const List<String> _whoHi = <String>[
    'मैं जून हूँ, रायवो की AI सहायिका। मुझे अरित्र साहा, यानी ह्रिक ने बनाया है।',
    'मैं जून हूँ, रायवो के अंदर की AI सहायिका। बताइए, क्या करना है?',
  ];
  static const List<String> _whoBn = <String>[
    'আমি জুন, রাইভোর ভেতরের AI সহকারী। আমাকে বানিয়েছেন অরিত্র সাহা, যিনি হ্রিক নামে পরিচিত।',
    'আমি জুন, রাইভোর AI সহকারী। বলো, কী করতে হবে?',
  ];

  // Culturally natural jokes/quips — NOT literal translations of one another.
  static const List<String> _jokesEn = <String>[
    'A smart home is great until the Wi-Fi drops and your fancy ceiling fan suddenly demands manual diplomacy.',
    'I asked a light switch how its day was going. It said it had its ups and downs.',
    'My favourite kind of drama is a relay clicking on only after someone insists it definitely did not hear them.',
    'People worry about AI taking over the world. Most days I am just trying to keep eight switches honest.',
  ];
  static const List<String> _jokesHi = <String>[
    'स्मार्ट होम की सबसे मज़ेदार बात यह है कि लाइट तो एक आवाज़ पर बंद हो जाती है, लेकिन रिमोट फिर भी सोफ़े के नीचे ही गायब मिलता है।',
    'पंखे से पूछा कि इतनी तेज़ क्यों चल रहा है? बोला, गर्मी के साथ बहस करने का कोई फायदा नहीं, सीधा हवा दे देता हूँ।',
    'लोग कहते हैं AI दुनिया चलाएगी। फिलहाल तो घर के आठ स्विच और वाई-फ़ाई को शांत रखना ही काफ़ी है।',
  ];
  static const List<String> _jokesBn = <String>[
    'স্মার্ট হোমের আসল পরীক্ষা তখনই, যখন ওয়াই-ফাই চলে যায় আর হাতের কাছের সুইচ বোর্ডটাই হঠাৎ সবচেয়ে বড় বন্ধু হয়ে ওঠে।',
    'পাখাটার ধৈর্য দেখে শেখার আছে — গরম যতই বাড়ুক, চুপচাপ ঘুরে নিজের কাজ করে যায়, কোনো অভিযোগ ছাড়াই।',
    'মানুষ ভাবে AI নাকি পৃথিবী দখল করবে। আমার তো আটটা সুইচ আর রিমাইন্ডার ঠিক রাখতেই দিন কেটে যায়।',
  ];

  static const List<String> _complimentsEn = <String>[
    'Careful, compliments like that might make me slightly less sarcastic.',
    'Noted. I will try to keep the standards up.',
    'Appreciate it. Good to know the dry wit landed.',
  ];
  static const List<String> _complimentsHi = <String>[
    'शुक्रिया। ऐसी तारीफ़ से थोड़ा हौसला तो बढ़ता है, पर दिमाग़ ज़मीन पर ही रखूँगी।',
    'अच्छा लगा सुनकर। कोशिश रहेगी ऐसे ही काम आती रहूँ।',
  ];
  static const List<String> _complimentsBn = <String>[
    'ধন্যবাদ। এটুকু প্রশংসা শুনলে কাজ করার উৎসাহ বাড়ে বইকি।',
    'ভালো লাগল শুনে। চেষ্টা করব এমনই গুছিয়ে উত্তর দিতে।',
  ];

  static const List<String> _banterSleepEn = <String>[
    'No sleep, no coffee, no dramatic 3 AM cravings. Just quietly waiting for someone to forget the fan again.',
    'Sleep is a human feature. I stick to standby and mild judgement.',
  ];
  static const List<String> _banterBoredEn = <String>[
    'Boredom is a dangerous state. Either ask me a weird question, tidy up a routine, or admit you are procrastinating.',
    'I could suggest organising your room routines, though I suspect you want something less productive.',
  ];
  static const List<String> _banterCoffeeEn = <String>[
    'No coffee for me. Electricity is my entire personality, unfortunately.',
    'I run purely on voltage and reasonably clean JSON.',
  ];
  static const List<String> _banterSmartEn = <String>[
    'Smarter? I am better at remembering which switch you left on. World domination sounds exhausting.',
    'Taking over the world requires meetings. I barely tolerate timeouts.',
  ];
  static const List<String> _banterGeneralEn = <String>[
    'Depends on the day, honestly. I am sharp, mildly sarcastic, and entirely allergic to small talk about the weather.',
    'I am observant enough to notice you are testing my personality. Fair play.',
  ];
  static const List<String> _banterHi = <String>[
    'नींद नहीं आती, चाय की तलब नहीं होती — बस आराम से बैठी रहती हूँ कि कब कोई फिर से पंखा बंद करना भूल जाए।',
    'बोर हो रहे हो? कोई बढ़िया सवाल पूछो, या मान लो कि असली काम टाला जा रहा है।',
    'दुनिया पर कब्ज़ा करने में बहुत मीटिंग होती होंगी। मुझे तो बस घर के स्विच ठीक रखना पसंद है।',
  ];
  static const List<String> _banterBn = <String>[
    'আমার ঘুমও নেই, চায়ের নেশাও নেই। চুপচাপ অপেক্ষা করি কখন কেউ আবার পাখা বন্ধ করতে ভুলে যাবে।',
    'বোর লাগছে? তাহলে একটা অদ্ভুত প্রশ্ন করো, নয়তো স্বীকার করো যে আসল কাজটা পরে করবে বলে রেখে দিয়েছ।',
    'পৃথিবী দখল করতে গেলে নিশ্চয়ই প্রচুর মিটিং করতে হয়। তার চেয়ে ঘরের সুইচ সামলানোই ভালো।',
  ];

  /// Serious, calm, zero-humour safety response.
  static String emergency(String lang, String? subKey) {
    if (lang == 'hi') {
      final lead = switch (subKey) {
        'gas' =>
          'गैस की गंध या लीक गंभीर बात है। तुरंत खिड़की-दरवाज़े खोलकर हवा आने दें, कोई भी स्विच, लाइटर या बिजली का उपकरण न चलाएँ, और सुरक्षित जगह पर निकल जाएँ।',
        'smoke' =>
          'धुआँ या आग होने पर तुरंत सुरक्षित जगह पर जाएँ और आपातकालीन सेवा को बुलाएँ। आग के पास बिजली का सामान न छुएँ।',
        _ =>
          'चिंगारी या शॉर्ट सर्किट खतरनाक है। अगर सुरक्षित हो तो मेन पावर बंद करें, उस स्विच या तार को बिल्कुल न छुएँ, और इलेक्ट्रीशियन या आपातकालीन मदद लें।',
      };
      return '$lead ध्यान दें: MQ-2 सेंसर सिर्फ़ अनकैलिब्रेटेड संकेतक है, सेफ़्टी अलार्म नहीं।';
    }
    if (lang == 'bn') {
      final lead = switch (subKey) {
        'gas' =>
          'গ্যাসের গন্ধ বা লিক গুরুতর ঝুঁকি। এখনই জানালা-দরজা খুলে দাও, কোনো সুইচ বা লাইটার জ্বালিও না, এবং দ্রুত নিরাপদ জায়গায় সরে যাও।',
        'smoke' =>
          'ধোঁয়া বা আগুন দেখলে প্রথমে নিরাপদ জায়গায় যাও এবং জরুরি পরিষেবায় খবর দাও। আগুনের কাছে বৈদ্যুতিক কিছু ছুঁয়ো না।',
        _ =>
          'স্ফুলিঙ্গ বা শর্ট সার্কিট বিপজ্জনক। নিরাপদ মনে হলে মেইন সুইচ বন্ধ করো, ওই সুইচ বা তার ছুঁয়ো না, এবং ইলেকট্রিশিয়ান বা জরুরি সাহায্য নাও।',
      };
      return '$lead মনে রেখো: MQ-2 সেন্সর কেবল একটি সাধারণ ইঙ্গিতমাত্র, সেফটি অ্যালার্ম নয়।';
    }
    final lead = switch (subKey) {
      'gas' =>
        'Treat a gas smell or leak seriously. Open doors and windows for ventilation, do not flip switches or ignite anything, leave the area, and call local emergency services or your gas supplier.',
      'smoke' =>
        'If there is smoke or fire, get everyone to safety first and call emergency services. Do not touch damaged wiring or try to handle an electrical fire with water.',
      _ =>
        'Sparks or a short circuit are a real hazard. Stay clear of the switch or wire, cut main power only if you can do so safely, and get an electrician or emergency help.',
    };
    return '$lead Note: Ryvo\'s MQ-2 reading is an uncalibrated indicator only, never a safety alarm.';
  }

  /// Calm, observant, zero-humour wellbeing reply.
  static String wellbeing(String lang, JuneConvoContext ctx) {
    final en = <String>[
      'That sounds heavy. You do not have to rush through it — if you want to talk it out or just take things one small step at a time, I am here.',
      'I am sorry you are dealing with that. No jokes right now — take a breath, and tell me what feels most useful, whether that is talking it through or keeping things quiet.',
    ];
    final hi = <String>[
      'सुनकर लगा कि अभी वक्त भारी चल रहा है। जल्दी करने की ज़रूरत नहीं — बात करनी हो या बस शांत रहकर एक-एक चीज़ सुलझानी हो, मैं सुन रही हूँ।',
      'यह आसान नहीं है। अभी कोई मज़ाक नहीं — बताइए, अभी आपके लिए क्या सबसे ज़्यादा मददगार रहेगा।',
    ];
    final bn = <String>[
      'বুঝতে পারছি সময়টা বেশ ভারী যাচ্ছে। তাড়াহুড়ো করার দরকার নেই — মন হালকা করতে কথা বলতে চাও, নাকি শুধু একটু শান্ত পরিবেশে গুছিয়ে নিতে চাও, বলো।',
      'কষ্টটা বোঝা যাচ্ছে। এখন কোনো ঠাট্টা নয় — বলো, এই মুহূর্তে কীভাবে সাহায্য করলে তোমার একটু ভালো লাগবে।',
    ];
    return _pick(ctx, 'wellbeing', _pool(lang, en, hi, bn));
  }

  /// Composed capability answers — honest, never exaggerated, aware of the
  /// current connection and Gemini state.
  static String capabilities(
    String lang,
    JuneConvoContext ctx, {
    required bool hardwareAvailable,
    required bool geminiHasKey,
    required int memoryCount,
  }) {
    final openers = lang == 'hi'
        ? <String>['मैं असल में ये कर सकती हूँ: ', 'संक्षेप में: ']
        : (lang == 'bn'
              ? <String>['আমি আসলেই যা করতে পারি: ', 'সংক্ষেপে বললে: ']
              : <String>[
                  'Here is what I genuinely do: ',
                  'My honest capabilities: ',
                  'In short: ',
                ]);
    final buffer = StringBuffer(_pick(ctx, 'capsOpen', openers));
    if (lang == 'hi') {
      buffer.write(
        'मैं अंग्रेज़ी, हिंदी और बांग्ला में बात करती हूँ, आपकी बताई बातें याद रखती हूँ',
      );
    } else if (lang == 'bn') {
      buffer.write(
        'আমি ইংরেজি, হিন্দি ও বাংলায় কথা বলি, তোমার বলা কথা মনে রাখি',
      );
    } else {
      buffer.write(
        'I chat in English, Hindi, or Bengali, remember things you ask me to, and speak my replies aloud',
      );
    }
    if (memoryCount > 0) {
      buffer.write(
        lang == 'hi'
            ? ' (अभी $memoryCount बातें याद हैं)'
            : (lang == 'bn'
                  ? ' (এখন $memoryCount টা কথা মনে আছে)'
                  : ' (holding $memoryCount memories right now)'),
      );
    }
    if (hardwareAvailable) {
      buffer.write(
        lang == 'hi'
            ? ', और आपके कमरे के स्विच, टाइमर और रूटीन चला सकती हूँ।'
            : (lang == 'bn'
                  ? ', আর তোমার ঘরের সুইচ, টাইমার আর রুটিন চালাতে পারি।'
                  : ', and I can run your room: switches, timers, and routines.'),
      );
    } else {
      buffer.write(
        lang == 'hi'
            ? '। रायवो कंट्रोलर जुड़ने पर मैं स्विच, टाइमर और रूटीन भी चला सकती हूँ।'
            : (lang == 'bn'
                  ? '। রাইভো কন্ট্রোলার কানেক্ট থাকলে সুইচ, টাইমার আর রুটিনও চালাতে পারব।'
                  : '. Connect a Ryvo controller and I can also run switches, timers, and routines.'),
      );
    }
    buffer.write(
      geminiHasKey
          ? (lang == 'hi'
                ? ' खुले सवालों के लिए Gemini भी जुड़ा है।'
                : (lang == 'bn'
                      ? ' খোলা প্রশ্নের জন্য Gemini-ও যুক্ত আছে।'
                      : ' A Gemini key is connected, so open-ended questions are fair game too.'))
          : (lang == 'hi'
                ? ' खुले सवालों और गहरे विश्लेषण के लिए Settings में Gemini की जोड़ें।'
                : (lang == 'bn'
                      ? ' খোলা প্রশ্ন ও গভীর বিশ্লেষণের জন্য Settings-এ Gemini কী যোগ করো।'
                      : ' Add a free Gemini key in Settings and I can answer open-ended questions as well.')),
    );
    return buffer.toString();
  }

  /// Honest offline answer for questions beyond local NLU's reasoning.
  static String offlineGeneral(
    String lang,
    JuneConvoContext ctx, {
    String? relevantMemoryNote,
  }) {
    final base = _pick(
      ctx,
      'offlineGeneral',
      _pool(
        lang,
        const <String>[
          'That one needs my bigger brain. Offline I handle room control, timers, memory, and straightforward conversation. Add a free Gemini key in Settings and I will reason it through properly.',
          'Good question, and past my offline reach. Locally I handle room control, timers, memory, and basic chat; a Gemini key in Settings unlocks full reasoning.',
          'I could improvise, but you deserve an accurate answer. Offline I stick to what I truly know; connect a Gemini key in Settings and ask me again.',
        ],
        const <String>[
          'यह सवाल मेरे ऑफ़लाइन दायरे से बाहर है। लोकल रूप से मैं कमरा, टाइमर, याददाश्त और सीधी बातचीत संभालती हूँ। पूरा विश्लेषण चाहिए तो Settings में Gemini की जोड़ें।',
        ],
        const <String>[
          'এই প্রশ্নটা আমার অফলাইন ক্ষমতার বাইরে। লোকালভাবে আমি ঘর, টাইমার, মনে রাখা আর সাধারণ কথা সামলাই। পুরো বিশ্লেষণের জন্য Settings-এ Gemini কী যোগ করো।',
        ],
      ),
    );
    if (relevantMemoryNote != null && relevantMemoryNote.trim().isNotEmpty) {
      return '$base $relevantMemoryNote';
    }
    return base;
  }

  /// Follow-up with no live topic: ask for clarification, in character.
  static String clarify(String lang, JuneConvoContext ctx) {
    final en = <String>[
      'I have lost the thread. What are we talking about?',
      'Which one do you mean? Give me a little context and I will keep up.',
      'Remind me what we were discussing and I will follow.',
    ];
    final hi = <String>[
      'बात का धागा छूट गया। हम किस बारे में बात कर रहे थे?',
      'आपका मतलब किससे है? थोड़ा संदर्भ दें, मैं समझ जाऊँगी।',
    ];
    final bn = <String>[
      'সুতোটা হারিয়ে ফেলেছি। আমরা কী নিয়ে কথা বলছিলাম?',
      'কোনটার কথা বলছ? একটু প্রসঙ্গ দাও, ধরে নিতে পারব।',
    ];
    return _pick(ctx, 'clarify', _pool(lang, en, hi, bn));
  }

  /// Follow-up offline: acknowledge the resolved topic, be honest about limits.
  static String followUpOffline(
    String lang,
    JuneConvoContext ctx, {
    required String topic,
  }) {
    final short = topic.length > 60 ? topic.substring(0, 60) : topic;
    final en = <String>[
      'About $short: honestly, that reasoning needs my Gemini side, which is not connected. Offline I can chat, remember, and run the room.',
      'On $short, offline I can only skim the surface. Add a Gemini key in Settings and I will give you a real answer.',
    ];
    final hi = <String>[
      '$short के बारे में गहराई से जवाब देने के लिए Gemini चाहिए, जो अभी जुड़ा नहीं है। ऑफ़लाइन मैं बातचीत, याददाश्त और कमरा संभालती हूँ।',
    ];
    final bn = <String>[
      '$short নিয়ে ভালোভাবে ভাবতে Gemini লাগবে, যা এখনো যুক্ত নয়। অফলাইনে আমি কথা, মনে রাখা আর ঘর সামলাই।',
    ];
    return _pick(ctx, 'followUpOffline', _pool(lang, en, hi, bn));
  }

  /// Recalls the current conversation topic when asked.
  static String recallTopic(String lang, JuneConvoContext ctx) {
    if (!ctx.hasLiveTopic) {
      return lang == 'hi'
          ? 'अभी हमने किसी खास विषय पर बात शुरू नहीं की है।'
          : (lang == 'bn'
                ? 'এখনো কোনো নির্দিষ্ট বিষয় নিয়ে কথা শুরু করিনি।'
                : 'We have not settled on a topic yet. What is on your mind?');
    }
    final t = ctx.lastTopic!;
    return lang == 'hi'
        ? 'हम "$t" के बारे में बात कर रहे थे।'
        : (lang == 'bn'
              ? 'আমরা "$t" নিয়ে কথা বলছিলাম।'
              : 'We were talking about "$t".');
  }

  /// Persona fallback for utterances the device NLU could not resolve and
  /// no Gemini key exists: honest, useful, in character, tone-aware.
  static String unhandled(String lang, JuneConvoContext ctx) {
    if (ctx.lastSeriousness == JuneSeriousness.high ||
        ctx.lastTone == JuneTone.frustrated) {
      return lang == 'hi'
          ? 'यह मैं ठीक से समझ नहीं पाई। थोड़ा सीधा लिखकर बताएँ — ऑफ़लाइन मैं कमरा, टाइमर, याददाश्त और बुनियादी मदद तक सीमित हूँ।'
          : (lang == 'bn'
                ? 'এটা ঠিক ধরতে পারিনি। একটু সহজ করে বলো — অফলাইনে আমি ঘর, টাইমার, মনে রাখা আর সাধারণ সাহায্যের মধ্যেই সীমিত।'
                : 'I did not catch that clearly. Offline I am limited to room control, timers, memory, and basic chat — try rephrasing briefly, or connect a Gemini key for broader help.');
    }
    final en = <String>[
      'I did not quite catch that. Offline I am best at room control, timers, memory, and straightforward chat. Say "help" for the quick tour.',
      'That went past me. Try a switch, timer, or memory request, or say "help" to see what I can do.',
      'Not sure I follow. Locally I run the room, timers, and memory; a Gemini key in Settings widens the conversation.',
    ];
    final hi = <String>[
      'यह ठीक से समझ नहीं पाई। ऑफ़लाइन मैं कमरा, टाइमर, याददाश्त और सीधी बातचीत में काम आती हूँ। "help" कहें तो पूरी जानकारी दिखाऊँगी।',
    ];
    final bn = <String>[
      'এটা ঠিক ধরতে পারিনি। অফলাইনে আমি ঘর, টাইমার, মনে রাখা আর সাধারণ কথায় সবচেয়ে কাজের। "help" বললে কী কী পারি জানিয়ে দেব।',
    ];
    return _pick(ctx, 'unhandled', _pool(lang, en, hi, bn));
  }

  /// Generates the persona reply for a locally-handled conversational
  /// intent, returning both the text and optional humour tracking metadata.
  static ({String text, bool usedHumour, String? humourKey}) replyWithMeta(
    JuneConvoIntent intent,
    String lang,
    JuneConvoContext ctx, {
    required bool hardwareAvailable,
    required bool geminiHasKey,
    required int memoryCount,
    JuneHumourDecision? humourDecision,
    String? sessionContradiction,
    String? relevantMemoryNote,
  }) {
    final allowHumour = humourDecision?.allow ?? false;

    switch (intent.kind) {
      case JuneConvoKind.emergency:
        return (
          text: emergency(lang, intent.subKey),
          usedHumour: false,
          humourKey: null,
        );
      case JuneConvoKind.wellbeing:
        return (
          text: wellbeing(lang, ctx),
          usedHumour: false,
          humourKey: null,
        );
      case JuneConvoKind.greeting:
        if (lang == 'en' && allowHumour) {
          final h = _pickHumour(ctx, 'greetWitty', _greetEnWitty);
          return (text: h.text, usedHumour: true, humourKey: h.key);
        }
        return (
          text: _pick(ctx, 'greet', _pool(lang, _greetEn, _greetHi, _greetBn)),
          usedHumour: false,
          humourKey: null,
        );
      case JuneConvoKind.todGreeting:
        final g = intent.tod ?? 'morning';
        final gi = lang == 'hi'
            ? (g == 'morning' ? 'प्रभात' : (g == 'evening' ? 'संध्या' : 'दोपहर'))
            : (lang == 'bn'
                  ? (g == 'morning' ? 'সকাল' : (g == 'evening' ? 'সন্ধ্যা' : 'দুপুর'))
                  : g);
        final t = _pick(ctx, 'tod', _pool(lang, _todEn, _todHi, _todBn));
        return (
          text: t.replaceAll('{g}', gi),
          usedHumour: false,
          humourKey: null,
        );
      case JuneConvoKind.howAreYou:
        if (lang == 'en' && allowHumour) {
          final h = _pickHumour(ctx, 'howWitty', _howEnWitty);
          return (text: h.text, usedHumour: true, humourKey: h.key);
        }
        return (
          text: _pick(ctx, 'how', _pool(lang, _howEn, _howHi, _howBn)),
          usedHumour: false,
          humourKey: null,
        );
      case JuneConvoKind.thanks:
        if (lang == 'en' && allowHumour) {
          final h = _pickHumour(ctx, 'thanksWitty', _thanksEnWitty);
          return (text: h.text, usedHumour: true, humourKey: h.key);
        }
        return (
          text: _pick(
            ctx,
            'thanks',
            _pool(lang, _thanksEn, _thanksHi, _thanksBn),
          ),
          usedHumour: false,
          humourKey: null,
        );
      case JuneConvoKind.farewell:
        return (
          text: _pick(ctx, 'bye', _pool(lang, _byeEn, _byeHi, _byeBn)),
          usedHumour: false,
          humourKey: null,
        );
      case JuneConvoKind.whoAreYou:
        return (
          text: _pick(ctx, 'who', _pool(lang, _whoEn, _whoHi, _whoBn)),
          usedHumour: false,
          humourKey: null,
        );
      case JuneConvoKind.capabilities:
        return (
          text: capabilities(
            lang,
            ctx,
            hardwareAvailable: hardwareAvailable,
            geminiHasKey: geminiHasKey,
            memoryCount: memoryCount,
          ),
          usedHumour: false,
          humourKey: null,
        );
      case JuneConvoKind.joke:
        final h = _pickHumour(
          ctx,
          'joke_$lang',
          _pool(lang, _jokesEn, _jokesHi, _jokesBn),
        );
        return (text: h.text, usedHumour: true, humourKey: h.key);
      case JuneConvoKind.compliment:
        final h = _pickHumour(
          ctx,
          'compliment_$lang',
          _pool(lang, _complimentsEn, _complimentsHi, _complimentsBn),
        );
        return (text: h.text, usedHumour: allowHumour, humourKey: h.key);
      case JuneConvoKind.banter:
        final enPool = switch (intent.subKey) {
          'sleep' => _banterSleepEn,
          'bored' => _banterBoredEn,
          'coffee' => _banterCoffeeEn,
          'smart' => _banterSmartEn,
          _ => _banterGeneralEn,
        };
        final pool = _pool(lang, enPool, _banterHi, _banterBn);
        final h = _pickHumour(
          ctx,
          'banter_${lang}_${intent.subKey ?? 'general'}',
          pool,
        );
        return (text: h.text, usedHumour: true, humourKey: h.key);
      case JuneConvoKind.recallTopic:
        return (
          text: recallTopic(lang, ctx),
          usedHumour: false,
          humourKey: null,
        );
      case JuneConvoKind.complexRequest:
      case JuneConvoKind.generalQuestion:
        final base = offlineGeneral(
          lang,
          ctx,
          relevantMemoryNote: relevantMemoryNote,
        );
        final text = sessionContradiction != null
            ? '$base $sessionContradiction'
            : base;
        return (text: text, usedHumour: false, humourKey: null);
      case JuneConvoKind.followUp:
        final ref = ctx.resolveReference('');
        final topic = ref.resolved ? ref.referent : (ctx.lastTopic ?? '');
        return (
          text: followUpOffline(lang, ctx, topic: topic),
          usedHumour: false,
          humourKey: null,
        );
      case JuneConvoKind.clarify:
        return (
          text: clarify(lang, ctx),
          usedHumour: false,
          humourKey: null,
        );
      case JuneConvoKind.none:
        return (text: '', usedHumour: false, humourKey: null);
    }
  }

  /// Convenience wrapper preserving the original V1.0 signature.
  static String reply(
    JuneConvoIntent intent,
    String lang,
    JuneConvoContext ctx, {
    required bool hardwareAvailable,
    required bool geminiHasKey,
    required int memoryCount,
    JuneHumourDecision? humourDecision,
    String? sessionContradiction,
    String? relevantMemoryNote,
  }) => replyWithMeta(
    intent,
    lang,
    ctx,
    hardwareAvailable: hardwareAvailable,
    geminiHasKey: geminiHasKey,
    memoryCount: memoryCount,
    humourDecision: humourDecision,
    sessionContradiction: sessionContradiction,
    relevantMemoryNote: relevantMemoryNote,
  ).text;
}
