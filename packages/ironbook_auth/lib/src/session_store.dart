import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'auth_session.dart';

abstract interface class SessionStorage {
  Future<String?> read();
  Future<void> write(String value);
  Future<void> clear();
}

/// Android uses the plugin's encrypted storage defaults; Windows uses its
/// platform credential protection. Only one serialized session is persisted.
class SecureSessionStorage implements SessionStorage {
  SecureSessionStorage({FlutterSecureStorage? storage})
    : _storage = storage ?? const FlutterSecureStorage();

  static const _key = 'ironbook.auth.session';
  final FlutterSecureStorage _storage;

  @override
  Future<String?> read() => _storage.read(key: _key);
  @override
  Future<void> write(String value) => _storage.write(key: _key, value: value);
  @override
  Future<void> clear() => _storage.delete(key: _key);
}

/// Later feature clients can depend on this without knowing storage details.
abstract interface class AccessTokenProvider {
  Future<String?> getAccessToken();
}

/// Listeners are notified when the current credentials are no longer usable.
class SessionStore extends ChangeNotifier implements AccessTokenProvider {
  SessionStore({SessionStorage? storage, DateTime Function()? now})
    : _storage = storage ?? SecureSessionStorage(),
      _now = now ?? DateTime.now;

  final SessionStorage _storage;
  final DateTime Function() _now;
  int _generation = 0;
  int get generation => _generation;
  late Future<void> _writes = Future.value();

  Duration remaining(AuthSession session) =>
      session.expiresAt.difference(_now());

  // A slow deletion must finish before a subsequent login writes its session.
  Future<void> _mutate(Future<void> Function() operation) {
    _generation++;
    final result = _writes.then((_) => operation());
    // Keep the queue usable after a failure; the caller still receives it.
    _writes = result.catchError((Object _) {});
    return result;
  }

  Future<void> save(AuthSession session) async {
    if (!session.expiresAt.isAfter(_now())) {
      throw const FormatException('Authentication session has expired.');
    }
    await _mutate(() => _storage.write(jsonEncode(session.toJson())));
  }

  Future<AuthSession?> load() async {
    final generation = _generation;
    await _writes;
    if (generation != _generation) return null;
    final value = await _storage.read();
    if (generation != _generation) return null;
    if (value == null) {
      notifyListeners();
      return null;
    }
    try {
      final json = jsonDecode(value);
      if (json is! Map<String, dynamic>) {
        throw const FormatException('Invalid stored session.');
      }
      final session = AuthSession.fromJson(json);
      if (session.expiresAt.isAfter(_now())) return session;
    } on FormatException {
      // Malformed or obsolete stored credentials must not remain usable.
    }
    final deletion = _mutate(_storage.clear);
    notifyListeners();
    await deletion;
    return null;
  }

  @override
  Future<String?> getAccessToken() async => (await load())?.accessToken;
  Future<String?> getRole() async => (await load())?.role;
  Future<bool> get isAuthenticated async => await load() != null;
  Future<void> clear({int? ifGeneration}) async {
    if (ifGeneration != null && ifGeneration != _generation) return;
    final deletion = _mutate(_storage.clear);
    final generation = _generation;
    await deletion;
    if (generation == _generation) notifyListeners();
  }
}
