import 'package:ryvo/core/routine_codec.dart';
import 'package:ryvo/core/ryvo_constants.dart';
import 'package:ryvo/june/june_nlu.dart';

class LangDetectResult {
  const LangDetectResult({required this.lang, required this.script});

  final String lang; // en | hi | bn
  final String script; // latin | native
}

class LangMeta {
  LangMeta({
    this.creator = false,
    this.confirmMapped,
    this.memTextRaw,
    this.recall = false,
    this.recallText,
    this.on = false,
    this.off = false,
    this.toggle = false,
    this.everything = false,
    this.neg = false,
    this.remember = false,
    this.forget = false,
    this.memList = false,
    this.status = false,
    this.onOffQ = false,
    this.time = false,
    this.question = false,
    this.routine = false,
    this.create = false,
    this.run = false,
    this.del = false,
    this.stop = false,
    this.routineList = false,
    this.onOff = false,
  });

  final bool creator;
  final String? confirmMapped; // yes | cancel
  String? memTextRaw;
  bool recall;
  String? recallText;
  final bool on;
  final bool off;
  final bool toggle;
  final bool everything;
  final bool neg;
  final bool remember;
  final bool forget;
  final bool memList;
  final bool status;
  final bool onOffQ;
  final bool time;
  final bool question;
  final bool routine;
  final bool create;
  final bool run;
  final bool del;
  final bool stop;
  final bool routineList;
  final bool onOff;
}

class LangRouteResult {
  const LangRouteResult({
    required this.lang,
    required this.script,
    required this.text,
    this.meta,
  });

  final String lang;
  final String script;
  final String? text;
  final LangMeta? meta;
}

class LangRenderResult {
  const LangRenderResult({
    required this.text,
    this.confirmLabel = '',
    this.cancelLabel = '',
  });

  final String text;
  final String confirmLabel;
  final String cancelLabel;
}

/// Pure-Dart port of `firmware/web/src/june_lang.js` (EN/HI/BN native & Latin).
abstract final class JuneLang {
  static const String creatorName = 'Aritra Saha (Hrik)';
  static const String _bnDigits = '০১২৩৪৫৬৭৮৯';
  static const String _hiDigits = '०१२३४५६७८९';
  static const String _u0 = r'(?<![\p{L}\p{N}\p{M}])';
  static const String _u1 = r'(?![\p{L}\p{N}\p{M}])';

  static final RegExp _bnRx = RegExp(r'[\u0980-\u09FF]');
  static final RegExp _hiRx = RegExp(r'[\u0900-\u097F]');

  static final Set<String> _hiLat =
      'kar karo kardo kariye kijiye chalu chaloo jalao jala jalado bujha bujhao bujhado band bandh bund mat nahi nahin batti pankha pankhaa sab sabkuch kaun kaunsa kitna kitne kahan kaha kab kyun kyo kaise yaad bhool radd mita routine banao bana banaiye subah raat shaam dopahar baje ghanta ghante minat minute minit sekand aadha adha dedh roj rozz pratidin somwar sombar mangalwar budhwar guruwar shukrawar shaniwar ravivar'
          .split(' ')
          .toSet();
  static final Set<String> _bnLat =
      'koro kor korun chalu chaloo jalao jala nivo nivao nivhe neba nebhe bondho bondh mat bati baati batti pakha pakhha pakhi shob sob sobkichu koto kothay keno kemon mone bhule radd muchhe mucho muchai routine banao banaiye banan toiri sokal sokale raat sondha sondhe bikele dupure baje ghonta ghanti minit minut sekend aadha adha dedh roj protidin sombar mongolbar budhbar brihospotibar shukrobar shonibar robibar'
          .split(' ')
          .toSet();

  static final Map<String, String> _exact = _buildExact();
  static const List<(String, String)> _pre = <(String, String)>[
    ('जला', 'on'),
    ('ज्बाल', 'on'),
    ('জ্বাল', 'on'),
    ('बुझा', 'off'),
    ('बुझ', 'off'),
    ('বুঝা', 'off'),
    ('নিভ', 'off'),
    ('নেভ', 'off'),
  ];

  static Map<String, String> _buildExact() {
    final map = <String, String>{};
    void add(String src, String dst) {
      for (final k in src.split('|')) {
        map[k] = dst;
      }
    }

    add('लाइट|লাইট|बत्ती|बत्ति|बल्ब|বাতি|বাল্ব|light|lite|batti|bati|baati|bulb', 'light');
    add('पंखा|पंखी|फ्यान|ফ্যান|পাখা|পাখি|fan|pankha|pankhha|pakha|pakhha|pakhi', 'fan');
    add('रिले|রিলে|relay', 'relay');
    add('एलईडी|এলইডি|led', 'led');
    add('ब्राइटनेस|रोशनी|चमक|উজ্জ্বলতা|ব্রাইটনেস|brightness', 'brightness');
    add('सिंक|सिंक्रोनाइजेशन|सिंक्रोनाइज़ेशन|সিঙ্ক|সিংক্রোনাইজেশন|synchronisation|synchronization|sync', 'sync');
    add('मैपिंग|मैप|ম্যাপিং|ম্যাপ|mapping', 'mapping');
    add('रंग|कलर|রঙ|রং|কালার|colour|color', 'color');
    add('नीला|नीले|नीली|নীল|neela|nila', 'blue');
    add('लाल|লাল|laal|lal', 'red');
    add('हरा|हरे|हरी|সবুজ|hara|sobuj|shobuj', 'green');
    add('सफेद|सफ़ेद|সাদা|safed|sada|shada', 'white');
    add('पीला|पीले|হলুদ|peela|pila|holud', 'yellow');
    add('काला|काले|কালো|kaala|kala|kalo', 'black');
    add('नारंगी|কমলা|narangi|komola', 'orange');
    add('बैंगनी|বেগুনি|baingani|beguni', 'purple');
    add('गुलाबी|গোলাপি|gulabi|golapi', 'pink');
    add('प्रतिशत|শতাংশ|percent', 'percent');
    add('ऑटो|অটো|auto', 'auto');
    add('मोड|মোড|mode', 'mode');
    add('चालू|चालु|चलाओ|चला|ऑन|অন|চালু|on|chalu|chaloo', 'on');
    add('बंद|ऑफ|অফ|বন্ধ|off|band|bandh|bund|bondho|bondh', 'off');
    add('और|aur', 'and');
    add('আর|এবং|তথা|ar|ebong', 'and');
    add('ওটা|এটা|সেটা|ওটাকে|এটাকে|ota|oita|eita', 'it');
    add('इसे|उसे|इसको|उसको|isko|usko|ise', 'it');
    add('क्या|किस|কী|কি|kya', 'what');
    add('है|हैं|আছে|ache|hai|hain', 'is');
    add('कौन|কোন|কোনটা|kaun|kon', 'which');
    add('कितने|कितना|কত|koto|kitna|kitne', 'how much');
    add('कहाँ|कहां|কোথায়|kothay|kahan|kaha', 'where');
    add('क्यों|কেন|keno|kyun|kyo', 'why');
    add('कब|কখন|kab|kokhon', 'when');
    add('कैसे|কেমন|kemon|kaise', 'how');
    add('मत|mat', "don't");
    add('नहीं|नही|ना|না|nahi|nahin|na', "don't");
    add('सब|सबकुछ|सारे|সব|সবকিছু|sab|sob|shob|sabkuch', 'everything');
    add('समय|टाइम|সময়|টাইম|time', 'time');
    add('तापमान|তাপমাত্রা|temperature', 'temperature');
    add('नमी|আর্দ্রতা|humidity', 'humidity');
    add('स्टेटस|हालत|स्थिति|স্ট্যাটাস|অবস্থা|status', 'status');
    add('गैस|গ্যাস|gas', 'gas');
    add('मोशन|हलचल|নড়াচড়া|মোশন|motion', 'motion');
    add('रूटीन|रूटिन|রুটিন|routine|rutine', 'routine');
    add('सुबह|ভোর|subah', 'am');
    add('रात|রাত|raat', 'pm');
    add('शाम|सन्ध्या|shaam', 'pm');
    add('दोपहर|দুপুর|dupur|dopahar', 'pm');
    add('बिकेल|bikele', 'pm');
    add('सोमवार|सोम|সোমবার|সোম|somwar|sombar|monday', 'monday');
    add('मंगलवार|मंगल|মঙ্গলবার|মঙ্গল|mongolbar|tuesday', 'tuesday');
    add('बुधवार|बुध|বুধবার|বুধ|budhwar|budhbar|wednesday', 'wednesday');
    add('गुरुवार|गुरु|बृहस्पतिवार|बृहस्पति|বৃহস্পতিবার|বৃহস্পতি|guruwar|thursday', 'thursday');
    add('शुक्रवार|शुक्र|শুক্রবার|শুক্র|shukrawar|shukrobar|friday', 'friday');
    add('शनिवार|शनि|শনিবার|শনি|shaniwar|shonibar|saturday', 'saturday');
    add('रविवार|रवि|রবিবার|রবি|ravivar|ravibar|sunday', 'sunday');
    add('करो|कर|कीजिए|करें|करना|करदो|कि|করো|কর|করুন|করেন|কোরো|কোর|করে|karo|kar|kardo|kariye|kijiye|koro|kor|korun|chalao|ki', '');
    add('दाओ|दे|dao|de|dawa', '');
    add('जलाओ|जला|জ্বালাও|জ্বালা|জ্বালান|jalao|jala', 'on');
    add('बुझाओ|बुझा|বুঝাও|বুঝা|নিভাও|নিভা|নিভিয়ে|নেভা|nivao|nivo|nivhe|neba|bujhao|bujha', 'off');
    add('চালাও|চালান', 'on');
    add('बनाओ|बना|बनाना|बनाइए|বানাও|বানান|বানা|তৈরি|banao|bana|banaiye|toiri', 'create');
    add('मिटाओ|मिटा|মুছে|মুছো|মিটা|mitao|mucho|muchhe', 'delete');
    add('रद्द|রদ্দ|radd', 'cancel');
    add('थाक|থাক|thak|thaak', 'cancel');
    add('দেখাও|dekhao|dikha', 'show');
    add('बताओ|बता|বলো|batao|bolo', 'tell');
    add('लिस्ट|লিস্ট|list', 'list');
    add('टॉगल|টগল|toggle', 'toggle');
    return map;
  }

  static final List<(RegExp, String Function(Match))> _phrases =
      <(RegExp, String Function(Match))>[
        // Rewrite "চালু না বন্ধ" / "चालू ना बंद" as "or" before negation mapping.
        (
          RegExp('$_u0((?:চালু|অন|অফ|বন্ধ|জ্বালা|নিভ|নেভ|বুঝ)(?:\\s*আছে)?)\\s*(?:না|na)\\s*((?:চালু|অন|অফ|বন্ধ|জ্বালা|নিভ|নেভ|বুঝ)(?:\\s*আছে)?)$_u1', caseSensitive: false, unicode: true),
          (m) => '${m.group(1)} or ${m.group(2)}',
        ),
        (
          RegExp('$_u0((?:चालू|ऑन|ऑफ़|ऑफ|बंद|जला|बुझ)(?:\\s*है)?)\\s*(?:ना|na)\\s*((?:चालू|ऑन|ऑफ़|ऑफ|बंद|जला|बुझ)(?:\\s*है)?)$_u1', caseSensitive: false, unicode: true),
          (m) => '${m.group(1)} or ${m.group(2)}',
        ),
        (
          RegExp('$_u0((?:on|off|chalu|chaloo|band|bandh|bund|bondho|bondh|nivo|nivao|jalao|jala)(?:\\s*(?:ache|hai))?)\\s*(?:na|nahi)\\s*((?:on|off|chalu|chaloo|band|bandh|bund|bondho|bondh|nivo|nivao|jalao|jala)(?:\\s*(?:ache|hai))?)$_u1', caseSensitive: false, unicode: true),
          (m) => '${m.group(1)} or ${m.group(2)}',
        ),
        (RegExp('$_u0(?:कितने?|kitne|kitna)\\s*(?:बजे|baje)$_u1', caseSensitive: false, unicode: true), (_) => 'what time'),
        (RegExp('$_u0(?:কটা|কয়টা|koto|koyta)\\s*(?:বাজে|baje)$_u1', caseSensitive: false, unicode: true), (_) => 'what time'),
        (RegExp('$_u0(?:याद\\s*रख(?:ो|ना|िए|ूँ)|yaad\\s*rakh(?:na|o)?)$_u1', caseSensitive: false, unicode: true), (_) => 'remember'),
        (RegExp('$_u0(?:भूल\\s*जा(?:ओ|ना)?|bhool\\s*ja(?:o|na)?)$_u1', caseSensitive: false, unicode: true), (_) => 'forget'),
        (RegExp('$_u0(?:মনে\\s*র(?:খো|াখো|াখন|েখো)|mon\\s*e?\\s*rakho)$_u1', caseSensitive: false, unicode: true), (_) => 'remember'),
        (RegExp('$_u0(?:মনে\\s*আছে|mon\\s*ache)$_u1', caseSensitive: false, unicode: true), (_) => 'do you remember'),
        (RegExp('$_u0(?:ভুলে\\s*(?:যাও|জাও)|bhule\\s*ja(?:o)?)$_u1', caseSensitive: false, unicode: true), (_) => 'forget'),
        (RegExp('$_u0(?:रूटीन|रूटिन|রুটিন|routine|rutine)\\s*(?:चलाओ|चलाना|চালাও|চালান|chalao)$_u1', caseSensitive: false, unicode: true), (_) => 'run routine'),
        (
          RegExp('(?:रूटीन|रूटिन|রুটিন|routine)\\s*(?:बनाओ|बना\\s*दो|बनाना|বানাও|বানান|বানিয়ে\\s*দাও|banao)\\s*([^-:,;]{2,40})', caseSensitive: false),
          (m) => 'create a routine called ${m.group(1)!.replaceAll(RegExp(r'^[\s:,]+|[\s:]+$'), '').trim()}',
        ),
        (
          RegExp('$_u0([^-:,;]{2,40}?)\\s*(?:रूटीन|रूटिन|রুটিন|routine)\\s*(?:बनाओ|बना\\s*दो|বানাও|বানান|banao)$_u1', caseSensitive: false, unicode: true),
          (m) => 'create a routine called ${m.group(1)!.trim()}',
        ),
        (RegExp('$_u0(?:सब\\s*कुछ|सबकुछ|सारे\\s*स्विच|সবকিছু|সব\\s*সুইচ|sab\\s*kuch|shob\\s*kichu)$_u1', caseSensitive: false, unicode: true), (_) => 'everything'),
        (RegExp('$_u0(?:आधा|aadha|adha)\\s*(?:घंटा|घंटे|ghant[ae]?|ঘণ্টা|ঘন্টা|ghonta|ghanti)$_u1', caseSensitive: false, unicode: true), (_) => 'half an hour'),
        (RegExp('$_u0(?:डेढ़|dedh|দেড়)\\s*(?:घंटा|घंटे|ghant[ae]?|ঘণ্টা|ঘন্টা|ghonta|ghanti)$_u1', caseSensitive: false, unicode: true), (_) => '90 minutes'),
        (RegExp('$_u0(?:एक|ek|এক)\\s*(?:घंटा|घंटे|ghant[ae]?|ঘণ্টা|ঘন্টা|ghonta|ghanti|hour)$_u1', caseSensitive: false, unicode: true), (_) => '1 hour'),
        (RegExp('$_u0(?:दो|দুই|dui)\\s*(?:घंटा|घंटे|ghant[ae]?|ঘণ্টা|ঘন্টা|ghonta|ghanti|hours)$_u1', caseSensitive: false, unicode: true), (_) => '2 hours'),
        (RegExp('$_u0(?:तीन|teen|তিন|tin)\\s*(?:घंटे?|ghant[ae]?|ঘণ্টা?|ghonta|hours?)$_u1', caseSensitive: false, unicode: true), (_) => '3 hours'),
        (RegExp('$_u0(?:दस|das|দশ|dosh)\\s*(?:मिनट|minat|minit|মিনিট|minutes?|mins?)$_u1', caseSensitive: false, unicode: true), (_) => '10 minutes'),
        (RegExp('$_u0(?:पांच|पाँच|paanch|panch|পাঁচ)\\s*(?:मिनट|minat|minit|মিনিট|minutes?|mins?)$_u1', caseSensitive: false, unicode: true), (_) => '5 minutes'),
        (RegExp('$_u0(?:पंद्रह|pandrah|পনেরো|ponero)\\s*(?:मिनट|minat|মিনিট|minutes?)$_u1', caseSensitive: false, unicode: true), (_) => '15 minutes'),
        (RegExp('$_u0(?:बीस|bees|বিশ|bish)\\s*(?:मिनट|minat|মিনিট|minutes?)$_u1', caseSensitive: false, unicode: true), (_) => '20 minutes'),
        (RegExp('$_u0(?:तीस|tees|ত্রিশ|trish|tis)\\s*(?:मिनट|minat|মিনিট|minutes?)$_u1', caseSensitive: false, unicode: true), (_) => '30 minutes'),
        (RegExp('$_u0(?:पैंतालीस|paintalis|পঁয়তাল্লিশ|ponyatalish)\\s*(?:मिनट|minat|মিনিট|minutes?)$_u1', caseSensitive: false, unicode: true), (_) => '45 minutes'),
        (RegExp('$_u0(\\d+)\\s*(?:घंटे?|ghant[ae]?|ঘণ্টা|ঘন্টা|ghonta|ghanti|hours?|hrs?)\\s*(?:के\\s*)?(?:बाद|baad|পরে?|pore|por)$_u1', caseSensitive: false, unicode: true), (m) => 'in ${m.group(1)} hours'),
        (RegExp('$_u0(\\d+)\\s*(?:मिनट|minat|minit|মিনিট|minutes?|mins?)\\s*(?:के\\s*)?(?:बाद|baad|পরে?|pore|por)$_u1', caseSensitive: false, unicode: true), (m) => 'in ${m.group(1)} minutes'),
        (RegExp('$_u0(\\d+)\\s*(?:मिनट|minat|মিনিট|minutes?|mins?)\\s*में$_u1', caseSensitive: false, unicode: true), (m) => 'in ${m.group(1)} minutes'),
        (RegExp('$_u0(\\d+)\\s*(?:सेकंड|sekand|সেকেন্ড|seconds?|secs?)\\s*(?:बाद|baad|পরে?|pore|por)$_u1', caseSensitive: false, unicode: true), (m) => 'in ${m.group(1)} seconds'),
        (RegExp('$_u0(?:रात|शाम|दोपहर|raat|shaam|dopahar|রাত|সন্ধ্যা|দুপুর|বিকেল)\\s*(\\d{1,2})(?::(\\d{2}))?\\s*(?:बजे|বাজে|টায়|টা|baje)?', caseSensitive: false, unicode: true), (m) => 'at ${m.group(1)}:${m.group(2) ?? '00'} pm'),
        (RegExp('$_u0(?:सुबह|भोर|subah|সকাল|ভোর|sokal?e?)\\s*(\\d{1,2})(?::(\\d{2}))?\\s*(?:बजे|বাজে|টায়|টা|baje)?', caseSensitive: false, unicode: true), (m) => 'at ${m.group(1)}:${m.group(2) ?? '00'} am'),
        (RegExp('$_u0(\\d{1,2})(?::(\\d{2}))?\\s*(?:बजे|বাজে|টায়|টা)\\s*(?:रात|शाम|raat|রাত|সন্ধ্যা)', caseSensitive: false, unicode: true), (m) => 'at ${m.group(1)}:${m.group(2) ?? '00'} pm'),
        (RegExp('$_u0(\\d{1,2})(?::(\\d{2}))?\\s*(?:बजे|বাজে|টায়|টা)\\s*(?:सुबह|subah|সকাল)', caseSensitive: false, unicode: true), (m) => 'at ${m.group(1)}:${m.group(2) ?? '00'} am'),
        (RegExp('$_u0(?:रोज|रोज़|प्रतिदिन|हर\\s*रोज|roj|pratidin|রোজ|প্রতিদিন)$_u1', caseSensitive: false, unicode: true), (_) => 'every day'),
        (RegExp('$_u0(?:सप्ताह\\s*के?\\s*दिन|हफ़्ते\\s*के?\\s*दिन|weekdays)$_u1', caseSensitive: false, unicode: true), (_) => 'weekdays'),
        (RegExp('$_u0(?:वीकेंड|सप्ताहांत|উইকেন্ড|weekends?)$_u1', caseSensitive: false, unicode: true), (_) => 'weekends'),
      ];

  static String _convDig(String s) => s
      .replaceAllMapped(RegExp(r'[০-৯]'), (m) => '${_bnDigits.indexOf(m.group(0)!)}')
      .replaceAllMapped(RegExp(r'[०-९]'), (m) => '${_hiDigits.indexOf(m.group(0)!)}');

  static LangDetectResult detect(String text) {
    final bnN = _bnRx.allMatches(text).length;
    final hiN = _hiRx.allMatches(text).length;
    if (bnN > 0 || hiN > 0) {
      return LangDetectResult(lang: bnN >= hiN ? 'bn' : 'hi', script: 'native');
    }
    final toks = text
        .toLowerCase()
        .split(RegExp(r'[^\p{L}\p{N}]+', unicode: true))
        .where((w) => w.isNotEmpty);
    var hi = 0;
    var bn = 0;
    for (final w in toks) {
      if (_hiLat.contains(w)) hi++;
      if (_bnLat.contains(w)) bn++;
    }
    if (hi > 0 || bn > 0) {
      return LangDetectResult(lang: bn > hi ? 'bn' : 'hi', script: 'latin');
    }
    return const LangDetectResult(lang: 'en', script: 'latin');
  }

  static String? _mapTok(String w) {
    if (w.isEmpty) return w;
    final lw = w.toLowerCase();
    if (_exact.containsKey(lw)) return _exact[lw];
    for (final pair in _pre) {
      if (pair.$1.length >= 3 && lw.startsWith(pair.$1)) return pair.$2;
    }
    return null;
  }

  static String? toEnglish(String raw, List<String> names) {
    var t = raw.trim();
    if (t.isEmpty) return null;
    t = _convDig(t);

    // Mask configured switch names so dictionary never rewrites user names.
    final uniq = names
        .map((n) => n.trim().toLowerCase())
        .where((n) => n.isNotEmpty)
        .toSet()
        .toList()
      ..sort((a, b) => b.length.compareTo(a.length));
    final pairs = <(String, String)>[];
    for (final n in uniq) {
      final re = RegExp(
        '$_u0${RegExp.escape(n)}$_u1',
        caseSensitive: false,
        unicode: true,
      );
      t = t.replaceAllMapped(re, (_) {
        final tok = '\uE000${pairs.length}\uE001';
        pairs.add((tok, n));
        return tok;
      });
    }

    for (final p in _phrases) {
      t = t.replaceAllMapped(p.$1, p.$2);
    }

    final segs = t.split(RegExp(r'(?=\s)|(?<=\s)'));
    final buf = StringBuffer();
    for (final seg in segs) {
      if (seg.trim().isEmpty) {
        buf.write(seg);
        continue;
      }
      final m = RegExp(r'^([^\p{L}\p{N}\p{M}]*)([\s\S]*?)([^\p{L}\p{N}\p{M}]*)$', unicode: true)
          .firstMatch(seg);
      final e1 = m?.group(1) ?? '';
      final core = m?.group(2) ?? seg;
      final e2 = m?.group(3) ?? '';
      final rep = _mapTok(core) ??
          (_bnRx.hasMatch(core) || _hiRx.hasMatch(core) ? core : core.toLowerCase());
      buf.write('$e1$rep$e2');
    }
    var out = buf.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
    out = out.replaceAllMapped(
      RegExp(r'(?:^|(?<=\s))(am|pm)\s+(\d{1,2})(?::(\d{2}))?(?=\s|$)'),
      (m) => '${m.group(2)}:${m.group(3) ?? '00'} ${m.group(1)}',
    );
    out = out.replaceAllMapped(
      RegExp(r'\bwhat\s+(on|off)\s+is\b', caseSensitive: false),
      (m) => 'what is ${m.group(1)}',
    );
    for (final p in pairs) {
      out = out.replaceAll(p.$1, p.$2);
    }
    return out.isEmpty ? null : out;
  }

  static LangMeta metaOf(String t) {
    bool h(String pat) => RegExp(pat).hasMatch(t);
    return LangMeta(
      on: h(r'\bon\b'),
      off: h(r'\boff\b'),
      toggle: h(r'\btoggle\b'),
      everything: h(r'\beverything\b|\ball\b'),
      neg: h(r"\bdon'?t\b"),
      remember: h(r'\bremember\b'),
      forget: h(r'\bforget\b'),
      memList: h(r'\bmemor|do you remember'),
      status: h(r'\bstatus\b') || h(r"\bwhat (?:is|are)?\s*on\b") || h(r"\bwhat(?:'s| is) on\b"),
      onOffQ: h(r'\b(?:on|off)\b[^?;!.]*\bor\b[^?;!.]*\b(?:on|off)\b') && t.contains('?'),
      time: h(r'\bwhat time\b|\bthe time\b|^time$'),
      question: h(r'\b(?:where|what|which|how|who|why)\b'),
      routine: h(r'\broutine'),
      create: h(r'\bcreate\b'),
      run: h(r'\brun\b'),
      del: h(r'\bdelete\b'),
      stop: h(r'\b(?:stop|cancel)\b'),
      routineList: h(r'\broutine') &&
          h(r'\b(?:list|show|tell|what|which|how many)\b') &&
          !h(r'\b(?:create|run|delete|stop)\b'),
      onOff: h(r'\b(?:on|off)\b'),
    );
  }

  static bool creatorQ(String t) => RegExp(
    r'किसने[\s\S]*?बनाया|तुम्हें\s*किसने\s*बनाया|(?:तुम्हारे?|अपने)\s*(?:मालिक|निर्माता|सृष्टिकर्ता)|किसने\s*बनाई|কে\s*তোমাকে\s*বানিয়েছে|তোমার\s*(?:নির্মাতা|স্রষ্টা)|kisne\s*banaya|tumhe\s*kisne\s*banaya|tomake\s*ke\s*banie?c?he|ke\s*tomake\s*banie?c?he|tomar\s*(?:nirmata|sroshtha|maker)|who\s+made\s+you',
    caseSensitive: false,
  ).hasMatch(t);

  static bool confirmW(String t, String lang) {
    final s = t.trim();
    if (lang == 'hi') {
      return RegExp(
        r'^(?:हाँ|हां|हाँ\s*जी|जी|हाँ\s*करो|हाँ\s*कर\s*दो|कर\s*दो|करदो|ओके|ओक|ठीक\s*है|चलो|हाँ\s*ज़रूर|yes|ok|okay|haan|han|kardo|theek|chalo)[\s।!.,]*$',
        caseSensitive: false,
      ).hasMatch(s);
    }
    return RegExp(
      r'^(?:হ্যাঁ|হাঁ|হ্যাঁ\s*করো|হ্যাঁ\s*করে\s*দাও|করো|করে\s*দাও|ঠিক\s*আছে|আচ্ছা|ওকে|হ্যাঁ\s*জি|yes|ok|okay|hyye|hyan|koro|kore\s*dao|thik\s*ache|achha)[\s।!.,]*$',
      caseSensitive: false,
    ).hasMatch(s);
  }

  static bool cancelW(String t, String lang) {
    final s = t.trim();
    if (lang == 'hi') {
      return RegExp(
        r'^(?:नहीं|नही|ना|ना\s*ना|मत\s*करो|मत\s*कर|रद्द|रद्द\s*करो|छोड़ो|नो|no|nahi|nahin|na|mat\s*karo|cancel|radd|chhodo)[\s।!.,]*$',
        caseSensitive: false,
      ).hasMatch(s);
    }
    return RegExp(
      r'^(?:না|না\s*না|না\s*থাক|থাক|মানা|মানা\s*করো|বাদ\s*দাও|রদ্দ|রদ্দ\s*করো|নো|no|na|na\s*thak|thak|mana|bad\s*dao|cancel)[\s।!.,]*$',
      caseSensitive: false,
    ).hasMatch(s);
  }

  static String? _memTextRaw(String raw) {
    for (final re in <RegExp>[
      RegExp('$_u0(?:याद\\s*रख(?:ो|ना|िए|ूँ)|yaad\\s*rakh(?:na|o)?|মনে\\s*র(?:খো|াখো|াখন|েখো)|mon\\s*e?\\s*rakho)$_u1', caseSensitive: false, unicode: true),
      RegExp('${_u0}remember(?:\\s+(?:that|this|it))?$_u1', caseSensitive: false, unicode: true),
    ]) {
      final m = re.firstMatch(raw);
      if (m != null) {
        final tail = raw.substring(m.end).replaceFirst(RegExp(r'^[\s,:;।-]+'), '').trim();
        return tail.isEmpty ? null : tail;
      }
    }
    return null;
  }

  static String? _recallFrom(List<String> memories, String raw, String norm) {
    final mem = memories.map((x) => x.trim()).where((x) => x.isNotEmpty).toList();
    if (mem.isEmpty) return null;
    final stripRx = RegExp(
      r'(?:\b|(?<=[\s]))(?:where|what|which|how|who|why|is|are|the|a|an|my|me|did|i|you|do|does|know|tell|about|it|hai|hain|ache|kya|ki|kothay|kahan|है|कहाँ|আছে|কী|কোথায়)\b',
    );
    for (final src in <String>[raw, norm]) {
      final toks = src
          .toLowerCase()
          .replaceAll(stripRx, ' ')
          .split(RegExp(r'[^\p{L}\p{N}\p{M}]+', unicode: true))
          .where((w) => w.length >= 3)
          .toList();
      if (toks.isEmpty) continue;
      var best = -1;
      var bs = 0;
      for (var i = 0; i < mem.length; i++) {
        final xl = mem[i].toLowerCase();
        final sc = toks.where(xl.contains).length;
        if (sc > bs) {
          bs = sc;
          best = i;
        }
      }
      if (best >= 0) return mem[best];
    }
    return null;
  }

  static LangRouteResult route(String raw, JuneNluContext ctx) {
    final d = detect(raw);
    if (ctx.memory.pendingConfirm != null) {
      final t2 = raw
          .trim()
          .toLowerCase()
          .replaceAll(RegExp(r'[.!?,;:\u0964]+$'), '');
      final enH = JuneNlu.isConfirmWord(t2);
      final enC = JuneNlu.isCancelWord(t2);
      if (!(d.lang == 'en' && (enH || enC))) {
        for (final l in const <String>['hi', 'bn']) {
          if (confirmW(raw, l)) {
            return LangRouteResult(
              lang: l,
              script: d.script,
              text: 'yes',
              meta: LangMeta(confirmMapped: 'yes'),
            );
          }
          if (cancelW(raw, l)) {
            return LangRouteResult(
              lang: l,
              script: d.script,
              text: 'cancel',
              meta: LangMeta(confirmMapped: 'cancel'),
            );
          }
        }
      }
    }

    if (d.lang == 'en') {
      return LangRouteResult(
        lang: d.lang,
        script: d.script,
        text: raw.trim(),
      );
    }
    if (creatorQ(raw)) {
      return LangRouteResult(
        lang: d.lang,
        script: d.script,
        text: 'who made you',
        meta: LangMeta(creator: true),
      );
    }
    final norm = toEnglish(raw, ctx.names);
    if (norm == null) {
      return LangRouteResult(lang: d.lang, script: d.script, text: null);
    }
    final m = metaOf(norm);
    if (m.remember) {
      m.memTextRaw = _memTextRaw(raw) ??
          norm.replaceFirst(RegExp(r'^.*?\bremember\b(?:\s+(?:that|this|it))?[\s,:]*'), '').trim();
    }
    if (m.question &&
        !m.on &&
        !m.off &&
        !m.everything &&
        !m.remember &&
        !m.forget &&
        !m.routine &&
        !m.status &&
        !m.neg &&
        !m.time &&
        !m.memList) {
      final rc = _recallFrom(ctx.memories, raw, norm);
      if (rc != null) {
        m.recall = true;
        m.recallText = rc;
      }
    }
    return LangRouteResult(
      lang: d.lang,
      script: d.script,
      text: norm,
      meta: m,
    );
  }

  static String numL(Object n, String lang) {
    final s = '$n';
    if (lang == 'bn') {
      return s.replaceAllMapped(RegExp(r'\d'), (m) => _bnDigits[int.parse(m.group(0)!)]);
    }
    if (lang == 'hi') {
      return s.replaceAllMapped(RegExp(r'\d'), (m) => _hiDigits[int.parse(m.group(0)!)]);
    }
    return s;
  }

  static String formatDur(num sec, String lang) {
    final n = sec.round().clamp(0, 1 << 30);
    final h = n ~/ 3600;
    final m = (n % 3600) ~/ 60;
    final s = n % 60;
    final parts = <String>[];
    if (lang == 'hi') {
      if (h > 0) parts.add('${numL(h, lang)} ${h == 1 ? 'घंटा' : 'घंटे'}');
      if (m > 0) parts.add('${numL(m, lang)} मिनट');
      if (parts.isEmpty) parts.add('${numL(s, lang)} सेकंड');
    } else {
      if (h > 0) parts.add('${numL(h, lang)} ঘণ্টা');
      if (m > 0) parts.add('${numL(m, lang)} মিনিট');
      if (parts.isEmpty) parts.add('${numL(s, lang)} সেকেন্ড');
    }
    return parts.join(' ');
  }

  static String voiceNote(String lang) => lang == 'hi'
      ? '(इस फ़ोन में हिंदी आवाज़ नहीं है, इसलिए यह जवाब बोल नहीं पाऊँगी।)'
      : '(এই ফোনে বাংলা ভয়েস নেই, তাই এই উত্তরটা পড়ে শোনাতে পারছি না।)';

  /// Honest limitation note: the language HAS voices on this phone, but
  /// none of them verify as female. June still speaks with the best
  /// available voice — she never pretends it is her female voice.
  static String femaleVoiceNote(String lang) => lang == 'hi'
      ? '(इस फ़ोन में जून की जैसी कोई पुष्ट महिला हिंदी आवाज़ नहीं मिली, '
            'इसलिए यह जवाब बोलते समय मेरी आवाज़ अलग सुनाई दे सकती है।)'
      : (lang == 'bn'
            ? '(এই ফোনে জুনের মতো কোনো যাচাই করা নারী বাংলা ভয়েস পাইনি, '
                  'তাই এই উত্তর বলার সময় আমার গলা আলাদা শোনাতে পারে।)'
            : "(I couldn't find a verified female voice for this language "
                  'on this phone, so my voice may sound different for '
                  'this reply.)');

  static String secretRefusal(String lang) => lang == 'hi'
      ? 'पासवर्ड, पिन या कीज़ कुछ भी मैं याद नहीं रखती।'
      : (lang == 'bn'
            ? 'পাসওয়ার্ড, পিন বা কি কিছুই আমি মনে রাখি না।'
            : "I won't store passwords or keys in my memory.");

  /// Localized explanation used when the user asks for a room-control or
  /// room-status action while no authenticated Ryvo controller is attached.
  static String noController(String lang) => lang == 'hi'
      ? 'इसके लिए रायवो कंट्रोलर चाहिए। किसी रायवो बोर्ड से कनेक्ट होकर साइन इन '
        'करें, फिर मैं आपका कमरा कंट्रोल कर सकूँगी।'
      : (lang == 'bn'
            ? 'এর জন্য একটা রাইভো কন্ট্রোলার দরকার। কোনো রাইভো বোর্ডে কানেক্ট '
              'করে সাইন ইন করলে আমি তোমার ঘর কন্ট্রোল করতে পারব।'
            : 'That needs a Ryvo controller. Connect and sign in to a Ryvo '
              'board first, then I can control your room.');

  /// Localized label for hardware-unavailable confirm refusals.
  static String confirmBlockedNoController(String lang) => lang == 'hi'
      ? 'अभी कोई रायवो कंट्रोलर कनेक्टेड नहीं है, इसलिए मैं यह कर नहीं सकती।'
      : (lang == 'bn'
            ? 'এখন কোনো রাইভো কন্ট্রোলার কানেক্টেড নেই, তাই এটা করতে পারছি না।'
            : 'No Ryvo controller is connected right now, so I cannot do '
              'that.');

  static String _jnL(List<String> xs, String lang) {
    final and = lang == 'hi' ? 'और' : 'এবং';
    if (xs.isEmpty) return '';
    if (xs.length == 1) return xs.first;
    if (xs.length == 2) return '${xs[0]} $and ${xs[1]}';
    return '${xs.sublist(0, xs.length - 1).join(', ')} $and ${xs.last}';
  }

  static String _nm(JuneNluContext ctx, int idx) {
    if (idx >= 0 && idx < ctx.names.length && ctx.names[idx].trim().isNotEmpty) {
      return ctx.names[idx].trim();
    }
    return RyvoConstants.defaultSwitchNames[idx];
  }

  static LangRenderResult render(
    JuneNluResult out,
    LangMeta? meta,
    JuneNluContext ctx,
    String lang,
  ) {
    final hi = lang == 'hi';
    final onStr = hi ? 'चालू' : 'চালু';
    final offStr = hi ? 'बंद' : 'বন্ধ';
    final confirmBtn = hi ? 'सभी 8 चालू करें' : 'সব ৮টি চালু করো';
    final confirmBtnT = hi ? 'सभी 8 शेड्यूल करें' : 'সব ৮টি শিডিউল করো';
    final cancelBtn = hi ? 'रद्द करें' : 'বাতিল';

    if (meta?.creator == true) {
      return LangRenderResult(
        text: hi
            ? "मैं जून हूँ। मुझे अरित्र साहा ने बनाया, जो 'हृक' कहलाते हैं।"
            : "আমি জুন। আমাকে বানিয়েছেন অরিত্র সাহা, যিনি 'হৃক' নামে পরিচিত।",
      );
    }
    if (out.needsConfirmation) {
      final pc = out.memory.pendingConfirm;
      if (pc != null && pc.type == 'timer_all_on') {
        final d = formatDur(pc.seconds, lang);
        return LangRenderResult(
          text: hi ? 'सब आठों स्विच $d में चालू होंगे।' : 'সব আটটা সুইচ $d পরে চালু হবে।',
          confirmLabel: confirmBtnT,
          cancelLabel: cancelBtn,
        );
      }
      return LangRenderResult(
        text: hi ? 'क्या मैं सब आठों स्विच चालू कर दूँ?' : 'সব ৮টা সুইচ চালু করব?',
        confirmLabel: confirmBtn,
        cancelLabel: cancelBtn,
      );
    }

    final reps = <String>[];
    final sw = <String, List<int>>{};
    final all = <String>[];
    for (final a in out.actions) {
      switch (a.type) {
        case 'switch':
          (sw[a.actionStr!] ??= <int>[]).add(a.idx!);
        case 'all_switches':
          all.add(a.actionStr!);
        case 'memory_add':
          final t = meta?.memTextRaw ?? a.text ?? '';
          reps.add(hi ? 'याद रख लिया: $t।' : 'মনে রাখলাম: $t।');
        case 'memory_del':
          reps.add(hi ? 'भूल गई।' : 'ভুলে গেলাম।');
        case 'memory_del_last':
          reps.add(hi ? 'मिटा दिया।' : 'মুছে দিলাম।');
        case 'memory_correct':
          reps.add(hi ? 'याददाश्त अपडेट कर दी।' : 'স্মৃতি আপডেট করলাম।');
        case 'memory_recall_subject' || 'memory_review_uncertain':
          reps.add(out.reply);
        case 'routine_save':
          final steps = (a.steps ?? const <RoutineStep>[])
              .map((s) {
                if (s.kind == RoutineStepKind.wait) {
                  return '${formatDur(s.waitSeconds, lang)} ${hi ? 'रुको' : 'অপেক্ষা'}';
                }
                if (s.kind == RoutineStepKind.allOff) return hi ? 'सब बंद' : 'সব বন্ধ';
                return '${_nm(ctx, s.channel - 1)} ${s.turnOn ? onStr : offStr}';
              })
              .join(', ');
          reps.add(hi
              ? "रूटीन '${a.name}' सेव कर दिया: $steps।"
              : "রুটিন '${a.name}' সেভ করলাম: $steps।");
        case 'routine_run':
          final rn = a.slot != null && a.slot! < ctx.routines.length
              ? (ctx.routines[a.slot!]?.name ?? '')
              : '';
          reps.add(hi ? "रूटीन '$rn' चालू कर दिया।" : "রুটিন '$rn' চালু করলাম।");
        case 'routine_delete':
          final rn = a.slot != null && a.slot! < ctx.routines.length
              ? (ctx.routines[a.slot!]?.name ?? '')
              : '';
          reps.add(hi ? "रूटीन '$rn' हटा दिया।" : "রুটিন '$rn' মুছে দিলাম।");
        case 'routine_stop':
          reps.add(hi ? 'रूटीन रोक दिया।' : 'রুটিন থামিয়ে দিলাম।');
        case 'timer_set':
          final n = a.target == 9 ? (hi ? 'सब' : 'সব') : _nm(ctx, a.target! - 1);
          final act = a.actInt == 1 ? onStr : offStr;
          final d = formatDur(a.seconds ?? 0, lang);
          reps.add(hi ? '$n $act हो जाएगा $d में।' : '$d পরে $n $act হবে।');
        case 'timer_cancel' || 'timer_cancel_all':
          reps.add(hi ? 'टाइमर रद्द कर दिया।' : 'টাইমার বাতিল করলাম।');
        case 'relay_led_sync':
          final on = a.flag == true;
          reps.add(
            hi
                ? 'एलईडी सिंक ${on ? 'चालू' : 'बंद'} कर दिया।'
                : 'এলইডি সিঙ্ক ${on ? 'চালু' : 'বন্ধ'} করলাম।',
          );
        case 'relay_led_brightness':
          final pct = numL(a.value ?? 0, lang);
          reps.add(
            hi ? 'एलईडी ब्राइटनेस $pct% सेट कर दी।' : 'এলইডি ব্রাইটনেস $pct% সেট করলাম।',
          );
        case 'relay_led_map':
          final mask = numL(a.value ?? 0, lang);
          reps.add(
            hi ? 'एलईडी मैप मास्क $mask सेट कर दिया।' : 'এলইডি ম্যাপ মাস্ক $mask সেট করলাম।',
          );
        case 'relay_led_enabled':
          final ch = numL((a.idx ?? 0) + 1, lang);
          final en = a.flag == true;
          reps.add(
            hi
                ? 'रिले $ch की एलईडी मैपिंग ${en ? 'चालू' : 'बंद'} कर दी।'
                : 'রিলে $ch-এর এলইডি ম্যাপিং ${en ? 'চালু' : 'বন্ধ'} করলাম।',
          );
        case 'relay_led_color':
          final ch = numL((a.idx ?? 0) + 1, lang);
          final slot = a.flag == false ? (hi ? 'बंद (OFF)' : 'বন্ধ (OFF)') : (hi ? 'चालू (ON)' : 'চালু (ON)');
          final col = a.colorName ?? JuneNlu.formatLedColor(a.value);
          reps.add(
            hi
                ? 'रिले $ch की एलईडी का $slot रंग $col सेट कर दिया।'
                : 'রিলে $ch-এর এলইডি-র $slot রঙ $col সেট করলাম।',
          );
      }
    }

    for (final k in const <String>['turn_on', 'turn_off', 'toggle']) {
      final xs = sw[k];
      if (xs == null || xs.isEmpty) continue;
      final names = _jnL(xs.map((x) => _nm(ctx, x)).toList(), lang);
      reps.add(
        switch (k) {
          'turn_on' => hi ? '$names चालू कर दिया।' : '$names চালু করলাম।',
          'turn_off' => hi ? '$names बंद कर दिया।' : '$names বন্ধ করলাম।',
          _ => hi ? '$names टॉगल कर दिया।' : '$names টগল করলাম।',
        },
      );
    }
    for (final a in all) {
      if (a == 'turn_off') {
        reps.add(hi ? 'सब बंद कर दिया।' : 'সব বন্ধ করলাম।');
      } else if (a == 'turn_on') {
        reps.add(hi ? 'सब आठों चालू कर दिए।' : 'সব আটটা চালু করলাম।');
      }
    }
    if (reps.isNotEmpty) return LangRenderResult(text: reps.join(' '));

    if (meta != null) {
      if (meta.confirmMapped != null) {
        return LangRenderResult(
          text: meta.confirmMapped == 'yes'
              ? (hi ? 'बहुत देर हो गई, कुछ नहीं किया।' : 'অনেক দেরি হয়ে গেছে, কিছু করিনি।')
              : (hi ? 'कोई बात नहीं, कुछ नहीं छुआ।' : 'ঠিক আছে, কিছু করিনি।'),
        );
      }
      if (meta.time) {
        final h = ctx.now.hour;
        final m = ctx.now.minute;
        final t12 =
            '${numL(h % 12 == 0 ? 12 : h % 12, lang)}:${numL(m.toString().padLeft(2, '0'), lang)} ${h >= 12 ? 'PM' : 'AM'}';
        return LangRenderResult(
          text: hi ? 'अभी समय $t12 है।' : 'এখন সময় $t12।',
        );
      }
      if (meta.memList) {
        final mem = ctx.memories.where((x) => x.trim().isNotEmpty).toList();
        if (mem.isEmpty) {
          return LangRenderResult(
            text: hi
                ? 'अभी कुछ याद नहीं है। याद रखो कहें, मैं रख लूँगी।'
                : "এখনো কিছু মনে নেই। 'মনে রেখো' বললে রেখে দেব।",
          );
        }
        final list = <String>[
          for (var i = 0; i < mem.length && i < 10; i++)
            '${numL(i + 1, lang)}) ${mem[i]}',
        ].join('; ');
        return LangRenderResult(
          text: hi
              ? 'मुझे ${numL(mem.length, lang)} बातें याद हैं: $list।'
              : 'আমার ${numL(mem.length, lang)} টা কথা মনে আছে: $list।',
        );
      }
      if (meta.recall && meta.recallText != null) {
        return LangRenderResult(
          text: hi
              ? 'आपने कहा था: ${meta.recallText}।'
              : 'তুমি বলেছিলে: ${meta.recallText}।',
        );
      }
      if (meta.status || meta.onOffQ) {
        final on = <String>[];
        var known = 0;
        for (var i = 0; i < 8 && i < ctx.relays.length; i++) {
          if (ctx.relays[i] == true) on.add(_nm(ctx, i));
          if (ctx.relays[i] != null) known++;
        }
        if (known == 0) {
          return LangRenderResult(
            text: hi ? 'स्विच की स्थिति पता नहीं।' : 'সুইচের অবস্থা জানি না।',
          );
        }
        return LangRenderResult(
          text: on.isNotEmpty
              ? (hi ? 'चालू: ${_jnL(on, lang)}।' : 'চালু: ${_jnL(on, lang)}।')
              : (hi ? 'सारे स्विच बंद हैं।' : 'সব সুইচ বন্ধ।'),
        );
      }
      if (meta.routineList) {
        final rts = ctx.routines.whereType<RoutineDef>().toList();
        if (rts.isEmpty) {
          return LangRenderResult(
            text: hi
                ? 'अभी कोई रूटीन नहीं है। रूटीन बनाओ कहें या Settings में जोड़ें।'
                : "এখনো কোনো রুটিন নেই। 'রুটিন বানাও' বলো বা Settings এ যোগ করো।",
          );
        }
        final l = rts.map((r) => r.name).join(', ');
        return LangRenderResult(
          text: hi
              ? 'आपकी ${numL(rts.length, lang)} रूटीन: $l।'
              : 'তোমার ${numL(rts.length, lang)} টা রুটিন: $l।',
        );
      }
      if (meta.stop && meta.routine) {
        return LangRenderResult(
          text: hi ? 'कोई रूटीन नहीं चल रहा।' : 'কোনো রুটিন চলছে না।',
        );
      }
      if (meta.neg) {
        return LangRenderResult(
          text: hi ? 'छोड़ दिया, कुछ नहीं छुआ।' : 'ছেড়ে দিলাম, কিছু করিনি।',
        );
      }
      if (meta.onOff) {
        return LangRenderResult(
          text: hi ? 'कौन सा स्विच?' : 'কোন সুইচ?',
        );
      }
    }

    if (out.handled) return LangRenderResult(text: out.reply);
    return LangRenderResult(
      text: hi
          ? 'यह ठीक से समझ नहीं पाई। जैसे: पंखा चालू करो, लाइट बंद करो।'
          : 'ঠিক ধরতে পারিনি। যেমন: পাখা চালু করো, লাইট বন্ধ করো।',
    );
  }
}
