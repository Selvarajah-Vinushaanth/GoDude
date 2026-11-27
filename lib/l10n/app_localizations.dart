import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum AppLanguage { en, ta, si }

class LocaleController extends ChangeNotifier {
  static const _prefKey = 'godude_locale';
  static final LocaleController instance = LocaleController._();

  LocaleController._();

  AppLanguage _language = AppLanguage.en;
  AppLanguage get language => _language;

  String get code => _language.name;

  Future<void> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getString(_prefKey);
      if (saved == 'ta') {
        _language = AppLanguage.ta;
      } else if (saved == 'si') {
        _language = AppLanguage.si;
      } else {
        _language = AppLanguage.en;
      }
      notifyListeners();
    } catch (_) {}
  }

  Future<void> setLanguage(AppLanguage lang) async {
    if (_language == lang) return;
    _language = lang;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefKey, lang.name);
    } catch (_) {}
  }

  String tr(String key) => AppStrings.get(_language, key);

  void setSavingsPct(double pct) {
    if (AppStrings.savingsPct == pct) return;
    AppStrings.savingsPct = pct;
    notifyListeners();
  }
}

class AppStrings {
  /// Live headline savings % (set from bootstrap config); substituted into `{pct}`.
  static double savingsPct = 10.0;

  static String get(AppLanguage lang, String key) {
    final map = switch (lang) {
      AppLanguage.en => _en,
      AppLanguage.ta => _ta,
      AppLanguage.si => _si,
    };
    final raw = map[key] ?? _en[key] ?? key;
    return raw.replaceAll('{pct}', savingsPct.round().toString());
  }

  static const Map<String, String> _en = {
    'nav_home': 'Home',
    'nav_activity': 'Activity',
    'nav_offers': 'Offers',
    'nav_profile': 'Profile',
    'nav_driver': 'Driver',
    'nav_restaurant': 'Restaurant',
    'nav_history': 'History',
    'nav_partner': 'Partner',
    'welcome_back': 'Welcome to GO dUDe',
    'customer_tagline': 'Rides, Courier, Eats & {pct}% Savings across Sri Lanka',
    'partner_tagline': 'Partner Console · Drivers & Restaurants',
    'driver_partner': 'Driver Partner',
    'restaurant_partner': 'Restaurant Partner',
    'mobile_hint': '7X XXX XXXX or 07X XXX XXXX',
    'mobile_label': 'Sri Lanka Mobile Number',
    'continue_mobile': 'Continue with Mobile OTP',
    'or_divider': 'OR',
    'continue_google': 'Continue with Google',
    'otp_title': 'Enter 6-Digit Verification Code',
    'otp_sent_to': 'SMS verification sent to',
    'verify_signin': 'Verify & Sign In',
    'resend_in': 'Resend OTP in',
    'resend_now': 'Resend OTP Code',
    'change_number': 'Use a different number',
    'complete_profile': 'Complete Your Profile',
    'complete_profile_sub': 'One-time setup — you will stay signed in automatically',
    'full_name': 'Full Name',
    'email_optional': 'Email Address (optional)',
    'finish_setup': 'Start Using GO dUDe',
    'deliver_to': 'Current area',
    'gps_active': 'GPS Active',
    'use_live_gps': 'Detect My Live GPS',
    'gps_laptop_note':
        'Desktops/browsers without GPS hardware approximate IP location (often Colombo). Pick your city below or use mobile GPS.',
    'search_hint': 'Where are you going or craving?',
    'quick_popular': 'Popular across Sri Lanka',
    'service_food': 'Food\nDelivery',
    'service_food_sub': 'Islandwide Eats',
    'service_pickdrop': 'Pick &\nDrop',
    'service_pickdrop_sub': 'Parcel Courier',
    'service_ride': 'Ride\nBooking',
    'service_ride_sub': 'Bike, Tuk & Car',
    'service_savings': 'Savings &\nDeals',
    'service_savings_sub': '{pct}% Cashback',
    'savings_banner_title': '{pct}% Automatic Savings Wallet',
    'savings_banner_sub': 'Every ride & food order credits {pct}% directly to your wallet.',
    'popular_restaurants': 'Popular Restaurants & Kitchens',
    'pickup_point': 'Pickup Point',
    'dropoff_point': 'Drop-off Point',
    'point_to_point': 'Point to Point',
    'flexible_ride': 'Flexible Ride',
    'passenger_ride': 'Ride',
    'courier_parcel': 'Courier',
    'choose_vehicle': 'Choose Ride Pathway',
    'select_payment': 'Select Payment Method',
    'book_ride': 'Book Ride',
    'book_courier': 'Book Courier',
    'app_language': 'App Language',
    'language_sub': 'English · தமிழ் · සිංහල',
    'sign_out': 'Sign Out',
    'retry_connection': 'Retry Connection',
    'pathway_ride_title': 'Choose Your Travel & Delivery Pathway',
    'driver_console': 'Driver Dispatch Console',
    'restaurant_console': 'Restaurant Partner Console',
    'all_done': 'Open Dashboard',
  };

  static const Map<String, String> _ta = {
    'nav_home': 'முகப்பு',
    'nav_activity': 'செயல்பாடு',
    'nav_offers': 'சலுகைகள்',
    'nav_profile': 'சுயவிவரம்',
    'nav_driver': 'ஓட்டுநர்',
    'nav_restaurant': 'உணவகம்',
    'nav_history': 'வரலாறு',
    'nav_partner': 'கூட்டாளர்',
    'welcome_back': 'GO dUDe-க்கு வரவேற்கிறோம்',
    'customer_tagline': 'இலங்கை முழுவதும் சவாரி, பார்சல், உணவு & {pct}% சேமிப்பு',
    'partner_tagline': 'கூட்டாளர் தளம் · ஓட்டுநர்கள் & உணவகங்கள்',
    'driver_partner': 'ஓட்டுநர் கூட்டாளர்',
    'restaurant_partner': 'உணவக கூட்டாளர்',
    'mobile_hint': '7X XXX XXXX அல்லது 07X XXX XXXX',
    'mobile_label': 'இலங்கை கைபேசி எண்',
    'continue_mobile': 'OTP மூலம் தொடரவும்',
    'or_divider': 'அல்லது',
    'continue_google': 'Google மூலம் தொடரவும்',
    'otp_title': '6-இலக்க OTP குறியீட்டை உள்ளிடவும்',
    'otp_sent_to': 'SMS குறியீடு அனுப்பப்பட்டது:',
    'verify_signin': 'சரிபார்த்து உள்நுழையவும்',
    'resend_in': 'மீண்டும் அனுப்ப:',
    'resend_now': 'OTP மீண்டும் அனுப்பவும்',
    'change_number': 'எண்ணை மாற்றவும்',
    'complete_profile': 'உங்கள் விவரங்களை நிரப்பவும்',
    'complete_profile_sub': 'ஒரு முறை மட்டுமே — அடுத்த முறை தானாக உள்நுழையும்',
    'full_name': 'முழுப் பெயர்',
    'email_optional': 'மின்னஞ்சல் (விருப்பமானது)',
    'finish_setup': 'GO dUDe தொடங்கவும்',
    'deliver_to': 'தற்போதைய பகுதி',
    'gps_active': 'GPS செயலில்',
    'use_live_gps': 'என் நேரடி GPS-ஐ கண்டறிக',
    'gps_laptop_note':
        'மடிக்கணினி/உலாவிகளில் GPS இல்லாததால் IP அடிப்படையில் கொழும்பு காட்டப்படலாம். கீழே உங்கள் நகரத்தை (உதா: யாழ்ப்பாணம்) தேர்ந்தெடுக்கவும்.',
    'search_hint': 'எங்கே செல்ல வேண்டும் அல்லது என்ன உணவு வேண்டும்?',
    'quick_popular': 'பிரபலமான உணவுகள்',
    'service_food': 'உணவு\nவிநியோகம்',
    'service_food_sub': 'விரைவு உணவு',
    'service_pickdrop': 'பொருள்\nஅனுப்ப',
    'service_pickdrop_sub': 'பார்சல் சேவை',
    'service_ride': 'சவாரி\nபதிவு',
    'service_ride_sub': 'பைக், ஆட்டோ & கார்',
    'service_savings': 'சேமிப்பு &\nசலுகைகள்',
    'service_savings_sub': '{pct}% மீள்பணம்',
    'savings_banner_title': '{pct}% தானியங்கி சேமிப்புப் பணப்பை',
    'savings_banner_sub': 'ஒவ்வொரு சவாரி & உணவு ஆர்டரிலும் {pct}% உங்கள் சேமிப்பில் சேரும்.',
    'popular_restaurants': 'பிரபல உணவகங்கள்',
    'pickup_point': 'ஏறும் இடம் (Pickup)',
    'dropoff_point': 'இறங்கும் இடம் (Drop-off)',
    'point_to_point': 'நேரடி பயணம்',
    'flexible_ride': 'மீட்டர் சவாரி',
    'passenger_ride': 'சவாரி',
    'courier_parcel': 'பார்சல்',
    'choose_vehicle': 'வாகன வகையைத் தேர்ந்தெடுக்கவும்',
    'select_payment': 'கட்டண முறையைத் தேர்ந்தெடுக்கவும்',
    'book_ride': 'சவாரியை முன்பதிவு செய்க',
    'book_courier': 'பார்சலை அனுப்புக',
    'app_language': 'செயலி மொழி',
    'language_sub': 'English · தமிழ் · සිංහල',
    'sign_out': 'வெளியேறு',
    'retry_connection': 'மீண்டும் முயற்சிக்கவும்',
    'pathway_ride_title': 'பயணம் & விநியோக சேவைகள்',
    'driver_console': 'ஓட்டுநர் சேவைப் பலகை',
    'restaurant_console': 'உணவக சேவைப் பலகை',
    'all_done': 'தொடரவும்',
  };

  static const Map<String, String> _si = {
    'nav_home': 'මුල් පිටුව',
    'nav_activity': 'ක්‍රියාකාරකම්',
    'nav_offers': 'දීමනා',
    'nav_profile': 'ගිණුම',
    'nav_driver': 'රියදුරු',
    'nav_restaurant': 'ආපනශාලාව',
    'nav_history': 'ඉතිහාසය',
    'nav_partner': 'හවුල්කරු',
    'welcome_back': 'GO dUDe වෙත සාදරයෙන් පිළිගනිමු',
    'customer_tagline': 'ශ්‍රී ලංකාව පුරා ගමන්, පාර්සල්, ආහාර සහ {pct}% ඉතුරුම්',
    'partner_tagline': 'හවුල්කරු පුවරුව · රියදුරන් සහ ආපනශාලා',
    'driver_partner': 'රියදුරු හවුල්කරු',
    'restaurant_partner': 'ආපනශාලා හවුල්කරු',
    'mobile_hint': '7X XXX XXXX හෝ 07X XXX XXXX',
    'mobile_label': 'ශ්‍රී ලංකා ජංගම දුරකථන අංකය',
    'continue_mobile': 'OTP මගින් ඉදිරියට යන්න',
    'or_divider': 'හෝ',
    'continue_google': 'Google ගිණුමෙන් පිවිසෙන්න',
    'otp_title': 'අංක 6 OTP කේතය ඇතුළත් කරන්න',
    'otp_sent_to': 'SMS කේතය යවන ලදී:',
    'verify_signin': 'තහවුරු කර පිවිසෙන්න',
    'resend_in': 'නැවත යැවීම:',
    'resend_now': 'OTP නැවත යවන්න',
    'change_number': 'වෙනත් අංකයක් යොදන්න',
    'complete_profile': 'ඔබේ ගිණුම සම්පූර්ණ කරන්න',
    'complete_profile_sub': 'එක් වරක් පමණි — ඔබ ස්වයංක්‍රීයව පිවිස සිටිනු ඇත',
    'full_name': 'සම්පූර්ණ නම',
    'email_optional': 'විද්‍යුත් තැපෑල (විකල්ප)',
    'finish_setup': 'GO dUDe ආරම්භ කරන්න',
    'deliver_to': 'වත්මන් ප්‍රදේශය',
    'gps_active': 'GPS සක්‍රීයයි',
    'use_live_gps': 'සජීවී GPS හඳුනාගන්න',
    'gps_laptop_note':
        'ලැප්ටොප්/බ්‍රව්සර් වල GPS නොමැති විට IP අනුව කොළඹ පෙන්විය හැක. පහතින් ඔබේ නගරය තෝරන්න.',
    'search_hint': 'කොහේ යන්නද හෝ මොනවාද කන්න කැමති?',
    'quick_popular': 'ජනප්‍රිය ආහාර',
    'service_food': 'ආහාර\nබෙදාහැරීම',
    'service_food_sub': 'ඉක්මන් ආහාර',
    'service_pickdrop': 'භාණ්ඩ\nප්‍රවාහනය',
    'service_pickdrop_sub': 'පාර්සල් සේවාව',
    'service_ride': 'ගමන්\nවෙන්කරවීම',
    'service_ride_sub': 'බයික්, ත්‍රීවීල් සහ කාර්',
    'service_savings': 'ඉතුරුම් සහ\nදීමනා',
    'service_savings_sub': '{pct}% මුදල් ආපසු',
    'savings_banner_title': '{pct}% ස්වයංක්‍රීය ඉතුරුම් පසුම්බිය',
    'savings_banner_sub': 'සෑම ගමනකින් සහ ආහාර ඇණවුමකින්ම {pct}% ඔබේ ඉතුරුම් ගිණුමට.',
    'popular_restaurants': 'ජනප්‍රිය ආපනශාලා',
    'pickup_point': 'පිටත්වන ස්ථානය (Pickup)',
    'dropoff_point': 'ගමනාන්තය (Drop-off)',
    'point_to_point': 'සෘජු ගමන',
    'flexible_ride': 'මීටර් ගමන',
    'passenger_ride': 'ගමන',
    'courier_parcel': 'පාර්සලය',
    'choose_vehicle': 'වාහන වර්ගය තෝරන්න',
    'select_payment': 'ගෙවීමේ ක්‍රමය තෝරන්න',
    'book_ride': 'ගමන වෙන්කරවන්න',
    'book_courier': 'පාර්සලය යවන්න',
    'app_language': 'යෙදුම් භාෂාව',
    'language_sub': 'English · தமிழ் · සිංහල',
    'sign_out': 'පිටවන්න',
    'retry_connection': 'නැවත උත්සාහ කරන්න',
    'pathway_ride_title': 'ගමන් සහ බෙදාහැරීමේ සේවා',
    'driver_console': 'රියදුරු පුවරුව',
    'restaurant_console': 'ආපනශාලා පුවරුව',
    'all_done': 'ඉදිරියට යන්න',
  };
}

class LanguageSwitcherChip extends StatelessWidget {
  final bool darkBackground;

  const LanguageSwitcherChip({
    super.key,
    this.darkBackground = false,
  });

  @override
  Widget build(BuildContext context) {
    final current = LocaleController.instance.language;
    return Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: darkBackground
            ? Colors.white.withValues(alpha: 0.14)
            : const Color(0xFFF1F5F9),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: darkBackground
              ? Colors.white24
              : const Color(0xFFE2E8F0),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _pill(AppLanguage.en, 'EN', current),
          _pill(AppLanguage.ta, 'தமிழ்', current),
          _pill(AppLanguage.si, 'සිං', current),
        ],
      ),
    );
  }

  Widget _pill(AppLanguage lang, String label, AppLanguage current) {
    final active = current == lang;
    return InkWell(
      onTap: () => LocaleController.instance.setLanguage(lang),
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
        decoration: BoxDecoration(
          color: active
              ? (darkBackground ? Colors.white : const Color(0xFF0F172A))
              : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 10,
            fontWeight: FontWeight.w800,
            color: active
                ? (darkBackground ? const Color(0xFF0F172A) : Colors.white)
                : (darkBackground ? Colors.white70 : const Color(0xFF475569)),
          ),
        ),
      ),
    );
  }
}
