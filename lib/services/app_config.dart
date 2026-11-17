class AppConfig {
  /// Default Cloud VM backend URL used until domain DNS (`https://api.godude.lk`)
  /// is connected. Override at build/run time via:
  /// flutter build appbundle --release --dart-define=API_BASE_URL=https://api.godude.lk
  static const String cloudVmUrl = 'http://136.83.130.138';
  static const String _envBaseUrl = String.fromEnvironment('API_BASE_URL');

  static String get apiBaseUrl {
    if (_envBaseUrl.isNotEmpty) {
      return _envBaseUrl.replaceAll(RegExp(r'/+$'), '');
    }
    return cloudVmUrl;
  }
}
