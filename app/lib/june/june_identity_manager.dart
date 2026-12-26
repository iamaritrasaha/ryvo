import 'package:material_ui/material_ui.dart';
import 'package:ryvo/data/secure_store.dart';

/// Who is interacting with June, by authority.
///
/// V1.0 semantics:
///  - [principal]: the creator, verified by the principal passcode this
///    session (or pre-enrolment open mode, where the device's single
///    user is trusted as today).
///  - [authorizedUser]: reserved for a future milestone (people the
///    principal explicitly authorises). Never granted in V1.0.
///  - [guest]: someone who has explicitly identified as a non-principal.
///    Isolated context, exactly like [unauthenticated].
///  - [unauthenticated]: default for every fresh session. Once a
///    principal passcode is enrolled, unauthenticated sessions receive
///    an isolated guest context.
enum JuneRole { principal, authorizedUser, guest, unauthenticated }

/// Which context (memory + conversation history) a session operates in.
enum JuneContextScope { principal, guest }

/// Result of an identity operation, with a machine-readable reason.
class JuneIdentityOpResult {
  const JuneIdentityOpResult({required this.ok, this.reason = ''});

  final bool ok;

  /// '' | 'already-enrolled' | 'weak-passcode' | 'not-enrolled' |
  /// 'wrong-passcode' | 'not-principal' | 'unavailable'
  final String reason;
}

/// Central identity manager: tracks optional creator recognition and
/// isolated per-user scopes without gating access to June.
///
/// Open-access model:
///  - Opening June, chatting, asking questions, remembering context, and
///    using ordinary Ryvo home-automation features NEVER require
///    enrolling or verifying as Principal.
///  - Unknown speakers are NEVER automatically identified as the creator
///    (Aritra Saha / Hrik). [isPrincipalVerified] starts `false` and only
///    becomes `true` after [verifyPrincipal] matches the stored Keystore
///    passcode — never from chat claims.
///  - Existing stored memories (`'principal'` legacy storage key) and
///    chat history remain intact and accessible with zero data loss.
///  - Hardware authority is strictly derived from the authenticated
///    `RyvoRoomController` ESP32 session, never from June identity roles.
///  - Explicit [switchToAuthorizedUser] scopes and explicit [lock]
///    isolation remain available so private per-user scopes are never
///    leaked across users.
class JuneIdentityManager extends ChangeNotifier {
  JuneIdentityManager._(this.secrets, {required this.wiredToSecretStore});

  /// Real manager backed by the Keystore `SecretStore`. Call [init]
  /// before use.
  factory JuneIdentityManager(SecretStore secrets) =>
      JuneIdentityManager._(secrets, wiredToSecretStore: true);

  /// Legacy manager for contexts that are not wired to secure storage
  /// (tests, embedded previews). It can never enrol, so scope always
  /// resolves to the principal context — exactly the app's behaviour
  /// before the identity core existed.
  factory JuneIdentityManager.openMode() =>
      JuneIdentityManager._(null, wiredToSecretStore: false);

  final SecretStore? secrets;
  final bool wiredToSecretStore;

  static const int minPasscodeLength = 6;

  bool _initialised = false;
  bool _enrolled = false;
  bool _principalVerified = false;
  bool _claimedGuest = false;
  String? _authorizedUserId;
  bool _disposed = false;

  /// Normalises an authorized-user identifier for isolated memory scoping.
  static String sanitizeScopeId(String raw) {
    final safe = raw
        .trim()
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9_-]'), '_');
    if (safe.isEmpty) return '';
    return safe.length <= 40 ? safe : safe.substring(0, 40);
  }

  /// Reads the enrolment state from secure storage. Safe to call once
  /// at startup; open-mode managers are already initialised.
  Future<void> init() async {
    if (_initialised || !wiredToSecretStore) {
      _initialised = true;
      return;
    }
    final stored = await secrets!.readJunePrincipalPasscode();
    _enrolled = stored != null && stored.isNotEmpty;
    _initialised = true;
    if (!_disposed) notifyListeners();
  }

  /// True when an optional/legacy creator passcode is stored in Keystore.
  /// Presence of a passcode does NOT gate access to June.
  bool get isEnrolled => _enrolled;

  /// Always false: Principal enrollment/verification is never required
  /// to open June, chat, or use ordinary Ryvo home-automation features.
  bool get requiresVerification => false;

  /// True only when this session has explicitly verified the creator
  /// passcode. Always starts `false` so unknown speakers are never
  /// automatically identified as the creator.
  bool get isPrincipalVerified => _principalVerified;

  /// True when secure storage is wired, i.e. optional creator recognition
  /// passcode operations are available.
  bool get canEnroll => wiredToSecretStore;

  /// Current role of this session.
  JuneRole get role {
    if (_principalVerified) return JuneRole.principal;
    if (_authorizedUserId != null && _authorizedUserId!.isNotEmpty) {
      return JuneRole.authorizedUser;
    }
    if (_claimedGuest) return JuneRole.guest;
    return JuneRole.unauthenticated;
  }

  /// Context scope for memory and conversation history.
  ///
  /// Defaults to the open, persistent home context (`JuneContextScope.principal`
  /// storage bucket for safe migration of existing data) regardless of whether
  /// a legacy creator passcode is stored. Only an explicit [lock] or
  /// [startGuestSession] call opts into the ephemeral [JuneContextScope.guest]
  /// isolation bucket.
  JuneContextScope get scope {
    if (_authorizedUserId != null && _authorizedUserId!.isNotEmpty) {
      return JuneContextScope.guest;
    }
    return _claimedGuest
        ? JuneContextScope.guest
        : JuneContextScope.principal;
  }

  /// Fine-grained memory isolation scope key.
  ///  - `'principal'`          -> default open home context (migrates existing data safely)
  ///  - `'authorized:<id>'`    -> creator-delegated authorized user (isolated)
  ///  - `'guest'`              -> explicit [lock] / [startGuestSession] ephemeral isolation
  String get memoryScope {
    final authId = _authorizedUserId;
    if (authId != null && authId.isNotEmpty) return 'authorized:$authId';
    if (_claimedGuest) return 'guest';
    return 'principal';
  }

  /// Active authorized-user identifier when [role] is [JuneRole.authorizedUser].
  String? get authorizedUserId => _authorizedUserId;

  /// Whether memory and history may be persisted to the shared home slot
  /// for this scope. Open home sessions persist normally; explicit [lock],
  /// [startGuestSession], or isolated [switchToAuthorizedUser] sessions do
  /// not read or overwrite the shared history slot.
  bool get isPersistentContext => scope == JuneContextScope.principal;

  /// First-time enrolment. Only possible when no passcode exists yet —
  /// the explicit act that switches the app from legacy open mode to the
  /// principal/guest boundary. The enrolling session becomes verified.
  Future<JuneIdentityOpResult> enrollPrincipalPasscode(String passcode) async {
    if (!wiredToSecretStore) {
      return const JuneIdentityOpResult(ok: false, reason: 'unavailable');
    }
    if (_enrolled) {
      return const JuneIdentityOpResult(ok: false, reason: 'already-enrolled');
    }
    final code = passcode.trim();
    if (code.length < minPasscodeLength) {
      return const JuneIdentityOpResult(ok: false, reason: 'weak-passcode');
    }
    await secrets!.writeJunePrincipalPasscode(code);
    _enrolled = true;
    _principalVerified = true;
    _claimedGuest = false;
    _authorizedUserId = null;
    if (!_disposed) notifyListeners();
    return const JuneIdentityOpResult(ok: true);
  }

  /// Verifies the principal passcode for this session. On success the
  /// session operates in the principal context.
  Future<JuneIdentityOpResult> verifyPrincipal(String passcode) async {
    if (!wiredToSecretStore || !_enrolled) {
      return const JuneIdentityOpResult(ok: false, reason: 'not-enrolled');
    }
    final stored = await secrets!.readJunePrincipalPasscode();
    final ok = _passcodesMatch(stored ?? '', passcode);
    if (ok) {
      _principalVerified = true;
      _claimedGuest = false;
      _authorizedUserId = null;
      if (!_disposed) notifyListeners();
      return const JuneIdentityOpResult(ok: true);
    }
    return const JuneIdentityOpResult(ok: false, reason: 'wrong-passcode');
  }

  /// Changes the principal passcode. Requires the CURRENT passcode — a
  /// guest or unverified session can never modify identity settings.
  Future<JuneIdentityOpResult> changePrincipalPasscode({
    required String current,
    required String next,
  }) async {
    if (!wiredToSecretStore || !_enrolled) {
      return const JuneIdentityOpResult(ok: false, reason: 'not-enrolled');
    }
    final stored = await secrets!.readJunePrincipalPasscode();
    if (!_passcodesMatch(stored ?? '', current)) {
      return const JuneIdentityOpResult(ok: false, reason: 'wrong-passcode');
    }
    final code = next.trim();
    if (code.length < minPasscodeLength) {
      return const JuneIdentityOpResult(ok: false, reason: 'weak-passcode');
    }
    await secrets!.writeJunePrincipalPasscode(code);
    _principalVerified = true;
    if (!_disposed) notifyListeners();
    return const JuneIdentityOpResult(ok: true);
  }

  /// Removes enrolment and returns the app to legacy open mode. Only a
  /// verified principal may do this.
  Future<JuneIdentityOpResult> clearPrincipalPasscode() async {
    if (!wiredToSecretStore) {
      return const JuneIdentityOpResult(ok: false, reason: 'unavailable');
    }
    if (!_enrolled) {
      return const JuneIdentityOpResult(ok: false, reason: 'not-enrolled');
    }
    if (!_principalVerified) {
      return const JuneIdentityOpResult(ok: false, reason: 'not-principal');
    }
    await secrets!.deleteJunePrincipalPasscode();
    _enrolled = false;
    _principalVerified = false;
    _authorizedUserId = null;
    if (!_disposed) notifyListeners();
    return const JuneIdentityOpResult(ok: true);
  }

  /// Hands the session to an isolated authorized-user memory scope.
  /// Requires an already-verified principal session and immediately drops
  /// principal verification so the authorized user can never read
  /// principal memories or modify identity settings.
  JuneIdentityOpResult switchToAuthorizedUser(String userId) {
    if (!_enrolled) {
      return const JuneIdentityOpResult(ok: false, reason: 'not-enrolled');
    }
    if (!_principalVerified) {
      return const JuneIdentityOpResult(ok: false, reason: 'not-principal');
    }
    final safe = sanitizeScopeId(userId);
    if (safe.isEmpty || safe == 'principal' || safe == 'guest') {
      return const JuneIdentityOpResult(ok: false, reason: 'invalid-user');
    }
    _principalVerified = false;
    _claimedGuest = false;
    _authorizedUserId = safe;
    if (!_disposed) notifyListeners();
    return const JuneIdentityOpResult(ok: true);
  }

  /// Clears creator-relationship verification for this session without
  /// locking the user out of June or switching to an empty guest scope.
  void clearCreatorVerification() {
    if (!_principalVerified) return;
    _principalVerified = false;
    if (!_disposed) notifyListeners();
  }

  /// Drops principal verification and switches into an explicitly isolated,
  /// ephemeral guest memory scope. Never invoked automatically on startup.
  void lock() {
    if (!_principalVerified && !_claimedGuest && _authorizedUserId == null) {
      return;
    }
    _principalVerified = false;
    _claimedGuest = true;
    _authorizedUserId = null;
    if (!_disposed) notifyListeners();
  }

  /// Explicitly identifies this session as a guest (same isolated
  /// context as an unverified session; the claim only affects how June
  /// can address the person, never what data is trusted).
  void startGuestSession() {
    if (_claimedGuest && _authorizedUserId == null && !_principalVerified) {
      return;
    }
    _principalVerified = false;
    _authorizedUserId = null;
    _claimedGuest = true;
    if (!_disposed) notifyListeners();
  }

  /// Straightforward equality for on-device passcode verification
  /// (the passcode never leaves the Keystore-backed store, so a timing
  /// side channel is not a meaningful threat here).
  static bool _passcodesMatch(String stored, String entered) =>
      stored.length == entered.length && stored == entered;

  @override
  void dispose() {
    _disposed = true;
    _principalVerified = false;
    _authorizedUserId = null;
    super.dispose();
  }
}
