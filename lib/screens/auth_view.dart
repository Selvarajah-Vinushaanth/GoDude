import 'package:flutter/material.dart';
import '../components/visual_assets.dart';
import '../services/api_client.dart';
import '../theme/app_theme.dart';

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
  final TextEditingController _phoneController =
      TextEditingController(text: '+9477');
  final TextEditingController _otpController = TextEditingController();
  final TextEditingController _nameController = TextEditingController();
  final TextEditingController _emailController = TextEditingController();

  bool _otpSent = false;
  bool _isBusy = false;
  late String _role;
  String? _error;
  String? _devOtpHint;

  @override
  void initState() {
    super.initState();
    _role = widget.isPartnerApp ? 'driver' : 'customer';
  }

  @override
  void dispose() {
    _phoneController.dispose();
    _otpController.dispose();
    _nameController.dispose();
    _emailController.dispose();
    super.dispose();
  }

  Future<void> _handleRequestOtp() async {
    setState(() {
      _isBusy = true;
      _error = null;
    });
    try {
      final res =
          await widget.apiClient.requestOtp(_phoneController.text.trim());
      setState(() {
        _otpSent = true;
        _devOtpHint = res['devOtp'] as String?;
        if (_devOtpHint != null) {
          _otpController.text = _devOtpHint!;
        }
      });
    } catch (e) {
      setState(() {
        _error = e.toString();
      });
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
      await widget.apiClient.verifyOtp(
        phone: _phoneController.text.trim(),
        otp: _otpController.text.trim(),
        fullName: _nameController.text.trim(),
        email: _emailController.text.trim(),
        role: _role,
      );
      widget.onPartnerRoleSelected?.call(_role);
      widget.onAuthenticated();
    } catch (e) {
      setState(() {
        _error = e.toString();
      });
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.darkNavy,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Container(
              constraints: const BoxConstraints(maxWidth: 420),
              padding: const EdgeInsets.all(24),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(28),
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x33000000),
                    blurRadius: 24,
                    offset: Offset(0, 12),
                  ),
                ],
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Center(
                    child: GoDudeBrandLogo(size: 'lg', isDarkBackground: false),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    widget.isPartnerApp
                        ? 'Partner Console · Drivers & Restaurants'
                        : 'Sri Lanka Ride-Hailing, Courier, Eats & 10% Savings',
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppTheme.slate600,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 18),

                  if (widget.isPartnerApp) ...[
                    Row(
                      children: [
                        Expanded(
                          child: _roleChip('driver', 'Driver Partner'),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: _roleChip('merchant', 'Restaurant Partner'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                  ],

                  TextField(
                    controller: _phoneController,
                    keyboardType: TextInputType.phone,
                    enabled: !_otpSent,
                    decoration: InputDecoration(
                      labelText: 'Sri Lanka Mobile (+947XXXXXXXX)',
                      prefixIcon: const Icon(Icons.phone_android),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                  ),

                  if (!_otpSent) ...[
                    const SizedBox(height: 12),
                    TextField(
                      controller: _nameController,
                      decoration: InputDecoration(
                        labelText: widget.isPartnerApp
                            ? 'Partner / Business Owner Name'
                            : 'Full Name (for new accounts)',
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
                        labelText: 'Email (optional)',
                        prefixIcon: const Icon(Icons.email_outlined),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                    ),
                  ] else ...[
                    const SizedBox(height: 12),
                    TextField(
                      controller: _otpController,
                      keyboardType: TextInputType.number,
                      maxLength: 6,
                      decoration: InputDecoration(
                        labelText: '6-Digit SMS Verification Code',
                        prefixIcon: const Icon(Icons.lock_outline),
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
                              color: AppTheme.foodGreen.withValues(alpha: 0.4)),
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
                  ],

                  if (_error != null) ...[
                    const SizedBox(height: 10),
                    Text(
                      _error!,
                      style: const TextStyle(
                        color: Color(0xFFDC2626),
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],

                  const SizedBox(height: 16),
                  ElevatedButton(
                    onPressed: _isBusy
                        ? null
                        : (_otpSent ? _handleVerifyOtp : _handleRequestOtp),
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
                            _otpSent ? 'Verify & Sign In' : 'Send OTP Code',
                            style: const TextStyle(
                                fontSize: 14, fontWeight: FontWeight.w900),
                          ),
                  ),

                  if (_otpSent)
                    TextButton(
                      onPressed: () {
                        setState(() {
                          _otpSent = false;
                          _otpController.clear();
                          _devOtpHint = null;
                        });
                      },
                      child: const Text('Change Phone Number'),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _roleChip(String id, String label) {
    final sel = _role == id;
    return InkWell(
      onTap: () => setState(() => _role = id),
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 10),
        decoration: BoxDecoration(
          color: sel ? AppTheme.darkNavy : AppTheme.slate100,
          borderRadius: BorderRadius.circular(12),
        ),
        alignment: Alignment.center,
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.bold,
            color: sel ? Colors.white : AppTheme.slate700,
          ),
        ),
      ),
    );
  }
}
