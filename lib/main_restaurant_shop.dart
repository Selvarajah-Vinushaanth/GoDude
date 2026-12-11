import 'dart:async';
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/material.dart';

import 'components/map_theme.dart';
import 'l10n/app_localizations.dart';
import 'main_partner.dart';
import 'services/api_client.dart';
import 'services/app_config.dart';
import 'theme/app_theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await AppConfig.load();
  await LocaleController.instance.load();
  await ThemeController.instance.load();
  // Brand map pins are drawn once up-front so maps never wait on them.
  unawaited(GodudeMapMarkers.preload());
  runApp(const GoDudeRestaurantShopApp());
}

class GoDudeRestaurantShopApp extends StatelessWidget {
  final ApiClient? apiClient;

  const GoDudeRestaurantShopApp({super.key, this.apiClient});

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: Listenable.merge([
        LocaleController.instance,
        ThemeController.instance,
      ]),
      builder: (context, _) {
        return MaterialApp(
          title: 'GO dUDe Restaurant & Shop',
          debugShowCheckedModeBanner: false,
          scrollBehavior: const MaterialScrollBehavior().copyWith(
            dragDevices: {
              PointerDeviceKind.touch,
              PointerDeviceKind.mouse,
              PointerDeviceKind.trackpad,
            },
          ),
          theme: AppTheme.lightTheme,
          darkTheme: AppTheme.darkTheme,
          themeMode: ThemeController.instance.mode,
          home: PartnerRootShell(
            apiClient: apiClient,
            appScope: PartnerAppScope.restaurantAndShop,
          ),
        );
      },
    );
  }
}
