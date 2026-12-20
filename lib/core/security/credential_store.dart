import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// API tokens per connection, in the iOS Keychain / Android Keystore.
/// Tokens never go to the database, logs or crash reports.
abstract interface class CredentialStore {
  Future<String?> read(String connectionId);
  Future<void> write(String connectionId, String token);
  Future<void> delete(String connectionId);
  Future<void> deleteAll();
}

class SecureCredentialStore implements CredentialStore {
  SecureCredentialStore([FlutterSecureStorage? storage])
      : _storage = storage ??
            const FlutterSecureStorage(
              // Readable after the first unlock, so background sync can use it.
              iOptions: IOSOptions(accessibility: KeychainAccessibility.first_unlock_this_device),
            );

  final FlutterSecureStorage _storage;
  static const _prefix = 'connection_token:';

  @override
  Future<String?> read(String connectionId) => _storage.read(key: '$_prefix$connectionId');

  @override
  Future<void> write(String connectionId, String token) =>
      _storage.write(key: '$_prefix$connectionId', value: token);

  @override
  Future<void> delete(String connectionId) => _storage.delete(key: '$_prefix$connectionId');

  @override
  Future<void> deleteAll() async {
    final all = await _storage.readAll();
    for (final key in all.keys.where((k) => k.startsWith(_prefix))) {
      await _storage.delete(key: key);
    }
  }
}

/// For tests and the demo mode.
class MemoryCredentialStore implements CredentialStore {
  final Map<String, String> _tokens = {};

  @override
  Future<String?> read(String connectionId) async => _tokens[connectionId];

  @override
  Future<void> write(String connectionId, String token) async => _tokens[connectionId] = token;

  @override
  Future<void> delete(String connectionId) async => _tokens.remove(connectionId);

  @override
  Future<void> deleteAll() async => _tokens.clear();
}
