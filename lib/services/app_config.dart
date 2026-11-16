import 'package:flutter/foundation.dart';

class AppConfig {
  /// Configure at build/run time via:
  /// flutter build appbundle --release --dart-define=API_BASE_URL=https://api.godude.lk
  static const String _envBaseUrl = String.fromEnvironment('API_BASE_URL');

  static String get apiBaseUrl {
    if (_envBaseUrl.isNotEmpty) {
      return _envBaseUrl.replaceAll(RegExp(r'/+$'), '');
    }
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      // Android emulator host loopback
      return 'http://10.0.2.2:4000';
    }
    return 'http://127.0.0.1:4000';
  }
}
