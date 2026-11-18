import 'package:flutter/material.dart';
import '../l10n/app_localizations.dart';
import '../theme/app_theme.dart';
import '../components/glass_ui.dart';
import '../types/godude.dart';
import '../utils/calculations.dart';

class ProfileView extends StatefulWidget {
  final CustomerProfile profile;
  final List<ActivityBooking> bookings;
  final List<SavingsTransaction> transactions;
  final Future<void> Function(String fullName, String email) onUpdateProfile;
  final Future<void> Function(
      String label, String addressLine, String city, String landmark) onAddAddress;
  final Future<void> Function(String bankName, String branchName,
      String accountHolder, String accountNumber) onAddBankAccount;
  final VoidCallback? onOpenDriverMode;
  final VoidCallback onSignOut;

  const ProfileView({
    super.key,
    required this.profile,
    required this.bookings,
    required this.transactions,
    required this.onUpdateProfile,
    required this.onAddAddress,
    required this.onAddBankAccount,
    this.onOpenDriverMode,
    required this.onSignOut,
  });

  @override
  State<ProfileView> createState() => _ProfileViewState();
}

class _ProfileViewState extends State<ProfileView> {
  bool _isEditing = false;
  late TextEditingController _nameController;
  late TextEditingController _emailController;

  bool _isAddingAddress = false;
  String _newAddressLabel = 'Home';
  final TextEditingController _addressLineController = TextEditingController();
  final TextEditingController _cityController = TextEditingController();
  final TextEditingController _landmarkController = TextEditingController();

  bool _isAddingBank = false;
  final TextEditingController _bankNameController = TextEditingController();
  final TextEditingController _branchController = TextEditingController();
  final TextEditingController _holderController = TextEditingController();
  final TextEditingController _acctNumController = TextEditingController();

  String? _policyModalTitle;
  String? _policyModalContent;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(text: widget.profile.fullName);
    _emailController = TextEditingController(text: widget.profile.email);
    _holderController.text = widget.profile.fullName;
  }

  @override
  void dispose() {
    _nameController.dispose();
    _emailController.dispose();
    _addressLineController.dispose();
    _cityController.dispose();
    _landmarkController.dispose();
    _bankNameController.dispose();
    _branchController.dispose();
    _holderController.dispose();
    _acctNumController.dispose();
    super.dispose();
  }

  Future<void> _savePersonalInfo() async {
    if (_nameController.text.trim().isEmpty) return;
    await widget.onUpdateProfile(
      _nameController.text.trim(),
      _emailController.text.trim(),
    );
    if (mounted) setState(() => _isEditing = false);
  }

  Future<void> _saveNewAddress() async {
    final line = _addressLineController.text.trim();
    if (line.isEmpty) return;
    await widget.onAddAddress(
      _newAddressLabel,
      line,
      _cityController.text.trim(),
      _landmarkController.text.trim(),
    );
    if (mounted) {
      setState(() {
        _isAddingAddress = false;
        _addressLineController.clear();
        _landmarkController.clear();
      });
    }
  }

  Future<void> _saveNewBank() async {
    if (_bankNameController.text.trim().isEmpty ||
        _acctNumController.text.trim().length < 6) {
      return;
    }
    await widget.onAddBankAccount(
      _bankNameController.text.trim(),
      _branchController.text.trim().isEmpty
          ? 'Main Branch'
          : _branchController.text.trim(),
      _holderController.text.trim().isEmpty
          ? widget.profile.fullName
          : _holderController.text.trim(),
      _acctNumController.text.trim(),
    );
    if (mounted) {
      setState(() {
        _isAddingBank = false;
        _acctNumController.clear();
        _branchController.clear();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final ledger = summarizeSavingsLedger(widget.transactions);
    final lifetimeSaved =
        ledger.totalBalanceLKR + ledger.totalWithdrawnLKR + ledger.totalDonatedLKR;

    final totalFoodOrders = widget.bookings
        .where((b) => b.serviceType == 'Food Delivery' && b.status != 'Cancelled')
        .length;

    final totalRides = widget.bookings
        .where((b) =>
            (b.serviceType == 'Ride Booking' ||
                b.serviceType == 'Parcel Delivery' ||
                b.serviceType == 'Flexible Ride') &&
            b.status != 'Cancelled')
        .length;

    return Stack(
      children: [
        SingleChildScrollView(
          padding: const EdgeInsets.only(bottom: 120),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              GlassHeroHeader(
                glowColor: AppTheme.skyBlue,
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 22),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 10, vertical: 4),
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Text(
                              'Account ${widget.profile.accountId}',
                              style: const TextStyle(
                                color: AppTheme.skyBlue,
                                fontSize: 11,
                                fontWeight: FontWeight.bold,
                                fontFamily: 'monospace',
                              ),
                            ),
                          ),
                          IconButton(
                            icon: Icon(
                              _isEditing ? Icons.check : Icons.edit,
                              color: Colors.white,
                              size: 18,
                            ),
                            onPressed: () {
                              if (_isEditing) {
                                _savePersonalInfo();
                              } else {
                                setState(() => _isEditing = true);
                              }
                            },
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      if (!_isEditing) ...[
                        Row(
                          children: [
                            Container(
                              width: 50,
                              height: 50,
                              decoration: BoxDecoration(
                                color: AppTheme.primaryBlue,
                                shape: BoxShape.circle,
                                border:
                                    Border.all(color: AppTheme.skyBlue, width: 2),
                              ),
                              alignment: Alignment.center,
                              child: Text(
                                widget.profile.fullName
                                    .split(' ')
                                    .map((n) => n.isNotEmpty ? n[0] : '')
                                    .take(2)
                                    .join(),
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 18,
                                  fontWeight: FontWeight.w900,
                                ),
                              ),
                            ),
                            const SizedBox(width: 14),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    widget.profile.fullName,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 18,
                                      fontWeight: FontWeight.w900,
                                    ),
                                  ),
                                  Text(
                                    '${widget.profile.phone}${widget.profile.email.isNotEmpty ? ' · ${widget.profile.email}' : ''}',
                                    style: const TextStyle(
                                      color: Color(0xFFBAE6FD),
                                      fontSize: 11,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    'Member since ${widget.profile.memberSince} · ${widget.profile.rating} ★ Rating',
                                    style: const TextStyle(
                                      color: AppTheme.foodYellow,
                                      fontSize: 10,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ] else ...[
                        TextField(
                          controller: _nameController,
                          cursorColor: AppTheme.skyBlue,
                          style: const TextStyle(
                              color: Colors.white,
                              fontSize: 13,
                              fontWeight: FontWeight.w600),
                          decoration: InputDecoration(
                            labelText: 'Full Name',
                            labelStyle: const TextStyle(
                                color: AppTheme.skyBlue, fontSize: 11),
                            filled: true,
                            fillColor: Colors.white.withValues(alpha: 0.14),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(14),
                              borderSide: BorderSide(
                                  color: Colors.white.withValues(alpha: 0.28)),
                            ),
                            focusedBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(14),
                              borderSide: const BorderSide(
                                  color: AppTheme.skyBlue, width: 1.6),
                            ),
                          ),
                        ),
                        const SizedBox(height: 10),
                        TextField(
                          controller: _emailController,
                          cursorColor: AppTheme.skyBlue,
                          style: const TextStyle(
                              color: Colors.white,
                              fontSize: 13,
                              fontWeight: FontWeight.w600),
                          decoration: InputDecoration(
                            labelText: 'Email',
                            labelStyle: const TextStyle(
                                color: AppTheme.skyBlue, fontSize: 11),
                            filled: true,
                            fillColor: Colors.white.withValues(alpha: 0.14),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(14),
                              borderSide: BorderSide(
                                  color: Colors.white.withValues(alpha: 0.28)),
                            ),
                            focusedBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(14),
                              borderSide: const BorderSide(
                                  color: AppTheme.skyBlue, width: 1.6),
                            ),
                          ),
                        ),
                        const SizedBox(height: 10),
                        ElevatedButton(
                          onPressed: _savePersonalInfo,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppTheme.primaryBlue,
                            foregroundColor: Colors.white,
                          ),
                          child: const Text('Save Profile Changes'),
                        ),
                      ],
                    ],
                  ),
              ),
              Padding(
                padding: const EdgeInsets.all(16.0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: _buildMetricBox(
                            label: 'Food Orders',
                            value: '$totalFoodOrders',
                            sub: 'Completed',
                            color: AppTheme.foodGreen,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: _buildMetricBox(
                            label: 'Rides & Courier',
                            value: '$totalRides',
                            sub: 'Completed',
                            color: AppTheme.primaryBlue,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: _buildMetricBox(
                            label: 'Total Saved',
                            value: 'LKR ${formatLKR(lifetimeSaved)}',
                            sub: '10% Auto',
                            color: AppTheme.savingsOrange,
                          ),
                        ),
                      ],
                    ),
                    if (widget.onOpenDriverMode != null) ...[
                      const SizedBox(height: 14),
                      ElevatedButton.icon(
                        onPressed: widget.onOpenDriverMode,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppTheme.darkNavy,
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                        icon: const Icon(Icons.directions_car, size: 18),
                        label: Text(
                          widget.profile.driverProfile != null
                              ? 'Open Driver Partner Console (${widget.profile.driverProfile!.plateNumber})'
                              : 'Switch to Driver Partner Mode',
                          style: const TextStyle(
                              fontSize: 12, fontWeight: FontWeight.bold),
                        ),
                      ),
                    ],
                    const SizedBox(height: 14),
                    AnimatedBuilder(
                      animation: ThemeController.instance,
                      builder: (context, _) {
                        final darkOn = ThemeController.instance.isDarkMode;
                        return GlassCard(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 14, vertical: 10),
                          borderRadius: 18,
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Expanded(
                                child: Row(
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.all(8),
                                      decoration: BoxDecoration(
                                        color: (darkOn
                                                ? AppTheme.skyBlue
                                                : AppTheme.primaryBlue)
                                            .withValues(alpha: 0.14),
                                        borderRadius: BorderRadius.circular(12),
                                      ),
                                      child: Icon(
                                        darkOn
                                            ? Icons.dark_mode_rounded
                                            : Icons.light_mode_rounded,
                                        size: 18,
                                        color: darkOn
                                            ? AppTheme.skyBlue
                                            : AppTheme.primaryBlue,
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            'Glass Appearance',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontSize: 13,
                                              fontWeight: FontWeight.w800,
                                              color:
                                                  AppTheme.primaryText(context),
                                            ),
                                          ),
                                          Text(
                                            darkOn
                                                ? 'Dark Frost Mode active'
                                                : 'Light Frost Mode active',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontSize: 10.5,
                                              color: AppTheme.mutedText(context),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 8),
                              Switch(
                                value: darkOn,
                                activeThumbColor: AppTheme.skyBlue,
                                onChanged: (_) =>
                                    ThemeController.instance.toggleLightDark(),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                    const SizedBox(height: 18),

                    // Saved Addresses
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Text(
                            'Saved Delivery Addresses',
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w900,
                              color: AppTheme.primaryText(context),
                            ),
                          ),
                        ),
                        InkWell(
                          onTap: () => setState(
                              () => _isAddingAddress = !_isAddingAddress),
                          child: Text(
                            _isAddingAddress ? 'Cancel' : '+ Add Address',
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                              color: AppTheme.primaryBlue,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    if (_isAddingAddress) ...[
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: AppTheme.cardSurface(context),
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: AppTheme.subtleBorder(context)),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            DropdownButton<String>(
                              value: _newAddressLabel,
                              isExpanded: true,
                              items: ['Home', 'Work', 'Other'].map((l) {
                                return DropdownMenuItem(
                                    value: l, child: Text(l));
                              }).toList(),
                              onChanged: (v) {
                                if (v != null) {
                                  setState(() => _newAddressLabel = v);
                                }
                              },
                            ),
                            TextField(
                              controller: _addressLineController,
                              style: const TextStyle(fontSize: 12),
                              decoration: const InputDecoration(
                                labelText: 'Address Line',
                                labelStyle: TextStyle(fontSize: 11),
                              ),
                            ),
                            TextField(
                              controller: _cityController,
                              style: const TextStyle(fontSize: 12),
                              decoration: const InputDecoration(
                                labelText: 'City / Area',
                                labelStyle: TextStyle(fontSize: 11),
                              ),
                            ),
                            TextField(
                              controller: _landmarkController,
                              style: const TextStyle(fontSize: 12),
                              decoration: const InputDecoration(
                                labelText: 'Landmark',
                                labelStyle: TextStyle(fontSize: 11),
                              ),
                            ),
                            const SizedBox(height: 10),
                            ElevatedButton(
                              onPressed: _saveNewAddress,
                              style: ElevatedButton.styleFrom(
                                backgroundColor: AppTheme.primaryBlue,
                                foregroundColor: Colors.white,
                              ),
                              child: const Text('Save Address'),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                    ],
                    if (widget.profile.savedAddresses.isEmpty)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 8),
                        child: Text(
                          'No saved addresses yet.',
                          style:
                              TextStyle(fontSize: 11, color: AppTheme.slate500),
                        ),
                      )
                    else
                      ...widget.profile.savedAddresses.map((addr) {
                        return Container(
                          margin: const EdgeInsets.only(bottom: 8),
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: AppTheme.cardSurface(context),
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(color: AppTheme.subtleBorder(context)),
                          ),
                          child: Row(
                            children: [
                              Icon(
                                addr.label == 'Home'
                                    ? Icons.home
                                    : addr.label == 'Work'
                                        ? Icons.work
                                        : Icons.location_on,
                                size: 20,
                                color: AppTheme.primaryBlue,
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(addr.label,
                                        style: const TextStyle(
                                            fontSize: 13,
                                            fontWeight: FontWeight.bold)),
                                    Text(
                                      '${addr.addressLine}, ${addr.city}',
                                      style: const TextStyle(
                                          fontSize: 11,
                                          color: AppTheme.slate600),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        );
                      }),

                    const SizedBox(height: 20),

                    // Bank Accounts
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Text(
                            'Linked Sri Lankan Bank Accounts',
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w900,
                              color: AppTheme.primaryText(context),
                            ),
                          ),
                        ),
                        InkWell(
                          onTap: () =>
                              setState(() => _isAddingBank = !_isAddingBank),
                          child: Text(
                            _isAddingBank ? 'Cancel' : '+ Link Bank',
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                              color: AppTheme.primaryBlue,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    if (_isAddingBank) ...[
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: AppTheme.slate200),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            TextField(
                              controller: _bankNameController,
                              decoration: const InputDecoration(
                                  labelText: 'Bank Name (e.g. Commercial Bank)'),
                            ),
                            TextField(
                              controller: _branchController,
                              decoration: const InputDecoration(
                                  labelText: 'Branch Name'),
                            ),
                            TextField(
                              controller: _holderController,
                              decoration: const InputDecoration(
                                  labelText: 'Account Holder Name'),
                            ),
                            TextField(
                              controller: _acctNumController,
                              keyboardType: TextInputType.number,
                              decoration: const InputDecoration(
                                  labelText: 'Account Number'),
                            ),
                            const SizedBox(height: 10),
                            ElevatedButton(
                              onPressed: _saveNewBank,
                              style: ElevatedButton.styleFrom(
                                  backgroundColor: AppTheme.primaryBlue,
                                  foregroundColor: Colors.white),
                              child: const Text('Save Bank Account'),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                    ],
                    if (widget.profile.bankAccounts.isEmpty)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 8),
                        child: Text(
                          'Link a Sri Lankan bank account to withdraw your 10% Savings.',
                          style:
                              TextStyle(fontSize: 11, color: AppTheme.slate500),
                        ),
                      )
                    else
                      ...widget.profile.bankAccounts.map((b) {
                        return Container(
                          margin: const EdgeInsets.only(bottom: 8),
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: AppTheme.cardSurface(context),
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(color: AppTheme.subtleBorder(context)),
                          ),
                          child: Row(
                            children: [
                              const Icon(Icons.account_balance,
                                  size: 20, color: AppTheme.primaryBlue),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(b.bankName,
                                        style: const TextStyle(
                                            fontSize: 13,
                                            fontWeight: FontWeight.bold)),
                                    Text(
                                      '${b.branchName} · ${b.accountNumberMasked}',
                                      style: const TextStyle(
                                          fontSize: 11,
                                          color: AppTheme.slate600),
                                    ),
                                  ],
                                ),
                              ),
                              if (b.isVerified)
                                const Icon(Icons.check_circle,
                                    size: 16, color: AppTheme.foodGreen),
                            ],
                          ),
                        );
                      }),

                    const SizedBox(height: 20),

                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 12),
                      decoration: BoxDecoration(
                        color: AppTheme.cardSurface(context),
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(color: AppTheme.subtleBorder(context)),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.translate,
                              size: 20, color: AppTheme.primaryBlue),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  LocaleController.instance.tr('app_language'),
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w800,
                                    color: AppTheme.primaryText(context),
                                  ),
                                ),
                                Text(
                                  LocaleController.instance.tr('language_sub'),
                                  style: TextStyle(
                                    fontSize: 10,
                                    color: AppTheme.mutedText(context),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const LanguageSwitcherChip(),
                        ],
                      ),
                    ),

                    const SizedBox(height: 20),

                    Text(
                      'Governance & Platform Policies',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w900,
                        color: AppTheme.primaryText(context),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Container(
                      decoration: BoxDecoration(
                        color: AppTheme.cardSurface(context),
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(color: AppTheme.subtleBorder(context)),
                      ),
                      child: Column(
                        children: [
                          _policyTile(
                            '10% Automatic Savings Policy',
                            'Every eligible net transaction credits 10% to your savings ledger.',
                            'GO dUDe credits 10% of eligible food and ride amounts directly to your wallet upon completion.',
                          ),
                          const Divider(height: 1),
                          _policyTile(
                            'Monthly Bank Withdrawal Terms',
                            'One withdrawal per calendar month, minimum LKR 200.',
                            'Customer withdrawals are processed via CEFT / SLIPS once per calendar month.',
                          ),
                          const Divider(height: 1),
                          _policyTile(
                            'Charity Organization Verification',
                            '100% of social donations disbursed to registered Sri Lankan charities.',
                            'Charities on GO dUDe are verified with registration numbers and audit reporting.',
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 20),
                    OutlinedButton.icon(
                      onPressed: widget.onSignOut,
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.red,
                        side: const BorderSide(color: Colors.red),
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      icon: const Icon(Icons.logout, size: 16),
                      label: const Text('Sign Out'),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        if (_policyModalTitle != null)
          Container(
            color: Colors.black54,
            alignment: Alignment.center,
            padding: const EdgeInsets.all(20),
            child: Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: AppTheme.cardSurface(context),
                borderRadius: BorderRadius.circular(24),
                border: Border.all(color: AppTheme.subtleBorder(context)),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: Text(
                          _policyModalTitle!,
                          style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w900,
                              color: AppTheme.primaryText(context)),
                        ),
                      ),
                      IconButton(
                        icon: Icon(Icons.close,
                            color: AppTheme.primaryText(context)),
                        onPressed: () {
                          setState(() {
                            _policyModalTitle = null;
                            _policyModalContent = null;
                          });
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Text(_policyModalContent!,
                      style: TextStyle(
                          fontSize: 12,
                          color: AppTheme.secondaryText(context))),
                  const SizedBox(height: 16),
                  ElevatedButton(
                    onPressed: () {
                      setState(() {
                        _policyModalTitle = null;
                        _policyModalContent = null;
                      });
                    },
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppTheme.primaryBlue,
                      foregroundColor: Colors.white,
                    ),
                    child: const Text('Understood'),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildMetricBox({
    required String label,
    required String value,
    required String sub,
    required Color color,
  }) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppTheme.cardSurface(context),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppTheme.subtleBorder(context)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label,
              style: TextStyle(fontSize: 10, color: AppTheme.mutedText(context))),
          const SizedBox(height: 2),
          Text(
            value,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w900,
              color: color,
            ),
          ),
          Text(sub,
              style: TextStyle(fontSize: 9, color: AppTheme.mutedText(context))),
        ],
      ),
    );
  }

  Widget _policyTile(String title, String subtitle, String content) {
    return Material(
      type: MaterialType.transparency,
      child: ListTile(
        title: Text(title,
            style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.bold,
                color: AppTheme.primaryText(context))),
        subtitle: Text(subtitle,
            style: TextStyle(fontSize: 10, color: AppTheme.mutedText(context))),
        trailing: Icon(Icons.chevron_right,
            size: 16, color: AppTheme.mutedText(context)),
        onTap: () {
          setState(() {
            _policyModalTitle = title;
            _policyModalContent = content;
          });
        },
      ),
    );
  }
}
