import 'package:flutter_test/flutter_test.dart';
import 'package:godude_app/l10n/app_localizations.dart';

void main() {
  test('savings labels follow the live savings percentage in every language', () {
    AppStrings.savingsPct = 27;
    for (final lang in AppLanguage.values) {
      for (final key in [
        'customer_tagline',
        'service_savings_sub',
        'savings_banner_title',
        'savings_banner_sub',
      ]) {
        final text = AppStrings.get(lang, key);
        expect(text.contains('{pct}'), isFalse, reason: '$lang/$key');
        expect(text.contains('27%'), isTrue, reason: '$lang/$key');
        expect(text.contains('10%'), isFalse, reason: '$lang/$key');
      }
    }
    AppStrings.savingsPct = 10;
  });
}
