import 'package:material_ui/material_ui.dart';
import 'package:ryvo/data/secure_store.dart';

/// Session scope role for June's memory buckets.
///
/// There is no Principal enrollment or creator verification workflow in
/// Ryvo June — everyone has equal conversational and home-automation
/// access. [JuneRole.unauthenticated] is the default open session role
/// (unknown speakers are never assumed to be the creator).
enum JuneRole { authorizedUser, guest, unauthenticated }

/// Which context (memory + conversation history) a session operates in.
enum JuneContextScope { principal, guest }

/// Result of a scope-switch operation, with a machine-readable reason.
class JuneIdentityOpResult {
  const JuneIdentityOpResult({required this.ok, this.reason = ''});

  final bool ok;

  /// '' | 'invalid-user' | 'unavailable'
  final String reason;
}

/// Manages June's open-access session scope and safely cleans up the
/// removed legacy `ryvo_june_principal_passcode` Keystore entry on startup.
///
///  - Opening June, chatting, asking questions, remembering context, and
///    using Ryvo home-automation features never require enrollment or
///    creator verification.
///  - Unknown speakers are never automatically identified as Aritra Saha
///    (Hrik). There is no creator verification or passcode flow.
///  - Existing stored memories (`'principal'` storage bucket) and chat
///    history remain intact and accessible with zero data loss.
///  - Hardware authority is strictly bound to the authenticated
///    `RyvoRoomController` ESP32 session, never to June roles.
class JuneIdentityManager extends ChangeNotifier {
  JuneIdentityManager._(this.secrets, {required this.wiredToSecretStore});

  /// Real manager backed by the Keystore `SecretStore`. Call [init]
  /// before use to safely remove any orphaned legacy passcode entry.
  factory JuneIdentityManager(SecretStore secrets) =>
      JuneIdentityManager._(secrets, wiredToSecretStore: true);

  /// Open-mode manager for contexts not wired to secure storage (tests,
  /// embedded previews).
  factory JuneIdentityManager.openMode() =>
      JuneIdentityManager._(null, wiredToSecretStore: false);

  final SecretStore? secrets;
  final bool wiredToSecretStore;

  bool _initialised = false;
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

  /// One-time migration: safely removes any orphaned legacy
  /// `ryvo_june_principal_passcode` Keystore entry without touching board
  /// passwords, Gemini keys, pairing keys, memories, or chat history.
  Future<void> init() async {
    if (_initialised || !wiredToSecretStore) {
      _initialised = true;
      return;
    }
    try {
      await secrets!.deleteLegacyJunePrincipalPasscode();
    } catch (_) {
      // Never block opening June if legacy cleanup fails.
    }
    _initialised = true;
    if (!_disposed) notifyListeners();
  }

  /// Current role of this session. Always starts [JuneRole.unauthenticated]
  /// so unknown speakers are never automatically identified as the creator.
  JuneRole get role {
    if (_authorizedUserId != null && _authorizedUserId!.isNotEmpty) {
      return JuneRole.authorizedUser;
    }
    if (_claimedGuest) return JuneRole.guest;
    return JuneRole.unauthenticated;
  }

  /// Context scope for memory and conversation history.
  ///
  /// Defaults to the open, persistent home context (`JuneContextScope.principal`
  /// storage key for safe migration of existing data). Only an explicit
  /// [lock] or [startGuestSession] call uses the ephemeral
  /// [JuneContextScope.guest] isolation bucket.
  JuneContextScope get scope {
    if (_authorizedUserId != null && _authorizedUserId!.isNotEmpty) {
      return JuneContextScope.guest;
    }
    return _claimedGuest
        ? JuneContextScope.guest
        : JuneContextScope.principal;
  }

  /// Fine-grained memory isolation scope key.
  ///  - `'principal'`       -> default open home context (existing data preserved)
  ///  - `'authorized:<id>'` -> isolated per-user memory bucket
  ///  - `'guest'`           -> explicit ephemeral isolation bucket
  String get memoryScope {
    final authId = _authorizedUserId;
    if (authId != null && authId.isNotEmpty) return 'authorized:$authId';
    if (_claimedGuest) return 'guest';
    return 'principal';
  }

  /// Active authorized-user identifier when [role] is [JuneRole.authorizedUser].
  String? get authorizedUserId => _authorizedUserId;

  /// Whether memory and history may be persisted to the shared home slot.
  bool get isPersistentContext => scope == JuneContextScope.principal;

  /// Switches to an isolated per-user memory bucket (not available while
  /// in an explicit ephemeral guest session).
  JuneIdentityOpResult switchToAuthorizedUser(String userId) {
    if (_claimedGuest) {
      return const JuneIdentityOpResult(ok: false, reason: 'unavailable');
    }
    final safe = sanitizeScopeId(userId);
    if (safe.isEmpty || safe == 'principal' || safe == 'guest') {
      return const JuneIdentityOpResult(ok: false, reason: 'invalid-user');
    }
    _authorizedUserId = safe;
    if (!_disposed) notifyListeners();
    return const JuneIdentityOpResult(ok: true);
  }

  /// Returns to the default open home context (persisted memories/history).
  void returnToHomeContext() {
    if (!_claimedGuest && _authorizedUserId == null) return;
    _claimedGuest = false;
    _authorizedUserId = null;
    if (!_disposed) notifyListeners();
  }

  /// Switches into an explicitly isolated, ephemeral guest memory scope.
  /// Never invoked automatically on startup.
  void lock() {
    if (_claimedGuest && _authorizedUserId == null) return;
    _claimedGuest = true;
    _authorizedUserId = null;
    if (!_disposed) notifyListeners();
  }

  /// Explicitly identifies this session as a guest (isolated ephemeral
  /// memory bucket).
  void startGuestSession() => lock();

  @override
  void dispose() {
    _disposed = true;
    _authorizedUserId = null;
    super.dispose();
  }
}
