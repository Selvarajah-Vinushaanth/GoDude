import 'dart:async';

import 'package:flutter/material.dart';

import '../components/glass_ui.dart';
import '../components/shimmer_skeleton.dart';
import '../services/api_client.dart';
import '../services/location_service.dart';
import '../theme/app_theme.dart';
import '../types/godude.dart';
import '../utils/calculations.dart';

class RestaurantModeView extends StatefulWidget {
  final ApiClient apiClient;
  final LocationService? locationService;
  final List<ActivityBooking> liveIncomingOrders;
  final int liveRestaurantSignal;
  final Map<String, dynamic>? liveRestaurantEvent;
  final String? controlledSubTab;
  final bool showInternalTabBar;
  final VoidCallback? onBack;

  const RestaurantModeView({
    super.key,
    required this.apiClient,
    this.locationService,
    this.liveIncomingOrders = const [],
    this.liveRestaurantSignal = 0,
    this.liveRestaurantEvent,
    this.controlledSubTab,
    this.showInternalTabBar = true,
    this.onBack,
  });

  @override
  State<RestaurantModeView> createState() => _RestaurantModeViewState();
}

class _RestaurantModeViewState extends State<RestaurantModeView> {
  bool _loading = true;
  bool _isBusy = false;
  bool _detectingGps = false;
  String _subTab = 'orders'; // 'orders' | 'menu' | 'earnings' | 'settings'
  String _orderFilter = 'all';
  int _selectedPrepMins = 15;
  String? _statusMessage;

  Restaurant? _restaurant;
  List<Map<String, dynamic>> _claimable = [];
  List<ActivityBooking> _orders = [];
  List<Map<String, dynamic>> _menuItems = [];
  Map<String, dynamic>? _earningsData;
  bool _loadingEarnings = false;
  Timer? _pollTimer;

  // Registration & settings form
  final TextEditingController _nameController = TextEditingController();
  final TextEditingController _cityController = TextEditingController();
  final TextEditingController _addressController = TextEditingController();
  final TextEditingController _taglineController = TextEditingController();
  final TextEditingController _phoneController = TextEditingController();
  final TextEditingController _radiusController = TextEditingController(
    text: '8',
  );
  final TextEditingController _minOrderController = TextEditingController(
    text: '0',
  );
  final TextEditingController _prepTimeController = TextEditingController(
    text: '20',
  );
  double? _gpsLat;
  double? _gpsLng;

  // New / Edit dish form
  bool _showAddDish = false;
  String? _editingDishId;
  final TextEditingController _dishNameController = TextEditingController();
  final TextEditingController _dishCategoryController = TextEditingController();
  final TextEditingController _dishDescController = TextEditingController();
  final TextEditingController _dishPriceController = TextEditingController();
  final TextEditingController _dishPromoPriceController =
      TextEditingController();

  @override
  void initState() {
    super.initState();
    if (widget.controlledSubTab != null &&
        widget.controlledSubTab!.isNotEmpty) {
      _subTab = widget.controlledSubTab!;
    }
    _loadMerchantData();
    int tick = 0;
    _pollTimer = Timer.periodic(const Duration(seconds: 8), (_) {
      if (!mounted) return;
      tick++;
      if (_restaurant != null) {
        _refreshOrders();
        if (tick % 3 == 0 && _restaurant!.approvalStatus != 'approved') {
          unawaited(_loadMerchantData(silent: true));
        }
      }
    });
  }

  @override
  void didUpdateWidget(covariant RestaurantModeView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.controlledSubTab != null &&
        widget.controlledSubTab != oldWidget.controlledSubTab &&
        widget.controlledSubTab != _subTab) {
      setState(() => _subTab = widget.controlledSubTab!);
      if (widget.controlledSubTab == 'earnings' && _restaurant != null) {
        unawaited(_refreshMerchantEarnings());
      }
    }
    if (widget.liveIncomingOrders.length !=
            oldWidget.liveIncomingOrders.length &&
        _restaurant != null) {
      _refreshOrders();
    }
    if (widget.liveRestaurantEvent != oldWidget.liveRestaurantEvent &&
        widget.liveRestaurantEvent != null) {
      _applyRealtimeRestaurantEvent(widget.liveRestaurantEvent!);
    }
    if (widget.liveRestaurantSignal != oldWidget.liveRestaurantSignal) {
      unawaited(_loadMerchantData(silent: _restaurant != null));
    }
  }

  void _applyRealtimeRestaurantEvent(Map<String, dynamic> event) {
    final rawRest = event['restaurant'];
    if (rawRest is Map &&
        (_restaurant == null || rawRest['id'] == _restaurant!.id)) {
      final prevStatus = _restaurant?.approvalStatus;
      final nextRest = Restaurant.fromJson(Map<String, dynamic>.from(rawRest));
      if (!mounted) return;
      setState(() {
        _restaurant = nextRest;
        _syncSettingsControllers(nextRest);
        if (prevStatus != null && prevStatus != nextRest.approvalStatus) {
          if (nextRest.approvalStatus == 'approved') {
            _statusMessage =
                'Your restaurant "${nextRest.name}" has been APPROVED! You can now open for orders.';
          } else {
            final reason = nextRest.rejectionReason?.trim();
            _statusMessage = reason != null && reason.isNotEmpty
                ? 'Restaurant ${nextRest.approvalStatus.toUpperCase()}: $reason'
                : 'Restaurant status changed to ${nextRest.approvalStatus.toUpperCase()}.';
          }
        }
      });
    }
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _nameController.dispose();
    _cityController.dispose();
    _addressController.dispose();
    _taglineController.dispose();
    _phoneController.dispose();
    _radiusController.dispose();
    _minOrderController.dispose();
    _prepTimeController.dispose();
    _dishNameController.dispose();
    _dishCategoryController.dispose();
    _dishDescController.dispose();
    _dishPriceController.dispose();
    _dishPromoPriceController.dispose();
    super.dispose();
  }

  void _syncSettingsControllers(Restaurant rest) {
    _phoneController.text = rest.contactPhone;
    _radiusController.text = rest.deliveryRadiusKm.toStringAsFixed(1);
    _minOrderController.text = rest.minOrderLKR.toString();
    _prepTimeController.text = rest.prepTimeMins.toString();
    _addressController.text = rest.address;
    _cityController.text = rest.city;
    _gpsLat = rest.lat;
    _gpsLng = rest.lng;
  }

  Future<void> _detectGpsForRestaurant() async {
    final loc = widget.locationService;
    if (loc == null) {
      setState(() => _statusMessage = 'Location service is not available.');
      return;
    }
    setState(() => _detectingGps = true);
    try {
      final fixRes = await loc.getCurrentFixDetailed();
      if (fixRes.fix == null) {
        setState(() {
          _statusMessage =
              fixRes.errorMessage ?? 'Unable to get device GPS coordinates.';
        });
        return;
      }
      _gpsLat = fixRes.fix!.lat;
      _gpsLng = fixRes.fix!.lng;
      try {
        final rev = await widget.apiClient.reverseGeocode(_gpsLat!, _gpsLng!);
        _addressController.text = rev.address;
        _cityController.text = rev.city;
      } catch (_) {}
      setState(() {
        _statusMessage =
            'GPS locked (${_gpsLat!.toStringAsFixed(4)}, ${_gpsLng!.toStringAsFixed(4)}).';
      });
    } finally {
      if (mounted) setState(() => _detectingGps = false);
    }
  }

  Future<void> _loadMerchantData({bool silent = false}) async {
    if (!silent || _restaurant == null) {
      setState(() => _loading = true);
    }
    try {
      final res = await widget.apiClient.fetchMerchantRestaurant();
      if (res['restaurant'] != null) {
        final prevStatus = _restaurant?.approvalStatus;
        final rest = Restaurant.fromJson(
          Map<String, dynamic>.from(res['restaurant'] as Map),
        );
        final results = await Future.wait([
          widget.apiClient.fetchMerchantOrders(),
          widget.apiClient.fetchMerchantMenu(),
        ]);
        if (!mounted) return;
        setState(() {
          _restaurant = rest;
          _syncSettingsControllers(rest);
          _orders = results[0] as List<ActivityBooking>;
          _menuItems = results[1] as List<Map<String, dynamic>>;
          _loading = false;
          if (prevStatus != null && prevStatus != rest.approvalStatus) {
            if (rest.approvalStatus == 'approved') {
              _statusMessage =
                  'Your restaurant "${rest.name}" has been APPROVED! You can now open for orders.';
            } else {
              final reason = rest.rejectionReason?.trim();
              _statusMessage = reason != null && reason.isNotEmpty
                  ? 'Restaurant ${rest.approvalStatus.toUpperCase()}: $reason'
                  : 'Restaurant status updated to ${rest.approvalStatus.toUpperCase()}.';
            }
          }
        });
        unawaited(_refreshMerchantEarnings());
      } else {
        if (!mounted) return;
        setState(() {
          _restaurant = null;
          _claimable = (res['claimableRestaurants'] as List<dynamic>? ?? [])
              .map((e) => Map<String, dynamic>.from(e as Map))
              .toList();
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _statusMessage = e.toString();
        });
      }
    }
  }

  Future<void> _refreshMerchantEarnings() async {
    if (_loadingEarnings) return;
    setState(() => _loadingEarnings = true);
    try {
      final data = await widget.apiClient.fetchMerchantEarnings();
      if (!mounted) return;
      setState(() {
        _earningsData = data;
        _loadingEarnings = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loadingEarnings = false);
    }
  }

  Future<void> _refreshOrders() async {
    try {
      final orders = await widget.apiClient.fetchMerchantOrders();
      if (mounted) setState(() => _orders = orders);
    } catch (_) {}
  }

  Future<void> _registerNewRestaurant() async {
    final name = _nameController.text.trim();
    final address = _addressController.text.trim();
    final city = _cityController.text.trim().isEmpty
        ? 'Colombo'
        : _cityController.text.trim();
    final tagline = _taglineController.text.trim().isEmpty
        ? 'Authentic Sri Lankan Kitchen on GO dUDe Eats'
        : _taglineController.text.trim();

    if (name.length < 2 || address.length < 2) {
      setState(
        () => _statusMessage =
            'Enter restaurant name and address (at least 2 characters).',
      );
      return;
    }
    setState(() => _isBusy = true);
    try {
      await widget.apiClient.registerOrClaimRestaurant(
        name: name,
        city: city,
        address: address,
        tagline: tagline,
        lat: _gpsLat,
        lng: _gpsLng,
        contactPhone: _phoneController.text.trim(),
        deliveryRadiusKm: double.tryParse(_radiusController.text.trim()),
        minOrderLKR: int.tryParse(_minOrderController.text.trim()),
        prepTimeMins: int.tryParse(_prepTimeController.text.trim()),
      );
      await _loadMerchantData();
    } catch (e) {
      setState(() => _statusMessage = e.toString());
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _claimExistingRestaurant(String id) async {
    setState(() => _isBusy = true);
    try {
      await widget.apiClient.registerOrClaimRestaurant(claimRestaurantId: id);
      await _loadMerchantData();
    } catch (e) {
      setState(() => _statusMessage = e.toString());
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _toggleStoreOpen(bool open) async {
    setState(() => _isBusy = true);
    try {
      final updated = await widget.apiClient.updateMerchantRestaurant(
        isOpen: open,
      );
      if (mounted) {
        setState(() {
          _restaurant = updated;
          _statusMessage = open
              ? 'Restaurant is now OPEN on GoDude Eats.'
              : 'Restaurant is now CLOSED for new orders.';
        });
      }
    } catch (e) {
      if (mounted) setState(() => _statusMessage = e.toString());
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _updateStoreStatus(String nextStatus) async {
    setState(() => _isBusy = true);
    try {
      final updated = await widget.apiClient.updateMerchantRestaurant(
        storeStatus: nextStatus,
        isOpen: nextStatus == 'OPEN',
      );
      if (mounted) {
        setState(() {
          _restaurant = updated;
          _statusMessage = 'Store status updated to $nextStatus.';
        });
      }
    } catch (e) {
      if (mounted) setState(() => _statusMessage = e.toString());
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _saveRestaurantSettings() async {
    setState(() => _isBusy = true);
    try {
      final updated = await widget.apiClient.updateMerchantRestaurant(
        contactPhone: _phoneController.text.trim(),
        deliveryRadiusKm: double.tryParse(_radiusController.text.trim()),
        minOrderLKR: int.tryParse(_minOrderController.text.trim()),
        prepTimeMins: int.tryParse(_prepTimeController.text.trim()),
        address: _addressController.text.trim(),
        city: _cityController.text.trim(),
        lat: _gpsLat,
        lng: _gpsLng,
      );
      if (mounted) {
        setState(() {
          _restaurant = updated;
          _syncSettingsControllers(updated);
          _statusMessage = 'Restaurant settings saved!';
        });
      }
    } catch (e) {
      if (mounted) setState(() => _statusMessage = e.toString());
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _advanceOrderStatus(
    String orderId,
    String nextStatus, {
    int? estimatedPrepTimeMins,
    String? rejectionReason,
  }) async {
    setState(() => _isBusy = true);
    try {
      final updated = await widget.apiClient.updateMerchantOrderStatus(
        orderId,
        nextStatus,
        estimatedPrepTimeMins: estimatedPrepTimeMins,
        rejectionReason: rejectionReason,
      );
      if (!mounted) return;
      setState(() {
        final idx = _orders.indexWhere((o) => o.id == orderId);
        if (idx >= 0) _orders[idx] = updated;
        _statusMessage = 'Order $orderId updated to $nextStatus';
      });
    } catch (e) {
      if (mounted) setState(() => _statusMessage = e.toString());
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _promptRejectOrder(String orderId) async {
    final reasonCtrl = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Reject Order $orderId'),
        content: TextField(
          controller: reasonCtrl,
          decoration: const InputDecoration(
            labelText: 'Rejection Reason (optional)',
            hintText: 'e.g. Ingredient out of stock',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Back'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Reject Order'),
          ),
        ],
      ),
    );
    final reason = reasonCtrl.text.trim();
    reasonCtrl.dispose();
    if (confirmed == true) {
      await _advanceOrderStatus(
        orderId,
        'Cancelled',
        rejectionReason: reason.isEmpty ? 'Restaurant declined order' : reason,
      );
    }
  }

  Future<void> _saveMenuItem() async {
    final name = _dishNameController.text.trim();
    final price = int.tryParse(_dishPriceController.text.trim()) ?? 0;
    final promoPrice = int.tryParse(_dishPromoPriceController.text.trim());
    if (name.length < 2 || price < 50) {
      setState(
        () => _statusMessage =
            'Enter dish name (min 2 letters) and valid LKR price (min LKR 50).',
      );
      return;
    }
    final category = _dishCategoryController.text.trim().length < 2
        ? 'Main Dishes'
        : _dishCategoryController.text.trim();
    final rawDesc = _dishDescController.text.trim();
    final description = rawDesc.length < 4
        ? (rawDesc.isEmpty
              ? 'Freshly cooked Sri Lankan dish'
              : '$rawDesc · Freshly prepared')
        : rawDesc;

    setState(() => _isBusy = true);
    try {
      if (_editingDishId != null) {
        final updated = await widget.apiClient.updateMerchantMenuItem(
          _editingDishId!,
          name: name,
          category: category,
          description: description,
          priceLKR: price,
          promoPriceLKR: promoPrice,
          clearPromoPrice: promoPrice == null || promoPrice <= 0,
        );
        if (!mounted) return;
        setState(() {
          final idx = _menuItems.indexWhere((i) => i['id'] == _editingDishId);
          if (idx >= 0) _menuItems[idx] = updated;
          _editingDishId = null;
          _showAddDish = false;
          _statusMessage = 'Updated "$name"!';
        });
      } else {
        final item = await widget.apiClient.createMerchantMenuItem(
          name: name,
          category: category,
          description: description,
          priceLKR: price,
          promoPriceLKR: promoPrice,
        );
        if (!mounted) return;
        setState(() {
          _menuItems.insert(0, item);
          _showAddDish = false;
          _statusMessage = 'Added "$name" to live menu!';
        });
      }
      _dishNameController.clear();
      _dishDescController.clear();
      _dishPromoPriceController.clear();
    } catch (e) {
      if (mounted) setState(() => _statusMessage = e.toString());
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _deleteMenuItem(String id) async {
    setState(() => _isBusy = true);
    try {
      await widget.apiClient.deleteMerchantMenuItem(id);
      if (!mounted) return;
      setState(() {
        _menuItems.removeWhere((item) => item['id'] == id);
        _statusMessage = 'Menu item removed.';
      });
    } catch (e) {
      if (mounted) setState(() => _statusMessage = e.toString());
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _promptAddAddon(String itemId, String itemName) async {
    final labelCtrl = TextEditingController();
    final priceCtrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Add-on for $itemName'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: labelCtrl,
              decoration: const InputDecoration(labelText: 'Add-on Label'),
            ),
            TextField(
              controller: priceCtrl,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Price (LKR)'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Add'),
          ),
        ],
      ),
    );
    final label = labelCtrl.text.trim();
    final price = int.tryParse(priceCtrl.text.trim()) ?? -1;
    labelCtrl.dispose();
    priceCtrl.dispose();
    if (ok == true && label.isNotEmpty && price >= 0) {
      try {
        await widget.apiClient.addMerchantAddon(
          itemId: itemId,
          label: label,
          priceLKR: price,
        );
        await _loadMerchantData();
        setState(() => _statusMessage = 'Add-on "$label" added.');
      } catch (e) {
        setState(() => _statusMessage = e.toString());
      }
    }
  }

  Future<void> _toggleDishAvailability(String id, bool next) async {
    try {
      await widget.apiClient.toggleMenuItemAvailability(id, next);
      if (!mounted) return;
      setState(() {
        for (final item in _menuItems) {
          if (item['id'] == id) item['isAvailable'] = next;
        }
      });
    } catch (e) {
      if (mounted) setState(() => _statusMessage = e.toString());
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const SingleChildScrollView(
        padding: EdgeInsets.all(16),
        child: CardListSkeleton(count: 5),
      );
    }

    return SingleChildScrollView(
      padding: const EdgeInsets.only(bottom: 110),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          GlassHeroHeader(
            glowColor: AppTheme.foodGreenLight,
            gradientColors: const [
              Color(0xFF052915),
              Color(0xFF0E3A1F),
              Color(0xFF14532D),
            ],
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    if (widget.onBack != null)
                      IconButton(
                        icon: const Icon(Icons.arrow_back, color: Colors.white),
                        onPressed: widget.onBack,
                      )
                    else
                      const Icon(
                        Icons.storefront,
                        color: AppTheme.foodYellow,
                        size: 24,
                      ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _restaurant?.name ?? 'Restaurant Partner Hub',
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 16,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                          Text(
                            _restaurant != null
                                ? '${_restaurant!.city} · Est. ${_restaurant!.deliveryTimeMins} mins'
                                : 'Register or claim your restaurant',
                            style: const TextStyle(
                              color: AppTheme.foodYellow,
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (_restaurant != null)
                      Switch(
                        value: _restaurant!.isOpen,
                        activeThumbColor: AppTheme.foodYellow,
                        onChanged: _isBusy ? null : _toggleStoreOpen,
                      ),
                  ],
                ),
                if (_restaurant != null) ...[
                  if (widget.showInternalTabBar) ...[
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.all(4),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.25),
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: _subTabBtn(
                              'orders',
                              'Orders (${_orders.length})',
                            ),
                          ),
                          Expanded(
                            child: _subTabBtn(
                              'menu',
                              'Menu (${_menuItems.length})',
                            ),
                          ),
                          Expanded(child: _subTabBtn('earnings', 'Earnings')),
                          Expanded(child: _subTabBtn('settings', 'Store')),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.25),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: _restaurant!.isOpen
                            ? const Color(0xFF4ADE80).withValues(alpha: 0.45)
                            : const Color(0xFFF87171).withValues(alpha: 0.45),
                      ),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Icon(
                                    _restaurant!.isOpen
                                        ? Icons.check_circle_rounded
                                        : Icons.pause_circle_filled_rounded,
                                    size: 15,
                                    color: _restaurant!.isOpen
                                        ? const Color(0xFF4ADE80)
                                        : const Color(0xFFF87171),
                                  ),
                                  const SizedBox(width: 6),
                                  Expanded(
                                    child: Text(
                                      _restaurant!.isOpen
                                          ? 'STORE OPEN · Accepting Orders'
                                          : 'STORE CLOSED · Menu View Only',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        color: _restaurant!.isOpen
                                            ? const Color(0xFF86EFAC)
                                            : const Color(0xFFFCA5A5),
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w900,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 2),
                              Text(
                                _restaurant!.isOpen
                                    ? 'Customers can browse your menu and place new orders.'
                                    : 'Restaurant stays visible as Closed in Customer App; ongoing orders continue.',
                                style: const TextStyle(
                                  color: Colors.white70,
                                  fontSize: 9.5,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        ElevatedButton(
                          onPressed: _isBusy
                              ? null
                              : () => _toggleStoreOpen(!_restaurant!.isOpen),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: _restaurant!.isOpen
                                ? const Color(0xFFDC2626)
                                : AppTheme.foodGreen,
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 8,
                            ),
                            minimumSize: Size.zero,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10),
                            ),
                          ),
                          child: Text(
                            _restaurant!.isOpen ? 'Set Closed' : 'Set Open',
                            style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: _restaurant!.approvalStatus == 'approved'
                              ? const Color(0xFF166534)
                              : (_restaurant!.approvalStatus == 'rejected' ||
                                    _restaurant!.approvalStatus == 'suspended')
                              ? const Color(0xFFDC2626)
                              : const Color(0xFFB45309),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          'Approval: ${_restaurant!.approvalStatus.toUpperCase()}',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 10,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                      Row(
                        children: ['OPEN', 'CLOSED', 'TEMPORARILY_UNAVAILABLE']
                            .map((st) {
                              final active = _restaurant!.storeStatus == st;
                              final isApproved =
                                  _restaurant!.approvalStatus == 'approved';
                              final blocked = st == 'OPEN' && !isApproved;
                              final label = st == 'TEMPORARILY_UNAVAILABLE'
                                  ? 'Paused'
                                  : st;
                              return Padding(
                                padding: const EdgeInsets.only(left: 4),
                                child: InkWell(
                                  onTap: _isBusy
                                      ? null
                                      : blocked
                                      ? () => setState(() {
                                          _statusMessage =
                                              'Store cannot open while approval status is ${_restaurant!.approvalStatus.toUpperCase()}.';
                                        })
                                      : () => _updateStoreStatus(st),
                                  child: Opacity(
                                    opacity: blocked ? 0.45 : 1.0,
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 3,
                                      ),
                                      decoration: BoxDecoration(
                                        color: active
                                            ? AppTheme.foodYellow
                                            : Colors.white12,
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                      child: Text(
                                        label,
                                        style: TextStyle(
                                          fontSize: 9,
                                          fontWeight: FontWeight.bold,
                                          color: active
                                              ? AppTheme.slate950
                                              : Colors.white70,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              );
                            })
                            .toList(),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_restaurant != null &&
                    _restaurant!.approvalStatus != 'approved') ...[
                  Builder(
                    builder: (ctx) {
                      final dark = AppTheme.isDark(ctx);
                      final isBad =
                          _restaurant!.approvalStatus == 'rejected' ||
                          _restaurant!.approvalStatus == 'suspended';
                      return Container(
                        margin: const EdgeInsets.only(bottom: 12),
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: dark
                              ? (isBad
                                    ? Colors.red.withValues(alpha: 0.16)
                                    : AppTheme.savingsOrange.withValues(
                                        alpha: 0.16,
                                      ))
                              : (isBad
                                    ? const Color(0xFFFEF2F2)
                                    : const Color(0xFFFFFBEB)),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: isBad
                                ? const Color(0xFFFCA5A5)
                                : const Color(0xFFFDE68A),
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _restaurant!.approvalStatus == 'rejected'
                                  ? 'Application Rejected by Admin'
                                  : _restaurant!.approvalStatus == 'suspended'
                                  ? 'Restaurant Account Suspended'
                                  : 'Awaiting Admin Approval',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w900,
                                color: dark
                                    ? (isBad
                                          ? const Color(0xFFFCA5A5)
                                          : AppTheme.foodYellow)
                                    : (isBad
                                          ? const Color(0xFF991B1B)
                                          : const Color(0xFF92400E)),
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              _restaurant!.rejectionReason?.trim().isNotEmpty ==
                                      true
                                  ? 'Admin note: ${_restaurant!.rejectionReason}'
                                  : 'Store opening is locked until approved by GoDude Admin. Updates apply automatically in real time.',
                              style: TextStyle(
                                fontSize: 11.5,
                                color: dark
                                    ? AppTheme.secondaryText(ctx)
                                    : (isBad
                                          ? const Color(0xFF7F1D1D)
                                          : const Color(0xFF78350F)),
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ],
                if (_statusMessage != null)
                  Container(
                    margin: const EdgeInsets.only(bottom: 12),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: AppTheme.isDark(context)
                          ? AppTheme.foodGreen.withValues(alpha: 0.16)
                          : AppTheme.brandSoftMint,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: AppTheme.foodGreen.withValues(alpha: 0.4),
                      ),
                    ),
                    child: Text(
                      _statusMessage!,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        color: AppTheme.isDark(context)
                            ? const Color(0xFF86EFAC)
                            : const Color(0xFF166534),
                      ),
                    ),
                  ),
                if (_restaurant == null) ...[
                  _buildOnboardingSection(),
                ] else if (_subTab == 'orders') ...[
                  _buildOrdersSection(),
                ] else if (_subTab == 'menu') ...[
                  _buildMenuSection(),
                ] else if (_subTab == 'earnings') ...[
                  _buildEarningsSection(),
                ] else ...[
                  _buildSettingsSection(),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _subTabBtn(String id, String label) {
    final sel = _subTab == id;
    return InkWell(
      onTap: () => setState(() => _subTab = id),
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 8),
        decoration: BoxDecoration(
          color: sel ? AppTheme.foodGreen : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
        ),
        alignment: Alignment.center,
        child: Text(
          label,
          style: TextStyle(
            color: sel ? Colors.white : Colors.white70,
            fontSize: 12,
            fontWeight: FontWeight.bold,
          ),
        ),
      ),
    );
  }

  Widget _buildOnboardingSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: AppTheme.cardSurface(context),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: AppTheme.subtleBorder(context)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Register New Restaurant',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w900),
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: _detectingGps ? null : _detectGpsForRestaurant,
                icon: _detectingGps
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.my_location, size: 16),
                label: Text(
                  _gpsLat != null
                      ? 'GPS Locked (${_gpsLat!.toStringAsFixed(4)}, ${_gpsLng!.toStringAsFixed(4)})'
                      : 'Use Current GPS Location',
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _nameController,
                decoration: const InputDecoration(
                  labelText: 'Restaurant Name',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _cityController,
                decoration: const InputDecoration(
                  labelText: 'City (auto-detected via GPS)',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _addressController,
                decoration: const InputDecoration(
                  labelText: 'Street Address',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _phoneController,
                keyboardType: TextInputType.phone,
                decoration: const InputDecoration(
                  labelText: 'Contact Phone',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _radiusController,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Delivery Radius (km)',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: _minOrderController,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Min Order (LKR)',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _taglineController,
                decoration: const InputDecoration(
                  labelText: 'Tagline (optional)',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 12),
              ElevatedButton(
                onPressed: _isBusy ? null : _registerNewRestaurant,
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.foodGreen,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 12),
                ),
                child: const Text('Create Restaurant Profile'),
              ),
            ],
          ),
        ),
        if (_claimable.isNotEmpty) ...[
          const SizedBox(height: 18),
          const Text(
            'Or Link an Unassigned Partner Restaurant',
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w900),
          ),
          const SizedBox(height: 8),
          ..._claimable.map(
            (r) => Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppTheme.cardSurface(context),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: AppTheme.subtleBorder(context)),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          r['name'] as String,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.bold,
                            color: AppTheme.primaryText(context),
                          ),
                        ),
                        Text(
                          '${r['city']} · ${r['address']}',
                          style: TextStyle(
                            fontSize: 11,
                            color: AppTheme.mutedText(context),
                          ),
                        ),
                      ],
                    ),
                  ),
                  ElevatedButton(
                    onPressed: _isBusy
                        ? null
                        : () => _claimExistingRestaurant(r['id'] as String),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppTheme.darkNavy,
                      foregroundColor: Colors.white,
                    ),
                    child: const Text('Manage'),
                  ),
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildOrdersSection() {
    final filteredOrders = _orderFilter == 'all'
        ? _orders
        : _orders.where((o) => o.status == _orderFilter).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Expanded(
              child: Text(
                'Incoming Eats Orders',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w900),
              ),
            ),
            TextButton.icon(
              onPressed: _refreshOrders,
              icon: const Icon(Icons.refresh, size: 16),
              label: const Text('Refresh'),
            ),
          ],
        ),
        SizedBox(
          height: 32,
          child: ListView(
            scrollDirection: Axis.horizontal,
            children:
                [
                  ('all', 'All'),
                  ('Confirmed', 'New'),
                  ('Preparing', 'Preparing'),
                  ('Ready for Pickup', 'Ready'),
                  ('Cancelled', 'Cancelled'),
                ].map((entry) {
                  final active = _orderFilter == entry.$1;
                  return Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ChoiceChip(
                      label: Text(
                        entry.$2,
                        style: const TextStyle(fontSize: 11),
                      ),
                      selected: active,
                      onSelected: (_) =>
                          setState(() => _orderFilter = entry.$1),
                    ),
                  );
                }).toList(),
          ),
        ),
        const SizedBox(height: 10),
        if (filteredOrders.isEmpty)
          Container(
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              color: AppTheme.cardSurface(context),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: AppTheme.subtleBorder(context)),
            ),
            child: Text(
              'No food orders in this status. New customer orders appear here in real time.',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12,
                color: AppTheme.mutedText(context),
              ),
            ),
          )
        else
          ...filteredOrders.map((o) {
            return Container(
              margin: const EdgeInsets.only(bottom: 12),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: AppTheme.cardSurface(context),
                borderRadius: BorderRadius.circular(18),
                border: Border.all(
                  color: o.status == 'Confirmed'
                      ? AppTheme.foodGreen
                      : AppTheme.subtleBorder(context),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        o.id,
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w900,
                          color: AppTheme.primaryBlue,
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: AppTheme.isDark(context)
                              ? AppTheme.foodGreen.withValues(alpha: 0.20)
                              : const Color(0xFFDCFCE7),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          o.status,
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.bold,
                            color: AppTheme.isDark(context)
                                ? const Color(0xFF86EFAC)
                                : const Color(0xFF166534),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    o.subtitle,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.bold,
                      color: AppTheme.primaryText(context),
                    ),
                  ),
                  Text(
                    'Deliver to: ${o.destinationAddress}',
                    style: TextStyle(
                      fontSize: 11,
                      color: AppTheme.secondaryText(context),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Total: LKR ${formatLKR(o.totalPaidLKR)} · ${o.paymentMethod}',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      color: AppTheme.primaryText(context),
                    ),
                  ),
                  if (o.driverOrRider != null) ...[
                    const SizedBox(height: 6),
                    Text(
                      'Assigned Driver: ${o.driverOrRider!.name} (${o.driverOrRider!.vehicleName} · ${o.driverOrRider!.plateNumber})',
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                        color: AppTheme.primaryBlue,
                      ),
                    ),
                  ],
                  const SizedBox(height: 10),
                  if (o.status == 'Confirmed') ...[
                    Row(
                      children: [
                        const Text(
                          'Prep mins:',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(width: 6),
                        for (final mins in [10, 15, 20, 30])
                          Padding(
                            padding: const EdgeInsets.only(right: 4),
                            child: ChoiceChip(
                              label: Text(
                                '$mins',
                                style: const TextStyle(fontSize: 10),
                              ),
                              selected: _selectedPrepMins == mins,
                              onSelected: (_) =>
                                  setState(() => _selectedPrepMins = mins),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          flex: 2,
                          child: ElevatedButton(
                            onPressed: _isBusy
                                ? null
                                : () => _advanceOrderStatus(
                                    o.id,
                                    'Preparing',
                                    estimatedPrepTimeMins: _selectedPrepMins,
                                  ),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: AppTheme.foodGreen,
                              foregroundColor: Colors.white,
                            ),
                            child: Text('Accept (${_selectedPrepMins}m prep)'),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: OutlinedButton(
                            onPressed: _isBusy
                                ? null
                                : () => _promptRejectOrder(o.id),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: Colors.red,
                              side: const BorderSide(color: Colors.red),
                            ),
                            child: const Text('Reject'),
                          ),
                        ),
                      ],
                    ),
                  ] else if (o.status == 'Preparing')
                    Row(
                      children: [
                        Expanded(
                          flex: 2,
                          child: ElevatedButton(
                            onPressed: _isBusy
                                ? null
                                : () => _advanceOrderStatus(
                                    o.id,
                                    'Ready for Pickup',
                                  ),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: AppTheme.primaryBlue,
                              foregroundColor: Colors.white,
                            ),
                            child: const Text('Mark Ready for Pickup'),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: OutlinedButton(
                            onPressed: _isBusy
                                ? null
                                : () => _promptRejectOrder(o.id),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: Colors.red,
                              side: const BorderSide(color: Colors.red),
                            ),
                            child: const Text('Cancel'),
                          ),
                        ),
                      ],
                    )
                  else if (o.status == 'Ready for Pickup' ||
                      o.status == 'Rider Assigned' ||
                      o.status == 'Arrived' ||
                      o.status == 'On the Way')
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: AppTheme.isDark(context)
                            ? AppTheme.primaryBlue.withValues(alpha: 0.18)
                            : AppTheme.brandSoftMint,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        o.driverOrRider != null
                            ? 'Rider ${o.driverOrRider!.name} (${o.status}) handles pickup & delivery completion.'
                            : 'Searching nearby rider for pickup (${o.status})...',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: AppTheme.isDark(context)
                              ? AppTheme.skyBlue
                              : AppTheme.primaryBlue,
                        ),
                      ),
                    ),
                ],
              ),
            );
          }),
      ],
    );
  }

  Widget _buildMenuSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text(
              'Menu Items',
              style: TextStyle(fontSize: 14, fontWeight: FontWeight.w900),
            ),
            ElevatedButton.icon(
              onPressed: () {
                setState(() {
                  if (_showAddDish) {
                    _showAddDish = false;
                    _editingDishId = null;
                  } else {
                    _editingDishId = null;
                    _dishNameController.clear();
                    _dishCategoryController.clear();
                    _dishDescController.clear();
                    _dishPriceController.clear();
                    _dishPromoPriceController.clear();
                    _showAddDish = true;
                  }
                });
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.foodGreen,
                foregroundColor: Colors.white,
              ),
              icon: Icon(_showAddDish ? Icons.close : Icons.add, size: 16),
              label: Text(_showAddDish ? 'Cancel' : 'Add Dish'),
            ),
          ],
        ),
        if (_showAddDish) ...[
          const SizedBox(height: 10),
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
                TextField(
                  controller: _dishNameController,
                  decoration: const InputDecoration(
                    labelText: 'Dish Name',
                    isDense: true,
                  ),
                ),
                TextField(
                  controller: _dishCategoryController,
                  decoration: const InputDecoration(
                    labelText: 'Category',
                    isDense: true,
                  ),
                ),
                TextField(
                  controller: _dishDescController,
                  decoration: const InputDecoration(
                    labelText: 'Description',
                    isDense: true,
                  ),
                ),
                TextField(
                  controller: _dishPriceController,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Price (LKR)',
                    isDense: true,
                  ),
                ),
                TextField(
                  controller: _dishPromoPriceController,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Promo Price (LKR, optional)',
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 10),
                ElevatedButton(
                  onPressed: _isBusy ? null : _saveMenuItem,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.darkNavy,
                    foregroundColor: Colors.white,
                  ),
                  child: Text(
                    _editingDishId != null
                        ? 'Update Dish'
                        : 'Save Dish to Menu',
                  ),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 10),
        ..._menuItems.map((item) {
          final isAvail = item['isAvailable'] as bool? ?? true;
          final promo = (item['promoPriceLKR'] as num?)?.toInt();
          return Container(
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: AppTheme.cardSurface(context),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: AppTheme.subtleBorder(context)),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        item['name'] as String,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.bold,
                          color: AppTheme.primaryText(context),
                        ),
                      ),
                      Text(
                        '${item['category']} · LKR ${formatLKR((item['priceLKR'] as num?) ?? 0)}${promo != null ? " (Promo LKR ${formatLKR(promo)})" : ""}',
                        style: TextStyle(
                          fontSize: 11,
                          color: AppTheme.secondaryText(context),
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Add Add-on',
                  icon: const Icon(Icons.playlist_add, size: 18),
                  onPressed: () => _promptAddAddon(
                    item['id'] as String,
                    item['name'] as String,
                  ),
                ),
                IconButton(
                  tooltip: 'Edit Dish',
                  icon: const Icon(Icons.edit_outlined, size: 18),
                  onPressed: () {
                    setState(() {
                      _editingDishId = item['id'] as String;
                      _dishNameController.text = item['name'] as String? ?? '';
                      _dishCategoryController.text =
                          item['category'] as String? ?? '';
                      _dishDescController.text =
                          item['description'] as String? ?? '';
                      _dishPriceController.text = '${item['priceLKR'] ?? ''}';
                      _dishPromoPriceController.text = promo != null
                          ? '$promo'
                          : '';
                      _showAddDish = true;
                    });
                  },
                ),
                IconButton(
                  tooltip: 'Delete Dish',
                  icon: const Icon(
                    Icons.delete_outline,
                    size: 18,
                    color: Colors.red,
                  ),
                  onPressed: _isBusy
                      ? null
                      : () => _deleteMenuItem(item['id'] as String),
                ),
                Switch(
                  value: isAvail,
                  activeThumbColor: AppTheme.foodGreen,
                  onChanged: (val) =>
                      _toggleDishAvailability(item['id'] as String, val),
                ),
              ],
            ),
          );
        }),
      ],
    );
  }

  Widget _buildSettingsSection() {
    final rest = _restaurant!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 1. Restaurant Identity & Business Overview Card
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: AppTheme.cardSurface(context),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: AppTheme.subtleBorder(context)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: AppTheme.foodGreen.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Icon(
                      Icons.storefront_rounded,
                      color: AppTheme.foodGreen,
                      size: 24,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          rest.name,
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w900,
                            color: AppTheme.primaryText(context),
                          ),
                        ),
                        Text(
                          'Store ID: ${rest.id} · ${rest.city}',
                          style: TextStyle(
                            fontSize: 11,
                            color: AppTheme.secondaryText(context),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFEF3C7),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      '${rest.rating.toStringAsFixed(1)} ★ (${rest.reviewCount})',
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w900,
                        color: Color(0xFF92400E),
                      ),
                    ),
                  ),
                ],
              ),
              if (rest.tagline.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(
                  rest.tagline,
                  style: TextStyle(
                    fontSize: 11.5,
                    color: AppTheme.secondaryText(context),
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 12),

        // 2. Verification & Compliance Documents Card
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: AppTheme.cardSurface(context),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: AppTheme.subtleBorder(context)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Business Verification & Compliance Documents',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w900,
                  color: AppTheme.primaryText(context),
                ),
              ),
              const SizedBox(height: 10),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    'Merchant & Food Hygiene Verification',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: rest.approvalStatus == 'approved'
                          ? const Color(0xFFDCFCE7)
                          : const Color(0xFFFEF3C7),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      rest.approvalStatus.toUpperCase(),
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w900,
                        color: rest.approvalStatus == 'approved'
                            ? const Color(0xFF166534)
                            : const Color(0xFF92400E),
                      ),
                    ),
                  ),
                ],
              ),
              const Divider(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    'Live Store Availability',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: rest.isOpen
                          ? const Color(0xFFDCFCE7)
                          : const Color(0xFFFEE2E2),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      rest.isOpen ? 'OPEN' : 'CLOSED',
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w900,
                        color: rest.isOpen
                            ? const Color(0xFF166534)
                            : const Color(0xFF991B1B),
                      ),
                    ),
                  ),
                ],
              ),
              const Divider(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    'Verified Kitchen GPS Pin',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                  ),
                  Text(
                    _gpsLat != null && _gpsLng != null
                        ? '${_gpsLat!.toStringAsFixed(4)}, ${_gpsLng!.toStringAsFixed(4)}'
                        : '${rest.lat?.toStringAsFixed(4) ?? "-"}, ${rest.lng?.toStringAsFixed(4) ?? "-"}',
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                      color: AppTheme.foodGreen,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // 3. Location, Business Contact & Delivery Settings Card
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: AppTheme.cardSurface(context),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: AppTheme.subtleBorder(context)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Business Details, Coverage & Delivery Settings',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w900,
                  color: AppTheme.primaryText(context),
                ),
              ),
              const SizedBox(height: 10),
              OutlinedButton.icon(
                onPressed: _detectingGps ? null : _detectGpsForRestaurant,
                icon: const Icon(Icons.my_location, size: 16),
                label: Text(
                  _gpsLat != null
                      ? 'Update GPS (${_gpsLat!.toStringAsFixed(4)}, ${_gpsLng!.toStringAsFixed(4)})'
                      : 'Detect Current GPS Coordinates',
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _addressController,
                decoration: const InputDecoration(
                  labelText: 'Street Address',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _cityController,
                decoration: const InputDecoration(
                  labelText: 'City',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _phoneController,
                keyboardType: TextInputType.phone,
                decoration: const InputDecoration(
                  labelText: 'Business Contact Phone',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _radiusController,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Delivery Radius (km)',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: _minOrderController,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Min Order (LKR)',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _prepTimeController,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Default Prep Time (mins)',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 12),
              ElevatedButton(
                onPressed: _isBusy ? null : _saveRestaurantSettings,
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.foodGreen,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 12),
                ),
                child: const Text('Save Restaurant Profile & Settings'),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildEarningsSection() {
    final weekly = _earningsData?['weeklyEarnings'] is Map
        ? Map<String, dynamic>.from(_earningsData!['weeklyEarnings'] as Map)
        : const <String, dynamic>{};
    final weekLabel = weekly['weekLabel'] as String? ?? 'This Week';
    final totalNetLKR = (weekly['totalLKR'] as num?)?.toInt() ?? 0;
    final grossSalesLKR = (weekly['grossSalesLKR'] as num?)?.toInt() ?? 0;
    final commissionLKR = (weekly['commissionLKR'] as num?)?.toInt() ?? 0;
    final ordersCount = (weekly['ordersCount'] as num?)?.toInt() ?? 0;
    final todayOrdersCount = (weekly['todayOrdersCount'] as num?)?.toInt() ?? 0;
    final todayEarningsLKR = (weekly['todayEarningsLKR'] as num?)?.toInt() ?? 0;
    final allTimeOrders = (weekly['totalOrdersAllTime'] as num?)?.toInt() ?? 0;
    final commissionPct =
        (_earningsData?['commissionPct'] as num?)?.toDouble() ?? 15.0;
    final dailyBars =
        (_earningsData?['weeklyEarnings'] is Map
                ? ((_earningsData!['weeklyEarnings'] as Map)['dailyBars']
                          as List<dynamic>? ??
                      const [])
                : const [])
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();
    final breakdown =
        (_earningsData?['orderBreakdown'] as List<dynamic>? ?? const [])
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();

    final maxBarAmount = dailyBars.fold<int>(
      1,
      (m, b) => ((b['amountLKR'] as num?)?.toInt() ?? 0) > m
          ? ((b['amountLKR'] as num?)?.toInt() ?? 0)
          : m,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GlassCard(
          padding: const EdgeInsets.all(16),
          borderRadius: 22,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Restaurant Earnings',
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w900,
                            color: AppTheme.primaryText(context),
                          ),
                        ),
                        Text(
                          weekLabel,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: AppTheme.secondaryText(context),
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: _loadingEarnings
                        ? null
                        : _refreshMerchantEarnings,
                    icon: _loadingEarnings
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.refresh_rounded),
                    tooltip: 'Refresh Earnings',
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                'LKR ${formatLKR(totalNetLKR)}.00',
                style: const TextStyle(
                  fontSize: 28,
                  fontWeight: FontWeight.w900,
                  color: AppTheme.foodGreen,
                ),
              ),
              Text(
                'Net weekly payout after ${commissionPct.toStringAsFixed(0)}% platform fee',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: AppTheme.mutedText(context),
                ),
              ),
              if (dailyBars.isNotEmpty) ...[
                const SizedBox(height: 14),
                SizedBox(
                  height: 76,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: dailyBars.map((bar) {
                      final amt = (bar['amountLKR'] as num?)?.toInt() ?? 0;
                      final ratio = (amt / maxBarAmount).clamp(0.08, 1.0);
                      return Expanded(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            Expanded(
                              child: Align(
                                alignment: Alignment.bottomCenter,
                                child: FractionallySizedBox(
                                  heightFactor: amt > 0 ? ratio : 0.08,
                                  child: Container(
                                    width: 16,
                                    decoration: BoxDecoration(
                                      color: amt > 0
                                          ? AppTheme.foodGreen
                                          : AppTheme.subtleBorder(context),
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              bar['label'] as String? ?? '',
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w800,
                                color: AppTheme.secondaryText(context),
                              ),
                            ),
                          ],
                        ),
                      );
                    }).toList(),
                  ),
                ),
              ],
              const Divider(height: 22),
              _earnStatRow('Today Orders', '$todayOrdersCount orders'),
              const SizedBox(height: 6),
              _earnStatRow(
                'Today Net Earnings',
                'LKR ${formatLKR(todayEarningsLKR)}',
              ),
              const SizedBox(height: 6),
              _earnStatRow('Weekly Completed Orders', '$ordersCount orders'),
              const SizedBox(height: 6),
              _earnStatRow(
                'Gross Food Sales',
                'LKR ${formatLKR(grossSalesLKR)}',
              ),
              const SizedBox(height: 6),
              _earnStatRow(
                'Platform Commission',
                'LKR ${formatLKR(commissionLKR)}',
              ),
              const SizedBox(height: 6),
              _earnStatRow('All-Time Delivered Orders', '$allTimeOrders'),
            ],
          ),
        ),
        const SizedBox(height: 12),
        GlassCard(
          padding: const EdgeInsets.all(16),
          borderRadius: 22,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Completed Order Settlements (${breakdown.length})',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w900,
                  color: AppTheme.primaryText(context),
                ),
              ),
              const SizedBox(height: 10),
              if (breakdown.isEmpty)
                Text(
                  'No completed food deliveries recorded yet.',
                  style: TextStyle(
                    fontSize: 12,
                    color: AppTheme.secondaryText(context),
                  ),
                )
              else
                ...breakdown.take(15).map((item) {
                  final net = (item['netEarningsLKR'] as num?)?.toInt() ?? 0;
                  final gross = (item['grossFoodLKR'] as num?)?.toInt() ?? 0;
                  final fee = (item['commissionLKR'] as num?)?.toInt() ?? 0;
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '${item['id']} · ${item['title'] ?? 'Food Order'}',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w800,
                                  color: AppTheme.primaryText(context),
                                ),
                              ),
                              Text(
                                'Gross LKR ${formatLKR(gross)} · Fee LKR ${formatLKR(fee)} · ${item['paymentMethod'] ?? 'Cash'}',
                                style: TextStyle(
                                  fontSize: 10.5,
                                  color: AppTheme.secondaryText(context),
                                ),
                              ),
                            ],
                          ),
                        ),
                        Text(
                          '+LKR ${formatLKR(net)}',
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w900,
                            color: AppTheme.foodGreen,
                          ),
                        ),
                      ],
                    ),
                  );
                }),
            ],
          ),
        ),
      ],
    );
  }

  Widget _earnStatRow(String label, String value) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Expanded(
          child: Text(
            label,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12,
              color: AppTheme.secondaryText(context),
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        const SizedBox(width: 8),
        Text(
          value,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w900,
            color: AppTheme.primaryText(context),
          ),
        ),
      ],
    );
  }
}
