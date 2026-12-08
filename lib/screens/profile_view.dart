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
    String label,
    String addressLine,
    String city,
    String landmark,
  )
  onAddAddress;
  final Future<void> Function(
    String bankName,
    String branchName,
    String accountHolder,
    String accountNumber,
  )
  onAddBankAccount;
  final VoidCallback? onOpenDriverMode;
  final VoidCallback? onOpenSavings;
  final VoidCallback? onOpenOffers;
  final VoidCallback onSignOut;
  final double savingsPct;

  const ProfileView({
    super.key,
    this.savingsPct = 10.0,
    required this.profile,
    required this.bookings,
    required this.transactions,
    required this.onUpdateProfile,
    required this.onAddAddress,
    required this.onAddBankAccount,
    this.onOpenDriverMode,
    this.onOpenSavings,
    this.onOpenOffers,
    required this.onSignOut,
  });

  @override
  State<ProfileView> createState() => _ProfileViewState();
}

class _ProfileViewState extends State<ProfileView> {
  bool _isEditing = false;
  late TextEditingController _nameController;
  late TextEditingController _emailController;

  String _newAddressLabel = 'Home';
  final TextEditingController _addressLineController = TextEditingController();
  final TextEditingController _cityController = TextEditingController();
  final TextEditingController _landmarkController = TextEditingController();

  final TextEditingController _bankNameController = TextEditingController();
  final TextEditingController _branchController = TextEditingController();
  final TextEditingController _holderController = TextEditingController();
  final TextEditingController _acctNumController = TextEditingController();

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

  Future<void> _saveNewAddress(VoidCallback closeModal) async {
    final line = _addressLineController.text.trim();
    if (line.isEmpty) return;
    await widget.onAddAddress(
      _newAddressLabel,
      line,
      _cityController.text.trim().isEmpty
          ? 'Colombo'
          : _cityController.text.trim(),
      _landmarkController.text.trim(),
    );
    _addressLineController.clear();
    _cityController.clear();
    _landmarkController.clear();
    closeModal();
  }

  Future<void> _saveNewBank(VoidCallback closeModal) async {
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
    _acctNumController.clear();
    _branchController.clear();
    _bankNameController.clear();
    closeModal();
  }

  void _openMembershipSheet(
    int totalFoodOrders,
    int totalRides,
    int lifetimeSaved,
  ) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppTheme.cardSurface(context),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'GoDude Membership & Activity',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w900,
                color: AppTheme.primaryText(ctx),
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'Account ${widget.profile.accountId} · Member since ${widget.profile.memberSince} · ${widget.profile.rating} ★',
              style: TextStyle(fontSize: 12, color: AppTheme.mutedText(ctx)),
            ),
            const SizedBox(height: 16),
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
                    sub: '${widget.savingsPct.round()}% Auto',
                    color: AppTheme.savingsOrange,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            if (widget.onOpenSavings != null)
              ElevatedButton(
                onPressed: () {
                  Navigator.of(ctx).pop();
                  widget.onOpenSavings!();
                },
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.primaryBlue,
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                child: const Text('Open Savings Wallet'),
              ),
          ],
        ),
      ),
    );
  }

  void _openSavedAddressesSheet() {
    bool adding = false;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppTheme.cardSurface(context),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => Padding(
          padding: EdgeInsets.only(
            left: 18,
            right: 18,
            top: 18,
            bottom: MediaQuery.of(ctx).viewInsets.bottom + 20,
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'Saved Addresses',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w900,
                        color: AppTheme.primaryText(ctx),
                      ),
                    ),
                    TextButton.icon(
                      onPressed: () => setModalState(() => adding = !adding),
                      icon: Icon(adding ? Icons.close : Icons.add, size: 16),
                      label: Text(adding ? 'Cancel' : 'Add Address'),
                    ),
                  ],
                ),
                if (adding) ...[
                  DropdownButtonFormField<String>(
                    initialValue: _newAddressLabel,
                    items: ['Home', 'Work', 'Other']
                        .map((l) => DropdownMenuItem(value: l, child: Text(l)))
                        .toList(),
                    onChanged: (v) {
                      if (v != null) setState(() => _newAddressLabel = v);
                    },
                    decoration: const InputDecoration(labelText: 'Label'),
                  ),
                  TextField(
                    controller: _addressLineController,
                    decoration: const InputDecoration(
                      labelText: 'Address Line',
                    ),
                  ),
                  TextField(
                    controller: _cityController,
                    decoration: const InputDecoration(labelText: 'City / Area'),
                  ),
                  TextField(
                    controller: _landmarkController,
                    decoration: const InputDecoration(
                      labelText: 'Landmark (optional)',
                    ),
                  ),
                  const SizedBox(height: 12),
                  ElevatedButton(
                    onPressed: () => _saveNewAddress(() {
                      if (ctx.mounted) {
                        setModalState(() => adding = false);
                      }
                      if (mounted) setState(() {});
                    }),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppTheme.primaryBlue,
                      foregroundColor: Colors.white,
                    ),
                    child: const Text('Save Address'),
                  ),
                  const SizedBox(height: 12),
                ],
                if (widget.profile.savedAddresses.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 16),
                    child: Text(
                      'No saved addresses yet. Tap + Add Address to save Home or Work.',
                      style: TextStyle(fontSize: 12, color: AppTheme.slate500),
                    ),
                  )
                else
                  ...widget.profile.savedAddresses.map(
                    (addr) => Container(
                      margin: const EdgeInsets.only(bottom: 8),
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: AppTheme.softSurface(ctx),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: AppTheme.subtleBorder(ctx)),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            addr.label == 'Home'
                                ? Icons.home_outlined
                                : addr.label == 'Work'
                                ? Icons.work_outline
                                : Icons.location_on_outlined,
                            color: AppTheme.primaryBlue,
                            size: 20,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  addr.label,
                                  style: const TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                                Text(
                                  '${addr.addressLine}, ${addr.city}',
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: AppTheme.mutedText(ctx),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _openPaymentsSheet() {
    bool addingBank = false;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppTheme.cardSurface(context),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => Padding(
          padding: EdgeInsets.only(
            left: 18,
            right: 18,
            top: 18,
            bottom: MediaQuery.of(ctx).viewInsets.bottom + 20,
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'Payments & Linked Banks',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w900,
                        color: AppTheme.primaryText(ctx),
                      ),
                    ),
                    TextButton.icon(
                      onPressed: () =>
                          setModalState(() => addingBank = !addingBank),
                      icon: Icon(
                        addingBank ? Icons.close : Icons.add,
                        size: 16,
                      ),
                      label: Text(addingBank ? 'Cancel' : 'Link Bank'),
                    ),
                  ],
                ),
                if (addingBank) ...[
                  TextField(
                    controller: _bankNameController,
                    decoration: const InputDecoration(
                      labelText: 'Bank Name (e.g. Commercial Bank)',
                    ),
                  ),
                  TextField(
                    controller: _branchController,
                    decoration: const InputDecoration(labelText: 'Branch Name'),
                  ),
                  TextField(
                    controller: _holderController,
                    decoration: const InputDecoration(
                      labelText: 'Account Holder Name',
                    ),
                  ),
                  TextField(
                    controller: _acctNumController,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Account Number',
                    ),
                  ),
                  const SizedBox(height: 12),
                  ElevatedButton(
                    onPressed: () => _saveNewBank(() {
                      if (ctx.mounted) {
                        setModalState(() => addingBank = false);
                      }
                      if (mounted) setState(() {});
                    }),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppTheme.primaryBlue,
                      foregroundColor: Colors.white,
                    ),
                    child: const Text('Save Bank Account'),
                  ),
                  const SizedBox(height: 12),
                ],
                if (widget.profile.bankAccounts.isEmpty)
                  Padding(
                    padding: EdgeInsets.symmetric(vertical: 12),
                    child: Text(
                      'Link a Sri Lankan bank account to withdraw your ${widget.savingsPct.round()}% Savings balance. Cards & LankaPay QR are supported at checkout.',
                      style: TextStyle(fontSize: 12, color: AppTheme.slate500),
                    ),
                  )
                else
                  ...widget.profile.bankAccounts.map(
                    (b) => Container(
                      margin: const EdgeInsets.only(bottom: 8),
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: AppTheme.softSurface(ctx),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: AppTheme.subtleBorder(ctx)),
                      ),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.account_balance,
                            size: 20,
                            color: AppTheme.primaryBlue,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  b.bankName,
                                  style: const TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                                Text(
                                  '${b.branchName} · ${b.accountNumberMasked}',
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: AppTheme.mutedText(ctx),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (b.isVerified)
                            const Icon(
                              Icons.check_circle,
                              size: 16,
                              color: AppTheme.foodGreen,
                            ),
                        ],
                      ),
                    ),
                  ),
                if (widget.onOpenSavings != null) ...[
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    onPressed: () {
                      Navigator.of(ctx).pop();
                      widget.onOpenSavings!();
                    },
                    icon: const Icon(Icons.savings_outlined, size: 18),
                    label: Text(
                      'View ${widget.savingsPct.round()}% Savings Ledger & Withdrawals',
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _openHelpAndPoliciesSheet() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppTheme.cardSurface(context),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Help, Support & Governance Policies',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w900,
                color: AppTheme.primaryText(ctx),
              ),
            ),
            const SizedBox(height: 12),
            _policySummaryTile(
              ctx,
              '${widget.savingsPct.round()}% Automatic Savings Policy',
              'GO dUDe credits ${widget.savingsPct.round()}% of eligible delivery fees & completed rides directly to your savings ledger.',
            ),
            const Divider(height: 16),
            _policySummaryTile(
              ctx,
              'Monthly Bank Withdrawal Terms',
              'Customer withdrawals are processed via CEFT / SLIPS once per calendar month (minimum LKR 200).',
            ),
            const Divider(height: 16),
            _policySummaryTile(
              ctx,
              'Charity Organization Verification',
              '100% of social donations go to registered Sri Lankan charities with verified audit reporting.',
            ),
            const SizedBox(height: 12),
            ElevatedButton(
              onPressed: () => Navigator.of(ctx).pop(),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.primaryBlue,
                foregroundColor: Colors.white,
              ),
              child: const Text('Close'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _policySummaryTile(BuildContext ctx, String title, String body) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.bold,
            color: AppTheme.primaryText(ctx),
          ),
        ),
        const SizedBox(height: 3),
        Text(
          body,
          style: TextStyle(fontSize: 11.5, color: AppTheme.mutedText(ctx)),
        ),
      ],
    );
  }

  void _openAboutSheet() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppTheme.cardSurface(context),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'About GO dUDe Sri Lanka',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w900,
                color: AppTheme.primaryText(ctx),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'GO dUDe is Sri Lanka\'s super app for passenger rides, return journeys, courier parcels, GoDude Eats food delivery, and automated ${widget.savingsPct.round()}% customer savings.',
              style: TextStyle(
                fontSize: 12,
                color: AppTheme.secondaryText(ctx),
              ),
            ),
            const SizedBox(height: 12),
            Text(
              'Account ID: ${widget.profile.accountId}\nJoined: ${widget.profile.memberSince}',
              style: TextStyle(fontSize: 11, color: AppTheme.mutedText(ctx)),
            ),
            const SizedBox(height: 16),
            ElevatedButton(
              onPressed: () => Navigator.of(ctx).pop(),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.primaryBlue,
                foregroundColor: Colors.white,
              ),
              child: const Text('Got it'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ledger = summarizeSavingsLedger(widget.transactions);
    final lifetimeSaved =
        ledger.totalBalanceLKR +
        ledger.totalWithdrawnLKR +
        ledger.totalDonatedLKR;

    final totalFoodOrders = widget.bookings
        .where(
          (b) => b.serviceType == 'Food Delivery' && b.status != 'Cancelled',
        )
        .length;

    final totalRides = widget.bookings
        .where(
          (b) =>
              (b.serviceType == 'Ride Booking' ||
                  b.serviceType == 'Parcel Delivery' ||
                  b.serviceType == 'Flexible Ride') &&
              b.status != 'Cancelled',
        )
        .length;

    return SingleChildScrollView(
      padding: const EdgeInsets.only(bottom: 120),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Clean Compact Account Header (GoDude Navy Frosted Header)
          GlassHeroHeader(
            glowColor: AppTheme.skyBlue,
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Container(
                      width: 48,
                      height: 48,
                      decoration: BoxDecoration(
                        color: AppTheme.primaryBlue,
                        shape: BoxShape.circle,
                        border: Border.all(color: AppTheme.skyBlue, width: 2),
                      ),
                      alignment: Alignment.center,
                      child: Text(
                        widget.profile.fullName
                            .split(' ')
                            .map((n) => n.isNotEmpty ? n[0] : '')
                            .take(2)
                            .join()
                            .toUpperCase(),
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 17,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            widget.profile.fullName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 17,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                          Text(
                            '${widget.profile.phone}${widget.profile.email.isNotEmpty ? ' · ${widget.profile.email}' : ''}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: AppTheme.brandSoftMint,
                              fontSize: 11,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Row(
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 7,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: Colors.white.withValues(alpha: 0.14),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Text(
                                  widget.profile.accountId,
                                  style: const TextStyle(
                                    color: AppTheme.skyBlue,
                                    fontSize: 10,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Text(
                                '${widget.profile.rating} ★',
                                style: const TextStyle(
                                  color: AppTheme.foodYellow,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: _isEditing ? 'Save Profile' : 'Edit Profile',
                      icon: Icon(
                        _isEditing ? Icons.check_circle : Icons.edit_outlined,
                        color: Colors.white,
                        size: 20,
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
                if (_isEditing) ...[
                  const SizedBox(height: 12),
                  TextField(
                    controller: _nameController,
                    cursorColor: AppTheme.skyBlue,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                    decoration: InputDecoration(
                      labelText: 'Full Name',
                      labelStyle: const TextStyle(
                        color: AppTheme.skyBlue,
                        fontSize: 11,
                      ),
                      filled: true,
                      fillColor: Colors.white.withValues(alpha: 0.14),
                      isDense: true,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: _emailController,
                    cursorColor: AppTheme.skyBlue,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                    decoration: InputDecoration(
                      labelText: 'Email',
                      labelStyle: const TextStyle(
                        color: AppTheme.skyBlue,
                        fontSize: 11,
                      ),
                      filled: true,
                      fillColor: Colors.white.withValues(alpha: 0.14),
                      isDense: true,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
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

          // PickMe-Inspired Account Body (Promo Banner + Clean Rounded Action Cards)
          Padding(
            padding: const EdgeInsets.all(16.0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Top Orange Savings Banner ("Start saving")
                InkWell(
                  onTap: widget.onOpenSavings,
                  borderRadius: BorderRadius.circular(18),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 14,
                    ),
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        colors: [
                          AppTheme.brandTeal,
                          AppTheme.brandTealDark,
                          AppTheme.brandDeepTeal,
                        ],
                        begin: Alignment.centerLeft,
                        end: Alignment.centerRight,
                      ),
                      borderRadius: BorderRadius.circular(18),
                      boxShadow: [
                        BoxShadow(
                          color: AppTheme.brandTeal.withValues(alpha: 0.28),
                          blurRadius: 12,
                          offset: const Offset(0, 4),
                        ),
                      ],
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 7,
                                ),
                                decoration: BoxDecoration(
                                  color: Colors.white,
                                  borderRadius: BorderRadius.circular(20),
                                ),
                                child: const Text(
                                  'Start saving',
                                  style: TextStyle(
                                    color: AppTheme.slate900,
                                    fontSize: 12,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 8),
                              Text(
                                '${widget.savingsPct.round()}% Wallet Balance · LKR ${formatLKR(ledger.totalBalanceLKR)}',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Container(
                          width: 48,
                          height: 48,
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.22),
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(
                            Icons.savings_rounded,
                            color: Colors.white,
                            size: 26,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),

                const SizedBox(height: 14),

                // Card 1: Membership
                _buildPickMeMenuCard(
                  context: context,
                  icon: Icons.card_membership_outlined,
                  title: 'Membership',
                  onTap: () => _openMembershipSheet(
                    totalFoodOrders,
                    totalRides,
                    lifetimeSaved,
                  ),
                ),

                // Card 2: Help and Support
                _buildPickMeMenuCard(
                  context: context,
                  icon: Icons.help_outline_rounded,
                  title: 'Help and Support',
                  onTap: _openHelpAndPoliciesSheet,
                ),

                // Card 3: Saved Addresses ("New" badge)
                _buildPickMeMenuCard(
                  context: context,
                  icon: Icons.favorite_border_rounded,
                  title: 'Saved Addresses',
                  badgeLabel: 'New',
                  onTap: _openSavedAddressesSheet,
                ),

                // Card 4: Earn with GoDude (only wired in Partner-capable sessions; safe informational sheet in Customer app)
                if (widget.onOpenDriverMode != null)
                  _buildPickMeMenuCard(
                    context: context,
                    icon: Icons.directions_car_outlined,
                    title: 'Earn with GoDude',
                    onTap: widget.onOpenDriverMode!,
                  ),

                // Card 5: Payments
                _buildPickMeMenuCard(
                  context: context,
                  icon: Icons.account_balance_wallet_outlined,
                  title: 'Payments',
                  onTap: _openPaymentsSheet,
                ),

                // Card 6: Redeem Vouchers ("New" badge)
                _buildPickMeMenuCard(
                  context: context,
                  icon: Icons.confirmation_number_outlined,
                  title: 'Redeem Vouchers',
                  badgeLabel: 'New',
                  onTap: () {
                    if (widget.onOpenOffers != null) {
                      widget.onOpenOffers!();
                    }
                  },
                ),

                // Card 7: Appearance & Language (Compact PickMe-styled Card)
                Container(
                  margin: const EdgeInsets.only(bottom: 10),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: AppTheme.cardSurface(context),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: AppTheme.subtleBorder(context)),
                  ),
                  child: Column(
                    children: [
                      AnimatedBuilder(
                        animation: ThemeController.instance,
                        builder: (context, _) {
                          final darkOn = ThemeController.instance.isDarkMode;
                          return Row(
                            children: [
                              Icon(
                                darkOn
                                    ? Icons.dark_mode_outlined
                                    : Icons.light_mode_outlined,
                                size: 22,
                                color: AppTheme.primaryText(context),
                              ),
                              const SizedBox(width: 14),
                              Expanded(
                                child: Text(
                                  'Glass Appearance',
                                  style: TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w700,
                                    color: AppTheme.primaryText(context),
                                  ),
                                ),
                              ),
                              Switch(
                                value: darkOn,
                                activeThumbColor: AppTheme.skyBlue,
                                onChanged: (_) =>
                                    ThemeController.instance.toggleLightDark(),
                              ),
                            ],
                          );
                        },
                      ),
                      const Divider(height: 12),
                      Row(
                        children: [
                          Icon(
                            Icons.translate_rounded,
                            size: 20,
                            color: AppTheme.primaryText(context),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Text(
                              LocaleController.instance.tr('app_language'),
                              style: TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w700,
                                color: AppTheme.primaryText(context),
                              ),
                            ),
                          ),
                          const LanguageSwitcherChip(),
                        ],
                      ),
                    ],
                  ),
                ),

                // Card 8: About Us
                _buildPickMeMenuCard(
                  context: context,
                  icon: Icons.info_outline_rounded,
                  title: 'About Us',
                  onTap: _openAboutSheet,
                ),

                const SizedBox(height: 12),

                const Center(
                  child: Text(
                    'Made in 🇱🇰 with ❤️',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: AppTheme.slate600,
                    ),
                  ),
                ),
                const SizedBox(height: 16),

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
    );
  }

  Widget _buildPickMeMenuCard({
    required BuildContext context,
    required IconData icon,
    required String title,
    String? badgeLabel,
    required VoidCallback onTap,
  }) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: AppTheme.cardSurface(context),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppTheme.subtleBorder(context)),
        boxShadow: const [
          BoxShadow(
            color: Color(0x06000000),
            blurRadius: 8,
            offset: Offset(0, 2),
          ),
        ],
      ),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(16),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
            child: Row(
              children: [
                Icon(icon, size: 22, color: AppTheme.primaryText(context)),
                const SizedBox(width: 14),
                Expanded(
                  child: Text(
                    title,
                    style: TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w700,
                      color: AppTheme.primaryText(context),
                    ),
                  ),
                ),
                if (badgeLabel != null) ...[
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFFDC2626),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      badgeLabel,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 10.5,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                ],
                Icon(
                  Icons.chevron_right_rounded,
                  size: 20,
                  color: AppTheme.mutedText(context),
                ),
              ],
            ),
          ),
        ),
      ),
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
        color: AppTheme.softSurface(context),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppTheme.subtleBorder(context)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(fontSize: 10, color: AppTheme.mutedText(context)),
          ),
          const SizedBox(height: 2),
          Text(
            value,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w900,
              color: color,
            ),
          ),
          Text(
            sub,
            style: TextStyle(fontSize: 9, color: AppTheme.mutedText(context)),
          ),
        ],
      ),
    );
  }
}
