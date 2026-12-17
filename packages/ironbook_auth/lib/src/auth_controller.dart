import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'auth_api_service.dart';
import 'auth_session.dart';

/// Coordinates UI transitions; persistence and HTTP remain in the 7A services.
class AuthController extends ChangeNotifier {
  AuthController(this._api) {
    _api.sessions.addListener(_credentialsLost);
  }

  final AuthApiService _api;
  AuthSession? _session;
  Timer? _expiryTimer;
  bool _busy = false;
  bool _restoring = true;
  bool _restoreFailed = false;
  bool _disposed = false;
  String? _error;

  AuthSession? get session => _session;
  bool get isAuthenticated => _session != null;
  bool get isBusy => _busy;
  bool get isRestoring => _restoring;
  bool get restoreFailed => _restoreFailed;
  String? get errorMessage => _error;

  // Recompute against the store's clock when the app resumes or a timer fires.
  void checkExpiry() {
    _expiryTimer?.cancel();
    final current = _session;
    if (current == null || _disposed) return;
    final remaining = _api.sessions.remaining(current);
    if (remaining <= Duration.zero) {
      // Even if secure storage cannot be cleaned up, this session has expired.
      _api.sessions.clear().ignore();
      _credentialsLost();
      return;
    }
    _expiryTimer = Timer(remaining, () {
      if (identical(current, _session)) checkExpiry();
    });
  }

  void _credentialsLost() {
    final current = _session;
    if (current == null || _disposed) return;
    _expiryTimer?.cancel();
    _session = null;
    _error = _api.sessions.remaining(current) <= Duration.zero
        ? 'Your session has expired. Please log in again.'
        : 'Please log in to continue.';
    _notify();
  }

  Future<void> restore() async {
    if (_busy) return;
    _busy = true;
    _restoring = true;
    _restoreFailed = false;
    _error = null;
    _notify();
    try {
      _session = await _api.sessions.load();
      checkExpiry();
    } catch (_) {
      _restoreFailed = true;
      _error = 'Unable to restore your session. Please try again.';
    } finally {
      _busy = false;
      _restoring = false;
      _notify();
    }
  }

  Future<bool> login(String username, String password) async {
    if (_busy || _restoring) return false;
    _busy = true;
    _error = null;
    _notify();
    try {
      _session = await _api.login(
        username: username.trim(),
        password: password,
      );
      checkExpiry();
      return isAuthenticated;
    } catch (error) {
      _error = switch (error) {
        AuthApiException(statusCode: 401) => 'Invalid username or password.',
        AuthApiException(statusCode: 400) =>
          'Check your username and password.',
        http.ClientException() ||
        TimeoutException() => 'Cannot reach IronBook. Please try again.',
        FormatException() =>
          'Unable to read the sign-in response. Please try again.',
        _ => 'Unable to sign in. Please try again.',
      };
      return false;
    } finally {
      _busy = false;
      _notify();
    }
  }

  Future<void> logout() async {
    if (_busy || !isAuthenticated) return;
    _busy = true;
    _error = null;
    _notify();
    try {
      await _api.logout();
      _session = null;
      _error = null;
    } catch (_) {
      _error = 'Unable to log out. Please try again.';
    } finally {
      _busy = false;
      _notify();
    }
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _expiryTimer?.cancel();
    _api.sessions.removeListener(_credentialsLost);
    super.dispose();
  }
}
