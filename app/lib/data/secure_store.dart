import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Encrypted storage contract for secrets (Ryvo password and Gemini API key).
abstract class SecretStore {
  Future<String?> readPassword();
  Future<void> writePassword(String password);
  Future<void> deletePassword();

  Future<String?> readGeminiKey();
  Future<void> writeGeminiKey(String apiKey);
  Future<void> deleteGeminiKey();

  Future<String?> readPairKeyHex();
  Future<void> writePairKeyHex(String pairKeyHex);
  Future<void> deletePairKeyHex();

  /// June's principal passcode — the secret that verifies the device
  /// owner as June's principal. Same Keystore boundary as the board
  /// password; never written to SharedPreferences.
  Future<String?> readJunePrincipalPasscode();
  Future<void> writeJunePrincipalPasscode(String passcode);
  Future<void> deleteJunePrincipalPasscode();
}

/// Android Keystore-backed implementation using flutter_secure_storage v11.
/// Defaults use RSA_ECB_OAEPwithSHA_256andMGF1Padding + AES_GCM_NoPadding.
class FlutterSecretStore implements SecretStore {
  FlutterSecretStore({FlutterSecureStorage? storage})
    : _storage = storage ??
          const FlutterSecureStorage(
            aOptions: AndroidOptions(),
          );

  static const String _kWebPassword = 'ryvo_web_password';
  static const String _kGeminiKey = 'ryvo_gemini_api_key';
  static const String _kPairKeyHex = 'ryvo_pair_key_hex';
  static const String _kJunePrincipalPasscode = 'ryvo_june_principal_passcode';

  final FlutterSecureStorage _storage;

  @override
  Future<String?> readPassword() => _storage.read(key: _kWebPassword);

  @override
  Future<void> writePassword(String password) =>
      _storage.write(key: _kWebPassword, value: password);

  @override
  Future<void> deletePassword() => _storage.delete(key: _kWebPassword);

  @override
  Future<String?> readGeminiKey() => _storage.read(key: _kGeminiKey);

  @override
  Future<void> writeGeminiKey(String apiKey) =>
      _storage.write(key: _kGeminiKey, value: apiKey);

  @override
  Future<void> deleteGeminiKey() => _storage.delete(key: _kGeminiKey);

  @override
  Future<String?> readPairKeyHex() => _storage.read(key: _kPairKeyHex);

  @override
  Future<void> writePairKeyHex(String pairKeyHex) =>
      _storage.write(key: _kPairKeyHex, value: pairKeyHex);

  @override
  Future<void> deletePairKeyHex() => _storage.delete(key: _kPairKeyHex);

  @override
  Future<String?> readJunePrincipalPasscode() =>
      _storage.read(key: _kJunePrincipalPasscode);

  @override
  Future<void> writeJunePrincipalPasscode(String passcode) =>
      _storage.write(key: _kJunePrincipalPasscode, value: passcode);

  @override
  Future<void> deleteJunePrincipalPasscode() =>
      _storage.delete(key: _kJunePrincipalPasscode);
}
