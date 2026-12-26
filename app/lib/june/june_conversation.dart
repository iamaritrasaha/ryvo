/// June's conversational intelligence layer.
///
/// This module gives June her personality, social understanding, topic
/// context, and follow-up handling. It is a LAYERED pipeline that runs in
/// `JuneController.send()` BEFORE the device NLU, and only ever takes over
/// when the utterance is clearly conversational — device commands, memory
/// ops, timers, and confirmations always fall through to the existing,
/// battle-tested NLU unchanged.
///
/// Layers:
///   1. Input normalisation      `JuneConvo._normalize`
///   2. Intent recognition       `JuneConvo.classify`
///   3. Context retrieval        `JuneConvoContext` (short-term topics)
///   4. Response strategy        `JuneConvo.plan`
///   5. Response generation      `JunePersona.reply` (variant pools, EN/HI/BN)
///   6. Safety & validation      persona replies never claim hardware
///                              success, never invent room state, and are
///                              honest about offline limits. Hardware still
///                              flows through the authenticated board layer.
///
/// Personality profile (encoded in every pool below):
///   Intelligent and articulate. Calm, confident, composed. Polite without
///   being stiff. Occasionally, quietly witty. Proactive only when useful.
///   Concise by default. Never repetitive (pools rotate per intent). Adapts
///   to the user's language and tone. Never chirpy support-bot filler
///   ("Of course!", "Absolutely!", "Certainly!").
library;

/// Short-term conversational context — deliberately distinct from
/// `JuneMemoryStore` (long-term, user-curated) and from June's persisted
/// chat history. Lives only for the current conversation session.
class JuneConvoContext {
  /// Subject of the last general-conversation turn, if any.
  String? lastTopic;
  DateTime? lastTopicAt;

  /// Variant rotation per intent key so June never repeats herself
  /// back-to-back for the same intent.
  final Map<String, int> lastVariant = <String, int>{};

  /// Conversation is considered stale (topic dropped) after this long.
  static const Duration topicTtl = Duration(minutes: 20);

  bool get hasLiveTopic {
    final t = lastTopic;
    final at = lastTopicAt;
    if (t == null || t.isEmpty || at == null) return false;
    return DateTime.now().difference(at) <= topicTtl;
  }

  void rememberTopic(String raw) {
    final t = raw.trim();
    if (t.isEmpty) return;
    lastTopic = t.length > 80 ? t.substring(0, 80) : t;
    lastTopicAt = DateTime.now();
  }

  void clearTopic() {
    lastTopic = null;
    lastTopicAt = null;
  }

  JuneConvoContext copy() {
    final c = JuneConvoContext()
      ..lastTopic = lastTopic
      ..lastTopicAt = lastTopicAt;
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
  complexRequest, // multi-step reasoning / planning / comparison / advice
  generalQuestion,
  followUp,
  clarify, // follow-up with no live topic -> ask for clarification
  none, // defer to the device NLU
}

class JuneConvoIntent {
  const JuneConvoIntent(this.kind, {this.tod});

  final JuneConvoKind kind;

  /// 'morning' | 'afternoon' | 'evening' for [JuneConvoKind.todGreeting].
  final String? tod;
}

enum JuneConvoRoute { talk, gemini, reasoning, defer }

/// Layers 1–2: normalisation + intent recognition.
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

  // Anchored social patterns. They match a WHOLE utteration only, so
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
    'শুভ\\s+(?:সকাল|দুপুর|সন্ধ্যा|দिন)|'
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
        n.contains('sondha')) {
      return 'evening';
    }
    // "shubh din" / "shubho din" (good day) defaults to morning.
    return n.contains('din') ? 'morning' : null;
  }

  static final RegExp _rHow = RegExp(
    "^(?:how are you(?:\\s+today)?|how'?s it going|how'?s things|"
    'how do you do|kemon acho|kemon achho|'
    'কেমন আছো|কেমন আছ|'
    'कैसे हो|कैसी हो|'
    'kaise ho|kaisi ho|kaisa hai|aap kaise hain)\$',
  );

  static final RegExp _rThanks = RegExp(
    '^(?:thanks|thank you|thank you(?:\\s+very much|\\s+a lot)|thank u|'
    'thanks a lot|thanks a ton|shukriya|dhanyawad|'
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

  // General-knowledge cues. Deliberately conservative: room-status queries
  // ("what's the temperature", "how hot is it", "what's on") never match,
  // so live device state stays the device NLU's job.
  static final RegExp _rGeneral = RegExp(
    '\\b(?:tell me (?:about|something|a|an|more)|'
    'explain(?: to me| this)?|'
    'difference between|compare\\b|comparison of|'
    'which .* (?:better|cheaper|faster|bigger|smaller|lighter)|'
    'history of|meaning of|define\\b|'
    'what (?:is|are|was|were) (?:a|an) |'
    "what(?:'s| is) (?:a|an) |"
    'how (?:do|does|did|would|could|can) .* '
    '(?:work|works|function|happen)|'
    'what happens (?:if|when)|types of)\\b',
  );

  // Follow-up / anaphora cues — short utterances that lean on a previous
  // turn ("which one is cheaper?"). Device words are excluded on purpose.
  static final RegExp _rFollowUp = RegExp(
    '^(?:which one|which of (?:them|those|these)|which of the two|'
    'what about (?:it|that|them|this)|how about (?:it|that|this)|'
    "why(?:'s| is) that|why so|"
    'what about the (?:cheaper|other|second|first|bigger|smaller) one|'
    'and the (?:cheaper|other|second|first|bigger|smaller) one|'
    'the (?:cheaper|other|second|first|bigger|smaller) one|'
    'tell me more|more details|more detail|what else|'
    'কোনটা|কোনটি|'
    'कौन सा|कौन सी|kaun sa|konota|'
    'আরও বলো|और बताও|'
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
  // being captured as general knowledge by `_rGeneral` (e.g. "Explain the
  // current LED configuration."). Educational phrasing without live-state
  // words ("Tell me about temperature sensors") remains generalQuestion.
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

  /// Layer 4: response strategy.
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
      case JuneConvoKind.clarify:
        return JuneConvoRoute.talk;
      case JuneConvoKind.complexRequest:
        // Complex requests need real reasoning; offline, June answers
        // honestly instead of pretending to reason.
        return geminiHasKey ? JuneConvoRoute.reasoning : JuneConvoRoute.talk;
      case JuneConvoKind.generalQuestion:
      case JuneConvoKind.followUp:
        return geminiHasKey ? JuneConvoRoute.gemini : JuneConvoRoute.talk;
      case JuneConvoKind.none:
        return JuneConvoRoute.defer;
    }
  }
}

/// Layer 5: June's voice. Localised variant pools with rotation so she
/// never repeats herself. Pools carry the personality profile directly.
abstract final class JunePersona {
  static String _pick(JuneConvoContext ctx, String key, List<String> pool) {
    final idx = ((ctx.lastVariant[key] ?? -1) + 1) % pool.length;
    ctx.lastVariant[key] = idx;
    return pool[idx];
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
    'At your service. What shall we work on?',
    'Hello. Where do we start?',
    'Here and ready. What do you need?',
    'Good to see you. What are we doing today?',
  ];
  static const List<String> _greetHi = <String>[
    'नमस्ते। बताइए, '
    'आज क्या करना है?',
    'हाज़िर हूँ। '
    'कहाँ से शुरु करें?',
    'नमस्ते। किस मदद '
    'की ज़रूरत है?',
  ];
  static const List<String> _greetBn = <String>[
    'নমস্কার। বলো, '
    'আজ কী করব?',
    'আমি এখানেই আছি। '
    'কোথা থেকে শুরু '
    'করব?',
    'হ্যালো। কী দরকার '
    'বলো তো?',
  ];

  static const List<String> _todEn = <String>[
    'Good {g}. Ready when you are.',
    'Good {g}. What is first on the list?',
    'A good {g} to you too. Where shall we begin?',
  ];
  static const List<String> _todHi = <String>[
    'शुभ {g}। बताइए, '
    'क्या करना है?',
    'सुप्रभात। '
    'आज कहाँ से शुरू '
    'करें?',
  ];
  static const List<String> _todBn = <String>[
    'শুভ {g}। বলো, '
    'কী করতে হবে?',
    'শুভকামনা। '
    'আজ কোথা থেকে '
    'শুরু করব?',
  ];

  static const List<String> _howEn = <String>[
    'Running smoothly. How can I assist you today?',
    'All systems calm and working. What can I do for you?',
    'Steady as ever. What do you need?',
    'Everything in order. How may I help?',
  ];
  static const List<String> _howHi = <String>[
    'सब ठीक चल रहा है। '
    'बताइए, क्या '
    'मदद चाहिए?',
    'मैं ठीक हूँ, '
    'धन्यवाद। '
    'आज क्या करना है?',
    'सब व्यवस्थित '
    'है। कहिए, कैसे '
    'मदद करूँ?',
  ];
  static const List<String> _howBn = <String>[
    'সব ঠিকঠাক চলছে। '
    'বলো, কীভাবে '
    'সাহায়্য করব?',
    'আমি ভালো আছি। '
    'আজ কী করতে হবে?',
    'সব গুছিয়ে আছে। '
    'বলো তো, দরকার কী?',
  ];

  static const List<String> _thanksEn = <String>[
    'Always a pleasure.',
    'Happy to help.',
    'Any time.',
    'Glad it worked.',
  ];
  static const List<String> _thanksHi = <String>[
    'हमेशा हाज़िर।',
    'खुशी हुई।',
    'कभी भी।',
  ];
  static const List<String> _thanksBn = <String>[
    'সবসময় পাশে আছি।',
    'খুশি হলাম।',
    'যখন দরকার, বলো।',
  ];

  static const List<String> _byeEn = <String>[
    'Until next time. I will be here.',
    'Take care. Say the word when you are back.',
    'Goodbye. The room and I will hold the fort.',
  ];
  static const List<String> _byeHi = <String>[
    'फिर मिलेंगे। '
    'मैं यहीं '
    'रहूँगी।',
    'अलविदा। '
    'जब भी बुलाएँगे, '
    'हाज़िर हूँ।',
  ];
  static const List<String> _byeBn = <String>[
    'আবার দেখা হবে। '
    'আমি এখানেই '
    'থাকব।',
    'যতক্ষণ না ডাকছ, '
    'ভালো থাকো।',
  ];

  static const List<String> _whoEn = <String>[
    "I am June, the AI assistant built into Ryvo, made by Aritra "
    'Saha, who goes by Hrik.',
    "I am June, Ryvo's resident AI assistant. Hrik, also known as "
    'Aritra Saha, built me.',
    'June. I live inside Ryvo — I chat, I remember, and I run your '
    'room when a controller is connected.',
  ];
  static const List<String> _whoHi = <String>[
    'मैं जून हूँ, '
    'रायवो की AI '
    'सहायिका। '
    'मुझे ह्रिक '
    'ने बनाया है।',
    'मैं जून हूँ, '
    'रायवो के '
    'अंदर बसी AI '
    'सहायिका। '
    'बताइए, क्या '
    'करना है?',
  ];
  static const List<String> _whoBn = <String>[
    'আমি জুন, রাইভোর '
    'ভেতরের AI '
    'সহকারী। '
    'আমাকে বানিয়েছে '
    'হ্রিক।',
    'আমি জুন — রাইভোর '
    'AI সহকারী। '
    'বলো, কী করতে হবে?',
  ];

  /// Composed capability answers — honest, never exaggerated, aware of the
  /// current connection and Gemini state.
  static String capabilities(
    String lang,
    JuneConvoContext ctx, {
    required bool hardwareAvailable,
    required bool geminiHasKey,
    required int memoryCount,
  }) {
    final openers = <String>[
      'Here is what I genuinely do: ',
      'My honest capabilities: ',
      'In short: ',
    ];
    final buffer = StringBuffer(_pick(ctx, 'capsOpen', openers));
    if (lang == 'hi') {
      buffer.write(
        'मैं अंग्रेज़ी, '
        'हिंदी और '
        'बांग्ला में '
        'बात करती हूँ, '
        'आपकी बताई '
        'बातें याद '
        'रखती हूँ',
      );
    } else if (lang == 'bn') {
      buffer.write(
        'আমি ইংরেজি, '
        'হিন্দি ও '
        'বাংলায় কথা '
        'বলি, তোমার '
        'বলা কথা মনে '
        'রাখি',
      );
    } else {
      buffer.write(
        'I chat in English, Hindi, or Bengali, remember things you '
        'ask me to, and speak my replies aloud',
      );
    }
    if (memoryCount > 0) {
      buffer.write(
        lang == 'hi'
            ? ' (अभी $memoryCount बातें '
                  'याद हैं)'
            : (lang == 'bn'
                  ? ' (এখন $memoryCount টা '
                        'কথা মনে '
                        'আছে)'
                  : ' (holding $memoryCount memories right now)'),
      );
    }
    if (hardwareAvailable) {
      buffer.write(
        lang == 'hi'
            ? ', और आपके कमरे '
                  'के स्विच, '
                  'टाइमर '
                  'और रूटीन '
                  'चला सकती '
                  'हूँ।'
            : (lang == 'bn'
                  ? ', আর তোমার '
                        'ঘরের সুইচ, '
                        'টাইমার '
                        'আর রুটিন '
                        'চালাতে '
                        'পারি।'
                  : ', and I can run your room — switches, timers, '
                      'and routines.'),
      );
    } else {
      buffer.write(
        lang == 'hi'
            ? '। रायवो '
                  'कंट्रोलर '
                  'जुडने पर '
                  'मैं स्विच, '
                  'टाइमर '
                  'और रूटीन '
                  'भी चला '
                  'सकती हूँ।'
            : (lang == 'bn'
                  ? '। রাইভো '
                        'কন্ট্রোলার '
                        'কানেক্ট '
                        'থাকলে '
                        'সুইচ, টাইমার '
                        'আর রুটিনও '
                        'চালাতে '
                        'পারব।'
                  : '. Connect a Ryvo controller and I can also '
                      'run switches, timers, and routines.'),
      );
    }
    buffer.write(
      geminiHasKey
          ? (lang == 'hi'
                ? ' खुले '
                      'सवालों '
                      'के लिए '
                      'मेरा Gemini '
                      'दिमाग़ '
                      'भी जुडा '
                      'है।'
                : (lang == 'bn'
                      ? ' খোলা '
                            'প্রশ্নের '
                            'জন্য '
                            'Gemini-ও '
                            'যুক্ত '
                            'আছে।'
                      : ' A Gemini key is connected, so open-ended '
                          'questions are fair game too.'))
          : (lang == 'hi'
                ? ' खुले '
                      'सवालों '
                      'के लिए '
                      'Settings में Gemini '
                      'की जोड़ें।'
                : (lang == 'bn'
                      ? ' খোলা '
                            'প্রশ্নের '
                            'জন্য '
                            'Settings-এ Gemini '
                            'কী '
                            'যোগ করো।'
                      : ' Add a free Gemini key in Settings and I '
                          'can answer open-ended questions as '
                          'well.')),
    );
    return buffer.toString();
  }

  /// Honest offline answer for questions beyond local NLU's reasoning.
  static String offlineGeneral(String lang, JuneConvoContext ctx) {
    final en = <String>[
      'That one needs my bigger brain. Offline I handle room control, '
      'timers, memory, and small talk — add a free Gemini key in '
      'Settings and I will reason it through properly.',
      'Good question — and past my offline reach. Locally I do room '
      'control, timers, memory, and conversation; a Gemini key in '
      'Settings unlocks the rest.',
      'I could improvise, but you deserve better. Offline I stick to '
      'what I truly know; connect a Gemini key in Settings and ask '
      'me again.',
    ];
    final hi = <String>[
      'यह सवाल '
      'मेरे '
      'ऑफ़लाइन '
      'दिमाग़ '
      'से बाहर '
      'है। '
      'लोकल '
      'रूप से '
      'मैं कमरा, '
      'टाइमर, '
      'याददाश्त '
      'और '
      'छोटी '
      'बातचीत '
      'संभालती '
      'हूँ — Settings '
      'में Gemini '
      'की '
      'जोड़ें, '
      'तो पूरा '
      'जवाब '
      'मिलेगा।',
    ];
    final bn = <String>[
      'এই '
      'প্রশ্নটা '
      'আমার '
      'অফলিন '
      'বুদ্ধির '
      'বাইরে। '
      'লোকালভাবে '
      'আমি ঘর, '
      'টাইমার, '
      'মনে রাখা '
      'আর কথা '
      'বলা '
      'সামলাই — '
      'Settings-এ Gemini '
      'কী '
      'যোগ করলে '
      'পুরো '
      'উত্তর '
      'পাব।',
    ];
    return _pick(
      ctx,
      'offlineGeneral',
      _pool(lang, en, hi, bn),
    );
  }

  /// Follow-up with no live topic: ask for clarification, in character.
  static String clarify(String lang, JuneConvoContext ctx) {
    final en = <String>[
      'I have lost the thread — what are we talking about?',
      'Which one do you mean? Give me a little context and I will '
      'keep up.',
      'Remind me what we were discussing and I will follow.',
    ];
    final hi = <String>[
      'मैं '
      'बात का '
      'धागा '
      'खो '
      'बैठी — '
      'हम किस '
      'बारे '
      'में '
      'बात '
      'कर '
      'रहे '
      'थे?',
      'आपका '
      'मतलब '
      'किससे '
      'है? '
      'थोड़ा '
      'संदर्भ '
      'दें, '
      'मैं '
      'समझ '
      'जापुँगी।',
    ];
    final bn = <String>[
      'সুতোটা '
      'হারিয়ে '
      'ফেলেছি — '
      'আমরা '
      'কী '
      'নিয়ে '
      'কথা '
      'বলছিলাম?',
      'কোনটার '
      'কথা '
      'বলছ? '
      'একটা '
      'বলো তো, '
      'ধরতে '
      'পারব।',
    ];
    return _pick(ctx, 'clarify', _pool(lang, en, hi, bn));
  }

  /// Follow-up offline: acknowledge the topic, be honest about limits.
  static String followUpOffline(
    String lang,
    JuneConvoContext ctx, {
    required String topic,
  }) {
    final short = topic.length > 60 ? topic.substring(0, 60) : topic;
    final en = <String>[
      'About $short — honestly, that reasoning needs my Gemini side, '
      'which is not connected. Offline I can chat, remember, and run '
      'the room.',
      'On $short, offline I can only skim the surface. Add a Gemini '
      'key in Settings and I will give you a real answer.',
    ];
    final hi = <String>[
      '$short '
      'के '
      'बारे '
      'में — '
      'इस '
      'पर '
      'गहराई '
      'से '
      'सोचने '
      'के '
      'लिए '
      'Gemini '
      'चाहिए, '
      'जो '
      'अभी '
      'जुड़ा '
      'नहीं '
      'है। '
      'ऑफ़लाइन '
      'मैं '
      'बातचीत, '
      'याददाश्त '
      'और '
      'कमरा '
      'संभालती '
      'हूँ।',
    ];
    final bn = <String>[
      '$short '
      'নিয়ে — '
      'এটা '
      'ভালোভাবে '
      'ভাবতে '
      'Gemini '
      'লাগবে, '
      'যা '
      'এখনো '
      'যুক্ত '
      'নয়। '
      'অফলিনে '
      'আমি '
      'কথা, '
      'মনে '
      'রাখা '
      'আর '
      'ঘর '
      'সামলাই।',
    ];
    return _pick(ctx, 'followUpOffline', _pool(lang, en, hi, bn));
  }

  /// Persona fallback for utterances the device NLU could not resolve and
  /// no Gemini key exists: honest, useful, in character.
  static String unhandled(String lang, JuneConvoContext ctx) {
    final en = <String>[
      'I did not quite catch that. Offline I am best at room control, '
      'timers, memory, and small talk — say "help" for the quick tour.',
      'That went past me. Try a switch, timer, or memory request — or '
      'say "help" to see what I can do.',
      'Not sure I follow. Locally I run the room, timers, and memory; '
      'a Gemini key in Settings widens the conversation.',
    ];
    final hi = <String>[
      'यह '
      'मैं '
      'समझ '
      'नहीं '
      'पाई। '
      'ऑफ़लाइन '
      'मैं '
      'कमरा, '
      'टाइमर, '
      'याददाश्त '
      'और '
      'छोटी '
      'बातचीत '
      'में '
      'सबसे '
      'अच्छी '
      'हूँ — '
      '"help" '
      'कहें '
      'तो '
      'पूरा '
      'दौरा '
      'दिखाँगी।',
    ];
    final bn = <String>[
      'এটা '
      'আমি '
      'ঠিক '
      'ধরতে '
      'পারিনি। '
      'অফলিনে '
      'আমি '
      'ঘর, '
      'টাইমার, '
      'মনে '
      'রাখা '
      'আর '
      'কথায় '
      'সবচেয়ে '
      'ভালো — '
      '"help" '
      'বললে '
      'পুরো '
      'দৌরা '
      'দেখাব।',
    ];
    return _pick(ctx, 'unhandled', _pool(lang, en, hi, bn));
  }

  /// Generates the persona reply for a locally-handled conversational
  /// intent, composing with the live conversation state.
  static String reply(
    JuneConvoIntent intent,
    String lang,
    JuneConvoContext ctx, {
    required bool hardwareAvailable,
    required bool geminiHasKey,
    required int memoryCount,
  }) {
    switch (intent.kind) {
      case JuneConvoKind.greeting:
        return _pick(ctx, 'greet', _pool(lang, _greetEn, _greetHi, _greetBn));
      case JuneConvoKind.todGreeting:
        final g = intent.tod ?? 'morning';
        final gi = lang == 'hi'
            ? (g == 'morning'
                  ? 'प्रभात'
                  : (g == 'evening'
                        ? 'संध्या'
                        : 'दोपहर'))
            : (lang == 'bn'
                  ? (g == 'morning'
                        ? 'সকাল'
                        : (g == 'evening'
                              ? 'সন্ধ্যা'
                              : 'দুপুর'))
                  : g);
        final t = _pick(ctx, 'tod', _pool(lang, _todEn, _todHi, _todBn));
        return t.replaceAll('{g}', gi);
      case JuneConvoKind.howAreYou:
        return _pick(ctx, 'how', _pool(lang, _howEn, _howHi, _howBn));
      case JuneConvoKind.thanks:
        return _pick(ctx, 'thanks', _pool(lang, _thanksEn, _thanksHi, _thanksBn));
      case JuneConvoKind.farewell:
        return _pick(ctx, 'bye', _pool(lang, _byeEn, _byeHi, _byeBn));
      case JuneConvoKind.whoAreYou:
        return _pick(ctx, 'who', _pool(lang, _whoEn, _whoHi, _whoBn));
      case JuneConvoKind.capabilities:
        return capabilities(
          lang,
          ctx,
          hardwareAvailable: hardwareAvailable,
          geminiHasKey: geminiHasKey,
          memoryCount: memoryCount,
        );
      case JuneConvoKind.complexRequest:
        // Offline: honest about local limits rather than fake reasoning.
        return offlineGeneral(lang, ctx);
      case JuneConvoKind.generalQuestion:
        return offlineGeneral(lang, ctx);
      case JuneConvoKind.followUp:
        return followUpOffline(lang, ctx, topic: ctx.lastTopic ?? '');
      case JuneConvoKind.clarify:
        return clarify(lang, ctx);
      case JuneConvoKind.none:
        return '';
    }
  }
}
