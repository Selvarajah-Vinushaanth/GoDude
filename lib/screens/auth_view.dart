import 'dart:async';
import 'package:flutter/material.dart';
import 'package:google_sign_in/google_sign_in.dart';
import '../components/glass_ui.dart';
import '../components/visual_assets.dart';
import '../l10n/app_localizations.dart';
import '../services/api_client.dart';
import '../services/app_config.dart';
import '../theme/app_theme.dart';

enum _AuthStep { phone, otp, completeProfile }

class AuthView extends StatefulWidget {
  final ApiClient apiClient;
  final VoidCallback onAuthenticated;
  final bool isPartnerApp;
  final ValueChanged<String>? onPartnerRoleSelected;

  const AuthView({
    super.key,
    required this.apiClient,
    required this.onAuthenticated,
    this.isPartnerApp = false,
    this.onPartnerRoleSelected,
  });

  @override
  State<AuthView> createState() => _AuthViewState();
}

class _AuthViewState extends State<AuthView> {
  final TextEditingController _phoneController = TextEditingController();
  final TextEditingController _otpController = TextEditingController();
  final TextEditingController _nameController = TextEditingController();
  final TextEditingController _emailController = TextEditingController();

  _AuthStep _step = _AuthStep.phone;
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
  }

  @override
  void dispose() {
    _resendTimer?.cancel();
    _phoneController.dispose();
    _otpController.dispose();
    _nameController.dispose();
    _emailController.dispose();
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

  void _startResendTimer() {
    _resendTimer?.cancel();
    setState(() => _resendSeconds = 30);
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
      final skipOtp = res['skipOtpRequired'] == true;
      final hintOtp = res['devOtp'] as String?;
      final resolvedPhone = (res['phone'] as String?) ?? candidate;

      if (skipOtp && hintOtp != null && hintOtp.length == 6) {
        final isNewUser = await widget.apiClient.verifyOtp(
          phone: resolvedPhone,
          otp: hintOtp,
          role: _role,
        );
        if (!mounted) return;
        widget.onPartnerRoleSelected?.call(_role);
        if (isNewUser) {
          setState(() {
            _normalizedPhone = resolvedPhone;
            _step = _AuthStep.completeProfile;
          });
        } else {
          widget.onAuthenticated();
        }
        return;
      }

      _startResendTimer();
      setState(() {
        _step = _AuthStep.otp;
        _normalizedPhone = resolvedPhone;
        _devOtpHint = hintOtp;
        if (_devOtpHint != null) {
          _otpController.text = _devOtpHint!;
        }
      });
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _handleVerifyOtp() async {
    setState(() {
      _isBusy = true;
      _error = null;
    });
    try {
      final isNewUser = await widget.apiClient.verifyOtp(
        phone: _normalizedPhone ?? _formatPhoneForApi(_phoneController.text.trim()),
        otp: _otpController.text.trim(),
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
        setState(() => _error =
            'Google Sign-In is available on Android/iOS/Web devices. Use Mobile OTP on desktop.');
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
        setState(() => _error =
            'Google ID token missing. Configure GOOGLE_WEB_CLIENT_ID in app.env.');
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

  @override
  Widget build(BuildContext context) {
    final loc = LocaleController.instance;
    final isDark = AppTheme.isDark(context);
    return Scaffold(
      backgroundColor: AppTheme.darkNavy,
      body: Stack(
        children: [
          Positioned.fill(
            child: DecoratedBox(
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    Color(0xFF040D1E),
                    Color(0xFF091B3A),
                    Color(0xFF0D2856),
                  ],
                ),
              ),
              child: Stack(
                children: [
                  Positioned(
                    top: -70,
                    right: -50,
                    child: Container(
                      width: 240,
                      height: 240,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: RadialGradient(
                          colors: [
                            AppTheme.skyBlue.withValues(alpha: 0.28),
                            Colors.transparent,
                          ],
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    bottom: -80,
                    left: -50,
                    child: Container(
                      width: 260,
                      height: 260,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: RadialGradient(
                          colors: [
                            AppTheme.primaryBlue.withValues(alpha: 0.24),
                            Colors.transparent,
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          SafeArea(
            child: Column(
              children: [
                const Padding(
                  padding: EdgeInsets.fromLTRB(20, 12, 20, 4),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      LanguageSwitcherChip(darkBackground: true),
                    ],
                  ),
                ),
                Expanded(
                  child: Center(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(20),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 420),
                        child: GlassEntrance(
                          child: GlassCard(
                            enableBlur: true,
                            blurSigma: 20,
                            borderRadius: 28,
                            padding: const EdgeInsets.all(24),
                            gradientColors: isDark
                                ? [
                                    AppTheme.navySurface.withValues(alpha: 0.88),
                                    AppTheme.darkNavy.withValues(alpha: 0.82),
                                  ]
                                : [
                                    Colors.white.withValues(alpha: 0.94),
                                    const Color(0xFFF3F8FF).withValues(alpha: 0.88),
                                  ],
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Center(
                                  child: GoDudeBrandLogo(
                                    size: 'lg',
                                    isDarkBackground: isDark,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  _step == _AuthStep.completeProfile
                                      ? loc.tr('complete_profile')
                                      : loc.tr('welcome_back'),
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    fontSize: 20,
                                    fontWeight: FontWeight.w900,
                                    letterSpacing: -0.3,
                                    color: AppTheme.primaryText(context),
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  _step == _AuthStep.completeProfile
                                      ? loc.tr('complete_profile_sub')
                                      : (widget.isPartnerApp
                                          ? loc.tr('partner_tagline')
                                          : loc.tr('customer_tagline')),
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: AppTheme.secondaryText(context),
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                                const SizedBox(height: 20),

                        if (_step == _AuthStep.phone) ...[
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
                                const SizedBox(width: 8),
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
                          TextField(
                            controller: _phoneController,
                            keyboardType: TextInputType.phone,
                            decoration: InputDecoration(
                              labelText: loc.tr('mobile_label'),
                              hintText: loc.tr('mobile_hint'),
                              prefixIcon: Container(
                                margin: const EdgeInsets.all(8),
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 10, vertical: 6),
                                decoration: BoxDecoration(
                                  color: AppTheme.slate100,
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: const Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      '+94',
                                      style: TextStyle(
                                        fontWeight: FontWeight.w900,
                                        color: AppTheme.darkNavy,
                                        fontSize: 13,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(14),
                              ),
                            ),
                          ),
                          const SizedBox(height: 14),
                          ElevatedButton(
                            onPressed: _isBusy ? null : _handleRequestOtp,
                            style: ElevatedButton.styleFrom(
                              backgroundColor: widget.isPartnerApp
                                  ? AppTheme.darkNavy
                                  : AppTheme.primaryBlue,
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(vertical: 14),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14),
                              ),
                            ),
                            child: _isBusy
                                ? const SizedBox(
                                    width: 20,
                                    height: 20,
                                    child: CircularProgressIndicator(
                                        color: Colors.white, strokeWidth: 2),
                                  )
                                : Text(
                                    loc.tr('continue_mobile'),
                                    style: const TextStyle(
                                        fontSize: 14,
                                        fontWeight: FontWeight.w900),
                                  ),
                          ),
                          const SizedBox(height: 14),
                          Row(
                            children: [
                              const Expanded(child: Divider()),
                              Padding(
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 10),
                                child: Text(
                                  loc.tr('or_divider'),
                                  style: const TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.bold,
                                    color: AppTheme.slate400,
                                  ),
                                ),
                              ),
                              const Expanded(child: Divider()),
                            ],
                          ),
                          const SizedBox(height: 14),
                          OutlinedButton.icon(
                            onPressed: _isBusy ? null : _handleGoogleSignIn,
                            style: OutlinedButton.styleFrom(
                              foregroundColor: AppTheme.slate900,
                              side: const BorderSide(color: AppTheme.slate300),
                              padding: const EdgeInsets.symmetric(vertical: 13),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14),
                              ),
                            ),
                            icon: const Icon(Icons.g_mobiledata,
                                size: 24, color: Color(0xFFEA4335)),
                            label: Text(
                              loc.tr('continue_google'),
                              style: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                        ] else if (_step == _AuthStep.otp) ...[
                          Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: const Color(0xFFF8FAFC),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: AppTheme.slate200),
                            ),
                            child: Text(
                              '${loc.tr('otp_sent_to')} ${_normalizedPhone ?? _phoneController.text}',
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: AppTheme.slate700,
                              ),
                            ),
                          ),
                          const SizedBox(height: 14),
                          TextField(
                            controller: _otpController,
                            keyboardType: TextInputType.number,
                            textAlign: TextAlign.center,
                            maxLength: 6,
                            style: const TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.w900,
                              letterSpacing: 6,
                            ),
                            decoration: InputDecoration(
                              labelText: loc.tr('otp_title'),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(14),
                              ),
                            ),
                          ),
                          if (_devOtpHint != null)
                            Container(
                              padding: const EdgeInsets.all(10),
                              margin: const EdgeInsets.only(bottom: 10),
                              decoration: BoxDecoration(
                                color: const Color(0xFFF0FDF4),
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(
                                    color: AppTheme.foodGreen
                                        .withValues(alpha: 0.4)),
                              ),
                              child: Text(
                                'Staging OTP Code: $_devOtpHint',
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.bold,
                                  color: AppTheme.foodGreen,
                                ),
                              ),
                            ),
                          const SizedBox(height: 8),
                          ElevatedButton(
                            onPressed: _isBusy ? null : _handleVerifyOtp,
                            style: ElevatedButton.styleFrom(
                              backgroundColor: widget.isPartnerApp
                                  ? AppTheme.darkNavy
                                  : AppTheme.primaryBlue,
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(vertical: 14),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14),
                              ),
                            ),
                            child: _isBusy
                                ? const SizedBox(
                                    width: 20,
                                    height: 20,
                                    child: CircularProgressIndicator(
                                        color: Colors.white, strokeWidth: 2),
                                  )
                                : Text(
                                    loc.tr('verify_signin'),
                                    style: const TextStyle(
                                        fontSize: 14,
                                        fontWeight: FontWeight.w900),
                                  ),
                          ),
                          const SizedBox(height: 8),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              TextButton(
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
                                child: Text(loc.tr('change_number'),
                                    style: const TextStyle(fontSize: 12)),
                              ),
                              TextButton(
                                onPressed: (_resendSeconds > 0 || _isBusy)
                                    ? null
                                    : _handleRequestOtp,
                                child: Text(
                                  _resendSeconds > 0
                                      ? '${loc.tr('resend_in')} ${_resendSeconds}s'
                                      : loc.tr('resend_now'),
                                  style: const TextStyle(fontSize: 12),
                                ),
                              ),
                            ],
                          ),
                        ] else ...[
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
                          const SizedBox(height: 12),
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
                          const SizedBox(height: 16),
                          ElevatedButton(
                            onPressed: _isBusy ? null : _handleCompleteProfile,
                            style: ElevatedButton.styleFrom(
                              backgroundColor: AppTheme.primaryBlue,
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(vertical: 14),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14),
                              ),
                            ),
                            child: _isBusy
                                ? const SizedBox(
                                    width: 20,
                                    height: 20,
                                    child: CircularProgressIndicator(
                                        color: Colors.white, strokeWidth: 2),
                                  )
                                : Text(
                                    loc.tr('finish_setup'),
                                    style: const TextStyle(
                                        fontSize: 14,
                                        fontWeight: FontWeight.w900),
                                  ),
                          ),
                        ],

                        if (_error != null) ...[
                          const SizedBox(height: 12),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 12, vertical: 8),
                            decoration: BoxDecoration(
                              color: Colors.red.withValues(alpha: 0.1),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                  color: Colors.red.withValues(alpha: 0.3)),
                            ),
                            child: Text(
                              _error!,
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                color: Color(0xFFDC2626),
                                fontSize: 12,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _roleChip(String id, String label, IconData icon) {
    final sel = _role == id;
    return InkWell(
      onTap: () => setState(() => _role = id),
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 6),
        decoration: BoxDecoration(
          color: sel ? AppTheme.darkNavy : AppTheme.slate100,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: sel ? AppTheme.darkNavy : AppTheme.slate200,
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon,
                size: 15, color: sel ? Colors.white : AppTheme.slate700),
            const SizedBox(width: 5),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.bold,
                  color: sel ? Colors.white : AppTheme.slate700,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
