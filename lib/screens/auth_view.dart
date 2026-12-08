import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_sign_in/google_sign_in.dart';

import '../components/visual_assets.dart';
import '../l10n/app_localizations.dart';
import '../services/api_client.dart';
import '../services/app_config.dart';
import '../theme/app_theme.dart';

enum _AuthStep { language, welcome, phone, otp, completeProfile }

class AuthView extends StatefulWidget {
  final ApiClient apiClient;
  final VoidCallback onAuthenticated;
  final bool isPartnerApp;
  final ValueChanged<String>? onPartnerRoleSelected;

  /// Named image slots from the backend (`auth.welcome.customer` / `.partner`).
  final Map<String, String> appImages;

  const AuthView({
    super.key,
    required this.apiClient,
    required this.onAuthenticated,
    this.isPartnerApp = false,
    this.onPartnerRoleSelected,
    this.appImages = const {},
  });

  @override
  State<AuthView> createState() => _AuthViewState();
}

class _AuthViewState extends State<AuthView> {
  static const Color _brandYellow = AppTheme.brandSunshine;
  static const Color _brandYellowSoft = Color(0xFFFFF3CD);

  final TextEditingController _phoneController = TextEditingController();
  final TextEditingController _otpController = TextEditingController();
  final TextEditingController _nameController = TextEditingController();
  final TextEditingController _emailController = TextEditingController();
  final FocusNode _otpFocus = FocusNode();

  _AuthStep _step = _AuthStep.language;
  bool _isBusy = false;
  late String _role;
  String? _error;
  String? _normalizedPhone;
  String? _devOtpHint;
  int _resendSeconds = 0;
  Timer? _resendTimer;
  static bool _googleInitialized = false;

  @override
  void initState() {
    super.initState();
    _role = widget.isPartnerApp ? 'driver' : 'customer';
    _phoneController.addListener(() {
      if (mounted) setState(() {});
    });
    _otpController.addListener(() {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _resendTimer?.cancel();
    _phoneController.dispose();
    _otpController.dispose();
    _nameController.dispose();
    _emailController.dispose();
    _otpFocus.dispose();
    super.dispose();
  }

  String _formatPhoneForApi(String raw) {
    final cleaned = raw.replaceAll(RegExp(r'[\s\-()]'), '');
    if (cleaned.startsWith('+94')) return cleaned;
    if (cleaned.startsWith('94') && cleaned.length == 11) return '+$cleaned';
    if (cleaned.startsWith('0') && cleaned.length == 10) {
      return '+94${cleaned.substring(1)}';
    }
    if (cleaned.length == 9 && cleaned.startsWith('7')) {
      return '+94$cleaned';
    }
    return cleaned;
  }

  String _currentLanguageLabel(AppLanguage lang) {
    switch (lang) {
      case AppLanguage.si:
        return 'සිංහල';
      case AppLanguage.ta:
        return 'தமிழ்';
      case AppLanguage.en:
        return 'English';
    }
  }

  void _startResendTimer() {
    _resendTimer?.cancel();
    setState(() => _resendSeconds = 60);
    _resendTimer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) {
        t.cancel();
        return;
      }
      if (_resendSeconds <= 1) {
        t.cancel();
        setState(() => _resendSeconds = 0);
      } else {
        setState(() => _resendSeconds -= 1);
      }
    });
  }

  String _formatCountdown(int secs) {
    final mm = (secs ~/ 60).toString().padLeft(2, '0');
    final ss = (secs % 60).toString().padLeft(2, '0');
    return '$mm : $ss';
  }

  Future<void> _handleRequestOtp() async {
    final candidate = _formatPhoneForApi(_phoneController.text.trim());
    if (candidate.isEmpty) {
      setState(() => _error = 'Enter your Sri Lankan mobile number.');
      return;
    }
    setState(() {
      _isBusy = true;
      _error = null;
    });
    try {
      final res = await widget.apiClient.requestOtp(candidate);
      if (!mounted) return;
      final hintOtp = (res['devOtp'] ?? res['otp'])?.toString();
      final resolvedPhone = (res['phone'] as String?) ?? candidate;

      _startResendTimer();
      setState(() {
        _step = _AuthStep.otp;
        _normalizedPhone = resolvedPhone;
        _devOtpHint = (hintOtp != null && hintOtp.length == 6) ? hintOtp : null;
        // Development auto-fill: populate the 6-digit OTP boxes automatically when devOtp is provided
        if (_devOtpHint != null) {
          _otpController.text = _devOtpHint!;
        } else {
          _otpController.clear();
        }
      });
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _handleVerifyOtp() async {
    final code = _otpController.text.trim();
    if (code.length < 6) {
      setState(() => _error = 'Please enter the 6-digit verification code.');
      return;
    }
    setState(() {
      _isBusy = true;
      _error = null;
    });
    try {
      final isNewUser = await widget.apiClient.verifyOtp(
        phone:
            _normalizedPhone ??
            _formatPhoneForApi(_phoneController.text.trim()),
        otp: code,
        role: _role,
      );
      if (!mounted) return;
      widget.onPartnerRoleSelected?.call(_role);
      if (isNewUser) {
        setState(() => _step = _AuthStep.completeProfile);
      } else {
        widget.onAuthenticated();
      }
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _handleGoogleSignIn() async {
    setState(() {
      _isBusy = true;
      _error = null;
    });
    try {
      if (!GoogleSignIn.instance.supportsAuthenticate()) {
        setState(
          () => _error = 'Google Sign-In is available on Android/iOS/Web devices. Use Mobile OTP on desktop.',
        );
        return;
      }

      if (!_googleInitialized) {
        final serverClientId = AppConfig.googleWebClientId;
        await GoogleSignIn.instance.initialize(
          serverClientId: serverClientId.isNotEmpty ? serverClientId : null,
        );
        _googleInitialized = true;
      }

      final account = await GoogleSignIn.instance.authenticate();
      final idToken = account.authentication.idToken;
      if (idToken == null || idToken.isEmpty) {
        setState(
          () => _error = 'Google ID token missing. Configure GOOGLE_WEB_CLIENT_ID in app.env.',
        );
        return;
      }

      final isNewUser = await widget.apiClient.signInWithGoogle(
        idToken: idToken,
        role: _role,
      );
      if (!mounted) return;
      widget.onPartnerRoleSelected?.call(_role);
      if (isNewUser && account.displayName == null) {
        setState(() => _step = _AuthStep.completeProfile);
      } else {
        widget.onAuthenticated();
      }
    } catch (e) {
      if (mounted) {
        final msg = e.toString();
        setState(() {
          _error = msg.contains('canceled') || msg.contains('cancelled')
              ? 'Google sign-in cancelled.'
              : msg;
        });
      }
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _handleCompleteProfile() async {
    final name = _nameController.text.trim();
    if (name.length < 2) {
      setState(() => _error = 'Please enter your full name.');
      return;
    }
    setState(() {
      _isBusy = true;
      _error = null;
    });
    try {
      await widget.apiClient.updateProfile(
        fullName: name,
        email: _emailController.text.trim().isNotEmpty
            ? _emailController.text.trim()
            : null,
      );
      if (!mounted) return;
      widget.onAuthenticated();
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _openLanguagePickerSheet() async {
    final loc = LocaleController.instance;
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppTheme.cardSurface(context),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Select your language',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                  color: AppTheme.primaryText(ctx),
                ),
              ),
              const SizedBox(height: 16),
              for (final entry in const [
                (AppLanguage.en, 'English'),
                (AppLanguage.si, 'සිංහල'),
                (AppLanguage.ta, 'தமிழ்'),
              ]) ...[
                _languagePillButton(
                  label: entry.$2,
                  selected: loc.language == entry.$1,
                  onTap: () {
                    loc.setLanguage(entry.$1);
                    Navigator.pop(ctx);
                  },
                ),
                const SizedBox(height: 10),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _languagePillButton({
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    final dark = AppTheme.isDark(context);
    return SizedBox(
      height: 52,
      child: OutlinedButton(
        onPressed: onTap,
        style: OutlinedButton.styleFrom(
          backgroundColor: selected
              ? _brandYellow.withValues(alpha: dark ? 0.20 : 0.25)
              : (dark ? AppTheme.softSurface(context) : Colors.white),
          foregroundColor: AppTheme.primaryText(context),
          side: BorderSide(
            color: selected
                ? AppTheme.brandSunshine
                : (dark
                      ? Colors.white.withValues(alpha: 0.25)
                      : AppTheme.slate300),
            width: selected ? 1.6 : 1.2,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(28),
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 15.5,
            fontWeight: FontWeight.w700,
            color: AppTheme.primaryText(context),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: LocaleController.instance,
      builder: (context, _) {
        switch (_step) {
          case _AuthStep.language:
            return _buildLanguageSplashStep(context);
          case _AuthStep.welcome:
            return _buildWelcomeStep(context);
          case _AuthStep.phone:
            return _buildPhoneStep(context);
          case _AuthStep.otp:
            return _buildOtpStep(context);
          case _AuthStep.completeProfile:
            return _buildCompleteProfileStep(context);
        }
      },
    );
  }

  // ===========================================================================
  // SCREEN 1: BRAND SPLASH + "Select your language" SHEET
  // ===========================================================================
  Widget _buildLanguageSplashStep(BuildContext context) {
    final loc = LocaleController.instance;
    final dark = AppTheme.isDark(context);
    return Scaffold(
      backgroundColor: AppTheme.brandTeal,
      body: Column(
        children: [
          const Expanded(
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [GoDudeBrandLogo(size: 'lg', isDarkBackground: true)],
              ),
            ),
          ),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.fromLTRB(22, 24, 22, 28),
            decoration: BoxDecoration(
              color: dark ? AppTheme.cardSurface(context) : Colors.white,
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(28),
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.08),
                  blurRadius: 16,
                  offset: const Offset(0, -4),
                ),
              ],
            ),
            child: SafeArea(
              top: false,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Select your language',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 19,
                      fontWeight: FontWeight.w800,
                      color: AppTheme.primaryText(context),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Divider(color: AppTheme.subtleBorder(context)),
                  const SizedBox(height: 16),
                  _languagePillButton(
                    label: 'English',
                    selected: loc.language == AppLanguage.en,
                    onTap: () {
                      loc.setLanguage(AppLanguage.en);
                      setState(() => _step = _AuthStep.welcome);
                    },
                  ),
                  const SizedBox(height: 12),
                  _languagePillButton(
                    label: 'සිංහල',
                    selected: loc.language == AppLanguage.si,
                    onTap: () {
                      loc.setLanguage(AppLanguage.si);
                      setState(() => _step = _AuthStep.welcome);
                    },
                  ),
                  const SizedBox(height: 12),
                  _languagePillButton(
                    label: 'தமிழ்',
                    selected: loc.language == AppLanguage.ta,
                    onTap: () {
                      loc.setLanguage(AppLanguage.ta);
                      setState(() => _step = _AuthStep.welcome);
                    },
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ===========================================================================
  // SCREEN 2: HERO VISUAL + GO dUDe LOGO + TAGLINE + "Get started"
  // ===========================================================================
  Widget _buildWelcomeStep(BuildContext context) {
    final dark = AppTheme.isDark(context);
    return Scaffold(
      backgroundColor: dark ? AppTheme.darkPhoneBg : Colors.white,
      body: Column(
        children: [
          // Top hero visual (approx 46% screen)
          Expanded(
            flex: 5,
            child: Stack(
              fit: StackFit.expand,
              children: [
                // Branded fallback shown until (or instead of) the hero photo.
                Container(
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Color(0xFFFDE68A), AppTheme.brandSunshine],
                    ),
                  ),
                  child: const Center(
                    child: Icon(
                      Icons.directions_car_rounded,
                      size: 96,
                      color: AppTheme.darkNavy,
                    ),
                  ),
                ),
                // Hero photo comes from the database-driven image slots.
                AppNetworkImage(
                  url:
                      widget.appImages[widget.isPartnerApp
                          ? 'auth.welcome.partner'
                          : 'auth.welcome.customer'] ??
                      '',
                ),
                // Soft scrims: legible back button on top, blends into the card below.
                DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Colors.black.withValues(alpha: 0.18),
                        Colors.transparent,
                        AppTheme.brandDeepTeal.withValues(alpha: 0.28),
                      ],
                      stops: const [0.0, 0.45, 1.0],
                    ),
                  ),
                ),
                Positioned(
                  top: 0,
                  left: 0,
                  child: SafeArea(
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Material(
                        color: Colors.white.withValues(alpha: 0.9),
                        shape: const CircleBorder(),
                        child: IconButton(
                          icon: const Icon(
                            Icons.arrow_back_rounded,
                            color: AppTheme.darkNavy,
                          ),
                          onPressed: () =>
                              setState(() => _step = _AuthStep.language),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),

          // Bottom white rounded card
          Expanded(
            flex: 6,
            child: Container(
              width: double.infinity,
              transform: Matrix4.translationValues(0, -18, 0),
              padding: const EdgeInsets.fromLTRB(26, 36, 26, 20),
              decoration: BoxDecoration(
                color: dark ? AppTheme.cardSurface(context) : Colors.white,
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(28),
                ),
              ),
              child: SafeArea(
                top: false,
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Column(
                      children: [
                        GoDudeBrandLogo(size: 'lg', isDarkBackground: dark),
                        const SizedBox(height: 22),
                        Text(
                          widget.isPartnerApp
                              ? 'Drive & grow your\nbusiness with GO dUDe'
                              : 'Joyful mobility for a\nbetter life',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 24,
                            height: 1.25,
                            fontWeight: FontWeight.w800,
                            color: AppTheme.primaryText(context),
                          ),
                        ),
                      ],
                    ),
                    Column(
                      children: [
                        SizedBox(
                          width: 210,
                          height: 54,
                          child: ElevatedButton(
                            key: const ValueKey('auth_get_started_btn'),
                            onPressed: () =>
                                setState(() => _step = _AuthStep.phone),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: _brandYellow,
                              foregroundColor: AppTheme.brandDeepTeal,
                              elevation: 0,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(28),
                              ),
                            ),
                            child: const Text(
                              'Get started',
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 18),
                        if (!widget.isPartnerApp)
                          RichText(
                            textAlign: TextAlign.center,
                            text: TextSpan(
                              style: TextStyle(
                                fontSize: 13.5,
                                color: AppTheme.secondaryText(context),
                              ),
                              children: [
                                const TextSpan(text: 'Want to earn? '),
                                TextSpan(
                                  text: 'Download partner app',
                                  style: TextStyle(
                                    fontWeight: FontWeight.w800,
                                    color: AppTheme.primaryText(context),
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ===========================================================================
  // SCREEN 3: "Your number" + (+94) INPUT + "Next ->" (+ Google Sign-In)
  // ===========================================================================
  Widget _buildPhoneStep(BuildContext context) {
    final loc = LocaleController.instance;
    final dark = AppTheme.isDark(context);
    final hasPhone = _phoneController.text.trim().length >= 9;

    return Scaffold(
      backgroundColor: dark ? AppTheme.darkPhoneBg : Colors.white,
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 28),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Top bar: "Your number" + Language pill
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: Row(
                          children: [
                            InkWell(
                              onTap: () =>
                                  setState(() => _step = _AuthStep.welcome),
                              borderRadius: BorderRadius.circular(20),
                              child: Padding(
                                padding: const EdgeInsets.only(right: 8),
                                child: Icon(
                                  Icons.arrow_back_rounded,
                                  color: AppTheme.primaryText(context),
                                ),
                              ),
                            ),
                            Flexible(
                              child: Text(
                                'Your number',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 20,
                                  fontWeight: FontWeight.w800,
                                  color: AppTheme.primaryText(context),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      OutlinedButton(
                        key: const ValueKey('auth_lang_pill_btn'),
                        onPressed: _openLanguagePickerSheet,
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 8,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(24),
                          ),
                          side: BorderSide(
                            color: AppTheme.subtleBorder(context),
                          ),
                        ),
                        child: Text(
                          _currentLanguageLabel(loc.language),
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                            color: AppTheme.primaryText(context),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Divider(color: AppTheme.subtleBorder(context)),
                  const SizedBox(height: 14),

                  Text(
                    'We will send you a verification code to this number',
                    style: TextStyle(
                      fontSize: 14,
                      color: AppTheme.secondaryText(context),
                    ),
                  ),
                  const SizedBox(height: 18),

                  if (widget.isPartnerApp) ...[
                    Row(
                      children: [
                        Expanded(
                          child: _roleChip(
                            'driver',
                            loc.tr('driver_partner'),
                            Icons.local_taxi_outlined,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: _roleChip(
                            'merchant',
                            loc.tr('restaurant_partner'),
                            Icons.storefront_outlined,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                  ],

                  // Country flag dropdown + (+94) Your number field (Screenshot 3)
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        height: 56,
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        decoration: BoxDecoration(
                          color: dark
                              ? AppTheme.cardSurface(context)
                              : Colors.white,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: AppTheme.subtleBorder(context),
                            width: 1.2,
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Text('🇱🇰', style: TextStyle(fontSize: 20)),
                            const SizedBox(width: 4),
                            Icon(
                              Icons.keyboard_arrow_down_rounded,
                              size: 18,
                              color: AppTheme.secondaryText(context),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: TextField(
                          key: const ValueKey('auth_phone_input'),
                          controller: _phoneController,
                          keyboardType: TextInputType.phone,
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                            color: AppTheme.primaryText(context),
                          ),
                          decoration: InputDecoration(
                            prefixText: '(+94)  ',
                            prefixStyle: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w800,
                              color: AppTheme.primaryText(context),
                            ),
                            hintText: 'Your number',
                            hintStyle: TextStyle(
                              fontSize: 16,
                              color: AppTheme.mutedText(context),
                            ),
                            filled: true,
                            fillColor: dark
                                ? AppTheme.cardSurface(context)
                                : Colors.white,
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 16,
                            ),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                              borderSide: BorderSide(
                                color: dark
                                    ? Colors.white.withValues(alpha: 0.35)
                                    : AppTheme.slate300,
                                width: 1.5,
                              ),
                            ),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                              borderSide: BorderSide(
                                color: dark
                                    ? Colors.white.withValues(alpha: 0.35)
                                    : AppTheme.slate300,
                                width: 1.5,
                              ),
                            ),
                            focusedBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                              borderSide: BorderSide(
                                color: dark
                                    ? _brandYellow
                                    : AppTheme.brandTeal,
                                width: 2,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),

                  const SizedBox(height: 18),

                  // "Next ->" button matching Screenshot 3
                  SizedBox(
                    height: 54,
                    child: ElevatedButton(
                      key: const ValueKey('auth_next_btn'),
                      onPressed: _isBusy ? null : _handleRequestOtp,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: hasPhone
                            ? _brandYellow
                            : _brandYellowSoft,
                        foregroundColor: hasPhone
                            ? AppTheme.brandDeepTeal
                            : const Color(0xFFB59E7A),
                        elevation: 0,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      child: _isBusy
                          ? const SizedBox(
                              width: 22,
                              height: 22,
                              child: CircularProgressIndicator(
                                color: AppTheme.brandDeepTeal,
                                strokeWidth: 2.2,
                              ),
                            )
                          : Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                const Spacer(),
                                const Text(
                                  'Next',
                                  style: TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                                const Spacer(),
                                const Icon(
                                  Icons.arrow_forward_rounded,
                                  size: 20,
                                ),
                              ],
                            ),
                    ),
                  ),

                  const SizedBox(height: 22),

                  Row(
                    children: [
                      const Expanded(child: Divider()),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        child: Text(
                          loc.tr('or_divider'),
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: AppTheme.mutedText(context),
                          ),
                        ),
                      ),
                      const Expanded(child: Divider()),
                    ],
                  ),
                  const SizedBox(height: 16),

                  SizedBox(
                    height: 50,
                    child: OutlinedButton.icon(
                      onPressed: _isBusy ? null : _handleGoogleSignIn,
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppTheme.primaryText(context),
                        side: BorderSide(color: AppTheme.subtleBorder(context)),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      icon: const Icon(
                        Icons.g_mobiledata,
                        size: 26,
                        color: Color(0xFFEA4335),
                      ),
                      label: Text(
                        loc.tr('continue_google'),
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),

                  if (_error != null) ...[
                    const SizedBox(height: 14),
                    _buildErrorBanner(_error!),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  // ===========================================================================
  // SCREEN 4: "Verify number" + 6 OTP DIGIT BOXES + DEV AUTO-FILL + COUNTDOWN
  // ===========================================================================
  Widget _buildOtpStep(BuildContext context) {
    final loc = LocaleController.instance;
    final dark = AppTheme.isDark(context);
    final digits = _otpController.text.trim();
    final phoneDisplay = _normalizedPhone ?? _phoneController.text.trim();

    return Scaffold(
      backgroundColor: dark ? AppTheme.darkPhoneBg : Colors.white,
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(18, 12, 18, 28),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Centered "Verify number" header
                  Row(
                    children: [
                      IconButton(
                        icon: Icon(
                          Icons.arrow_back_rounded,
                          color: AppTheme.primaryText(context),
                        ),
                        onPressed: _isBusy
                            ? null
                            : () {
                                _resendTimer?.cancel();
                                setState(() {
                                  _step = _AuthStep.phone;
                                  _otpController.clear();
                                  _devOtpHint = null;
                                  _error = null;
                                });
                              },
                      ),
                      Expanded(
                        child: Text(
                          'Verify number',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                            color: AppTheme.primaryText(context),
                          ),
                        ),
                      ),
                      const SizedBox(width: 48),
                    ],
                  ),
                  Divider(color: AppTheme.subtleBorder(context)),
                  const SizedBox(height: 14),

                  // Soft Blue Info Box (Screenshot 4)
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: dark
                          ? AppTheme.brandTeal.withValues(alpha: 0.18)
                          : AppTheme.brandSoftMint,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              RichText(
                                text: TextSpan(
                                  style: TextStyle(
                                    fontSize: 13.5,
                                    height: 1.4,
                                    color: AppTheme.secondaryText(context),
                                  ),
                                  children: [
                                    const TextSpan(
                                      text: 'We have sent a 6 digit code via ',
                                    ),
                                    TextSpan(
                                      text: 'SMS',
                                      style: TextStyle(
                                        fontWeight: FontWeight.w800,
                                        color: AppTheme.primaryText(context),
                                      ),
                                    ),
                                    const TextSpan(text: ' to'),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 4),
                              Wrap(
                                crossAxisAlignment: WrapCrossAlignment.center,
                                spacing: 8,
                                children: [
                                  Text(
                                    phoneDisplay,
                                    style: TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w800,
                                      color: AppTheme.primaryText(context),
                                    ),
                                  ),
                                  InkWell(
                                    onTap: _isBusy
                                        ? null
                                        : () {
                                            _resendTimer?.cancel();
                                            setState(() {
                                              _step = _AuthStep.phone;
                                              _otpController.clear();
                                              _devOtpHint = null;
                                              _error = null;
                                            });
                                          },
                                    child: const Text(
                                      'Change number',
                                      style: TextStyle(
                                        fontSize: 13.5,
                                        fontWeight: FontWeight.w700,
                                        color: AppTheme.brandTeal,
                                        decoration: TextDecoration.underline,
                                        decorationColor: AppTheme.brandTeal,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 10),
                        Icon(
                          Icons.mark_chat_unread_rounded,
                          size: 26,
                          color: AppTheme.primaryText(context),
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 20),

                  // 6 Individual OTP Digit Boxes synced with hidden/accessible TextField
                  GestureDetector(
                    onTap: () => _otpFocus.requestFocus(),
                    child: Stack(
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: List.generate(6, (idx) {
                            final char = idx < digits.length ? digits[idx] : '';
                            final isCurrent =
                                idx == digits.length ||
                                (digits.length == 6 && idx == 5);
                            return Container(
                              width: 48,
                              height: 54,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: dark
                                    ? AppTheme.cardSurface(context)
                                    : Colors.white,
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(
                                  color: isCurrent
                                      ? (dark
                                            ? _brandYellow
                                            : AppTheme.brandDeepTeal)
                                      : AppTheme.subtleBorder(context),
                                  width: isCurrent ? 1.8 : 1.2,
                                ),
                              ),
                              child: Text(
                                char,
                                style: TextStyle(
                                  fontSize: 22,
                                  fontWeight: FontWeight.w800,
                                  color: AppTheme.primaryText(context),
                                ),
                              ),
                            );
                          }),
                        ),
                        Positioned.fill(
                          child: Opacity(
                            opacity: 0.01,
                            child: TextField(
                              key: const ValueKey('auth_otp_input'),
                              controller: _otpController,
                              focusNode: _otpFocus,
                              keyboardType: TextInputType.number,
                              maxLength: 6,
                              inputFormatters: [
                                FilteringTextInputFormatter.digitsOnly,
                              ],
                              decoration: const InputDecoration(
                                counterText: '',
                                border: InputBorder.none,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 16),

                  // Resend code pill countdown (Screenshot 4)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: OutlinedButton(
                      onPressed: (_resendSeconds > 0 || _isBusy)
                          ? null
                          : _handleRequestOtp,
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 18,
                          vertical: 10,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(24),
                        ),
                        side: BorderSide(color: AppTheme.subtleBorder(context)),
                      ),
                      child: Text(
                        _resendSeconds > 0
                            ? 'Resend code ${_formatCountdown(_resendSeconds)}'
                            : 'Resend code',
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                          color: _resendSeconds > 0
                              ? AppTheme.mutedText(context)
                              : AppTheme.brandTeal,
                        ),
                      ),
                    ),
                  ),

                  if (_devOtpHint != null) ...[
                    const SizedBox(height: 14),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: AppTheme.brandSoftMint,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: AppTheme.foodGreen.withValues(alpha: 0.4),
                        ),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const Icon(
                            Icons.auto_fix_high_rounded,
                            size: 16,
                            color: AppTheme.foodGreen,
                          ),
                          const SizedBox(width: 8),
                          Text(
                            'Dev OTP Auto-Filled: $_devOtpHint',
                            style: const TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w800,
                              color: AppTheme.foodGreen,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],

                  const SizedBox(height: 22),

                  SizedBox(
                    height: 54,
                    child: ElevatedButton(
                      key: const ValueKey('auth_verify_otp_btn'),
                      onPressed: (_isBusy || digits.length < 6)
                          ? null
                          : _handleVerifyOtp,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: digits.length == 6
                            ? _brandYellow
                            : _brandYellowSoft,
                        foregroundColor: AppTheme.brandDeepTeal,
                        elevation: 0,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(28),
                        ),
                      ),
                      child: _isBusy
                          ? const SizedBox(
                              width: 22,
                              height: 22,
                              child: CircularProgressIndicator(
                                color: AppTheme.brandDeepTeal,
                                strokeWidth: 2.2,
                              ),
                            )
                          : Text(
                              loc.tr('verify_signin'),
                              style: const TextStyle(
                                fontSize: 15.5,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                    ),
                  ),

                  if (_error != null) ...[
                    const SizedBox(height: 14),
                    _buildErrorBanner(_error!),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  // ===========================================================================
  // SCREEN 5: COMPLETE PROFILE (First-time Sign Up)
  // ===========================================================================
  Widget _buildCompleteProfileStep(BuildContext context) {
    final loc = LocaleController.instance;
    final dark = AppTheme.isDark(context);

    return Scaffold(
      backgroundColor: dark ? AppTheme.darkPhoneBg : Colors.white,
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 28),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Center(
                    child: GoDudeBrandLogo(size: 'lg', isDarkBackground: dark),
                  ),
                  const SizedBox(height: 18),
                  Text(
                    loc.tr('complete_profile'),
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 21,
                      fontWeight: FontWeight.w800,
                      color: AppTheme.primaryText(context),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    loc.tr('complete_profile_sub'),
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 13,
                      color: AppTheme.secondaryText(context),
                    ),
                  ),
                  const SizedBox(height: 22),
                  TextField(
                    controller: _nameController,
                    decoration: InputDecoration(
                      labelText: loc.tr('full_name'),
                      prefixIcon: const Icon(Icons.person_outline),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  TextField(
                    controller: _emailController,
                    keyboardType: TextInputType.emailAddress,
                    decoration: InputDecoration(
                      labelText: loc.tr('email_optional'),
                      prefixIcon: const Icon(Icons.email_outlined),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                  ),
                  const SizedBox(height: 20),
                  SizedBox(
                    height: 54,
                    child: ElevatedButton(
                      onPressed: _isBusy ? null : _handleCompleteProfile,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: _brandYellow,
                        foregroundColor: AppTheme.brandDeepTeal,
                        elevation: 0,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(28),
                        ),
                      ),
                      child: _isBusy
                          ? const SizedBox(
                              width: 22,
                              height: 22,
                              child: CircularProgressIndicator(
                                color: AppTheme.brandDeepTeal,
                                strokeWidth: 2.2,
                              ),
                            )
                          : Text(
                              loc.tr('finish_setup'),
                              style: const TextStyle(
                                fontSize: 15.5,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                    ),
                  ),
                  if (_error != null) ...[
                    const SizedBox(height: 14),
                    _buildErrorBanner(_error!),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildErrorBanner(String message) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.red.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.red.withValues(alpha: 0.3)),
      ),
      child: Text(
        message,
        textAlign: TextAlign.center,
        style: const TextStyle(
          color: Color(0xFFDC2626),
          fontSize: 12.5,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }

  Widget _roleChip(String id, String label, IconData icon) {
    final sel = _role == id;
    final dark = AppTheme.isDark(context);
    return InkWell(
      onTap: () => setState(() => _role = id),
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 8),
        decoration: BoxDecoration(
          color: sel
              ? AppTheme.darkNavy
              : (dark ? AppTheme.cardSurface(context) : AppTheme.slate100),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: sel ? AppTheme.skyBlue : AppTheme.subtleBorder(context),
            width: sel ? 1.5 : 1,
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              icon,
              size: 16,
              color: sel ? AppTheme.skyBlue : AppTheme.secondaryText(context),
            ),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                  color: sel ? Colors.white : AppTheme.primaryText(context),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
