import 'package:flutter_dotenv/flutter_dotenv.dart';

class AppConfig {
  static const String _dartDefineApiUrl = String.fromEnvironment('API_BASE_URL');
  static const String _dartDefineTileUrl = String.fromEnvironment('MAP_TILE_URL');
  static const String _dartDefineGoogleClientId =
      String.fromEnvironment('GOOGLE_WEB_CLIENT_ID');

  /// Loads `app.env` packaged with the Flutter apps before `runApp`.
  static Future<void> load() async {
    await dotenv.load(fileName: 'app.env');
  }

  /// Resolves the active backend URL from `--dart-define=API_BASE_URL=...`
  /// or `app.env` (`API_BASE_URL=...`), with no hardcoded URLs in Dart code.
  static String get apiBaseUrl {
    if (_dartDefineApiUrl.isNotEmpty) {
      return _dartDefineApiUrl.replaceAll(RegExp(r'/+$'), '');
    }
    final envUrl = dotenv.isInitialized ? (dotenv.env['API_BASE_URL'] ?? '') : '';
    if (envUrl.trim().isNotEmpty) {
      return envUrl.trim().replaceAll(RegExp(r'/+$'), '');
    }
    throw StateError(
      'API_BASE_URL is not configured. Set API_BASE_URL in app.env or pass --dart-define=API_BASE_URL=...',
    );
  }

  static String get mapTileUrl {
    if (_dartDefineTileUrl.isNotEmpty) return _dartDefineTileUrl;
    final tile = dotenv.isInitialized ? (dotenv.env['MAP_TILE_URL'] ?? '') : '';
    if (tile.trim().isNotEmpty) return tile.trim();
    throw StateError(
      'MAP_TILE_URL is not configured. Set MAP_TILE_URL in app.env or pass --dart-define=MAP_TILE_URL=...',
    );
  }

  static String get googleWebClientId {
    if (_dartDefineGoogleClientId.isNotEmpty) return _dartDefineGoogleClientId;
    final id =
        dotenv.isInitialized ? (dotenv.env['GOOGLE_WEB_CLIENT_ID'] ?? '') : '';
    return id.trim();
  }
}
