/// Locked manifest of offline, on-device sherpa-onnx v2.0.4 models for June.
///
/// Zero GPL dependencies: no `espeak-ng`, no `piper-phonemize`.
/// All URLs are pinned HTTPS downloads with exact byte sizes and SHA-256 hashes.
library;

enum OfflineModelKind { tts, stt }

class OfflineModelFile {
  const OfflineModelFile({
    required this.url,
    required this.relativePath,
    required this.sizeBytes,
    required this.sha256,
    this.isTarBz2 = false,
    this.extractStripPrefix = '',
    this.skipPrefixes = const <String>[],
  });

  final String url;
  final String relativePath;
  final int sizeBytes;
  final String sha256;
  final bool isTarBz2;
  final String extractStripPrefix;
  final List<String> skipPrefixes;
}

class OfflineModelSpec {
  const OfflineModelSpec({
    required this.id,
    required this.kind,
    required this.lang, // 'en' | 'hi' | 'bn'
    required this.displayName,
    required this.voiceLabel,
    required this.licenseSummary,
    required this.licenseNote,
    required this.installDirName,
    required this.files,
    required this.requiredPaths,
    this.speakerId = 0,
    this.supertonicLang,
    this.extractedSizeMb = 0,
  });

  final String id;
  final OfflineModelKind kind;
  final String lang;
  final String displayName;
  final String voiceLabel;
  final String licenseSummary;
  final String licenseNote;
  final String installDirName;
  final List<OfflineModelFile> files;
  final List<String> requiredPaths;
  final int speakerId;
  final String? supertonicLang;
  final int extractedSizeMb;

  int get totalDownloadBytes =>
      files.fold<int>(0, (sum, f) => sum + f.sizeBytes);

  double get totalDownloadMb => totalDownloadBytes / (1024 * 1024);
}

/// Authoritative locked manifest for June's offline EN/HI/BN STT & TTS.
abstract final class OfflineModelManifest {
  static const String sherpaVersion = '2.0.4';

  // --- Final TTS models (all GPL-free, zero espeak-ng) ---

  static const OfflineModelSpec ttsEn = OfflineModelSpec(
    id: 'tts_en_kokoro_af_bella',
    kind: OfflineModelKind.tts,
    lang: 'en',
    displayName: 'English',
    voiceLabel: 'Offline voice',
    licenseSummary: 'Apache-2.0',
    licenseNote: 'Permissive commercial use. Uses bundled EN lexicon (no espeak-ng).',
    installDirName: 'tts_en_kokoro_v1_0',
    speakerId: 2,
    extractedSizeMb: 165,
    files: <OfflineModelFile>[
      OfflineModelFile(
        url:
            'https://github.com/k2-fsa/sherpa-onnx/releases/download/tts-models/kokoro-int8-multi-lang-v1_0.tar.bz2',
        relativePath: 'kokoro-int8-multi-lang-v1_0.tar.bz2',
        sizeBytes: 132371493,
        sha256:
            '986f8279096a8feeba7debbb229c9d878cb52caed46ad53279b2a0557bf121d7',
        isTarBz2: true,
        extractStripPrefix: 'kokoro-int8-multi-lang-v1_0/',
        // Never extract GPL espeak-ng-data; EN runs strictly via lexicon.
        skipPrefixes: <String>['espeak-ng-data/'],
      ),
    ],
    requiredPaths: <String>[
      'model.int8.onnx',
      'voices.bin',
      'tokens.txt',
      'lexicon-us-en.txt',
      'lexicon-gb-en.txt',
    ],
  );

  static const OfflineModelSpec ttsHi = OfflineModelSpec(
    id: 'tts_hi_supertonic3_sid0',
    kind: OfflineModelKind.tts,
    lang: 'hi',
    displayName: 'Hindi',
    voiceLabel: 'Offline voice',
    licenseSummary: 'MIT code / Open RAIL-M weights',
    licenseNote:
        'Commercial use allowed subject to BigScience Open RAIL-M Attachment A restrictions. No espeak-ng.',
    installDirName: 'tts_hi_supertonic3',
    speakerId: 0,
    supertonicLang: 'hi',
    extractedSizeMb: 139,
    files: <OfflineModelFile>[
      OfflineModelFile(
        url:
            'https://github.com/k2-fsa/sherpa-onnx/releases/download/tts-models/sherpa-onnx-supertonic-3-tts-int8-2026-05-11.tar.bz2',
        relativePath: 'sherpa-onnx-supertonic-3-tts-int8-2026-05-11.tar.bz2',
        sizeBytes: 128774318,
        sha256:
            '82fa96f91c4ef8abaae3a14a3f4153facf88bed821d1f7331cec2700f432c427',
        isTarBz2: true,
        extractStripPrefix: 'sherpa-onnx-supertonic-3-tts-int8-2026-05-11/',
      ),
    ],
    requiredPaths: <String>[
      'duration_predictor.int8.onnx',
      'text_encoder.int8.onnx',
      'vector_estimator.int8.onnx',
      'vocoder.int8.onnx',
      'tts.json',
      'unicode_indexer.bin',
      'voice.bin',
    ],
  );

  static const OfflineModelSpec ttsBn = OfflineModelSpec(
    id: 'tts_bn_coqui_custom_female',
    kind: OfflineModelKind.tts,
    lang: 'bn',
    displayName: 'Bengali',
    voiceLabel: 'Offline voice',
    licenseSummary: 'MIT card (verify dataset)',
    licenseNote:
        'No espeak-ng. HF card is MIT, but README cites IIT Madras IndicTTS & Common Voice — verify before commercial shipping.',
    installDirName: 'tts_bn_coqui_female',
    speakerId: 0,
    extractedSizeMb: 110,
    files: <OfflineModelFile>[
      OfflineModelFile(
        url:
            'https://github.com/k2-fsa/sherpa-onnx/releases/download/tts-models/vits-coqui-bn-custom_female.tar.bz2',
        relativePath: 'vits-coqui-bn-custom_female.tar.bz2',
        sizeBytes: 108053596,
        sha256:
            'a03292d7da03650e892bb1989b40dc2c62574c0d6c34c8bef185fbb3151417a1',
        isTarBz2: true,
        extractStripPrefix: 'vits-coqui-bn-custom_female/',
      ),
    ],
    requiredPaths: <String>['model.onnx', 'tokens.txt'],
  );

  // --- Final STT models (all NeMo CTC int8, MIT / CC-BY-4.0) ---

  static const OfflineModelSpec sttEn = OfflineModelSpec(
    id: 'stt_en_nemo_ctc',
    kind: OfflineModelKind.stt,
    lang: 'en',
    displayName: 'English',
    voiceLabel: 'Offline speech recognition',
    licenseSummary: 'CC-BY-4.0',
    licenseNote: 'Permissive commercial use with NVIDIA attribution.',
    installDirName: 'stt_en_nemo_ctc',
    extractedSizeMb: 167,
    files: <OfflineModelFile>[
      OfflineModelFile(
        url:
            'https://huggingface.co/parismitaglobalsolutions/indicconformer-sherpa-onnx/resolve/main/en/model.int8.onnx',
        relativePath: 'model.int8.onnx',
        sizeBytes: 174610057,
        sha256:
            '28b9261a53028a7c99ff0799f44fb53f19c78b68cc4cf40637ac9c16cb1fbc6f',
      ),
      OfflineModelFile(
        url:
            'https://huggingface.co/parismitaglobalsolutions/indicconformer-sherpa-onnx/resolve/main/en/tokens.txt',
        relativePath: 'tokens.txt',
        sizeBytes: 11433,
        sha256:
            '89c165b98df7af718ec0e872177279bfad4ade51331f1be92753c9583a1ef30d',
      ),
    ],
    requiredPaths: <String>['model.int8.onnx', 'tokens.txt'],
  );

  static const OfflineModelSpec sttHi = OfflineModelSpec(
    id: 'stt_hi_indicconformer',
    kind: OfflineModelKind.stt,
    lang: 'hi',
    displayName: 'Hindi',
    voiceLabel: 'Offline speech recognition',
    licenseSummary: 'MIT',
    licenseNote: 'Permissive commercial use (AI4Bharat IndicConformer).',
    installDirName: 'stt_hi_indicconformer',
    extractedSizeMb: 189,
    files: <OfflineModelFile>[
      OfflineModelFile(
        url:
            'https://huggingface.co/parismitaglobalsolutions/indicconformer-sherpa-onnx/resolve/main/hi/model.int8.onnx',
        relativePath: 'model.int8.onnx',
        sizeBytes: 197595593,
        sha256:
            '915c71e04dd7e5378a4057fdebb252b3a587188e4e99db6d7ce0909ad5ad05fa',
      ),
      OfflineModelFile(
        url:
            'https://huggingface.co/parismitaglobalsolutions/indicconformer-sherpa-onnx/resolve/main/tokens.txt',
        relativePath: 'tokens.txt',
        sizeBytes: 67605,
        sha256:
            'ee60967630213f31951817ac8b402b92ec18cce80718a24a49b388e56672dfb2',
      ),
    ],
    requiredPaths: <String>['model.int8.onnx', 'tokens.txt'],
  );

  static const OfflineModelSpec sttBn = OfflineModelSpec(
    id: 'stt_bn_indicconformer',
    kind: OfflineModelKind.stt,
    lang: 'bn',
    displayName: 'Bengali',
    voiceLabel: 'Offline speech recognition',
    licenseSummary: 'MIT',
    licenseNote: 'Permissive commercial use (AI4Bharat IndicConformer).',
    installDirName: 'stt_bn_indicconformer',
    extractedSizeMb: 189,
    files: <OfflineModelFile>[
      OfflineModelFile(
        url:
            'https://huggingface.co/parismitaglobalsolutions/indicconformer-sherpa-onnx/resolve/main/bn/model.int8.onnx',
        relativePath: 'model.int8.onnx',
        sizeBytes: 197595578,
        sha256:
            'e9120a534f69df065314be468bf15579f1b92a4cd8c07ad119b80b69244718a8',
      ),
      OfflineModelFile(
        url:
            'https://huggingface.co/parismitaglobalsolutions/indicconformer-sherpa-onnx/resolve/main/tokens.txt',
        relativePath: 'tokens.txt',
        sizeBytes: 67605,
        sha256:
            'ee60967630213f31951817ac8b402b92ec18cce80718a24a49b388e56672dfb2',
      ),
    ],
    requiredPaths: <String>['model.int8.onnx', 'tokens.txt'],
  );

  static const List<OfflineModelSpec> all = <OfflineModelSpec>[
    ttsEn,
    ttsHi,
    ttsBn,
    sttEn,
    sttHi,
    sttBn,
  ];

  static OfflineModelSpec? ttsForLang(String lang) {
    final norm = lang.trim().toLowerCase().split(RegExp(r'[-_]')).first;
    return switch (norm) {
      'en' => ttsEn,
      'hi' => ttsHi,
      'bn' => ttsBn,
      _ => null,
    };
  }

  static OfflineModelSpec? sttForLang(String lang) {
    final norm = lang.trim().toLowerCase().split(RegExp(r'[-_]')).first;
    return switch (norm) {
      'en' => sttEn,
      'hi' => sttHi,
      'bn' => sttBn,
      _ => null,
    };
  }
}
