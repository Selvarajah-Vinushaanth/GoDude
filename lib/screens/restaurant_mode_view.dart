import 'dart:async';
import 'package:flutter/material.dart';
import '../services/api_client.dart';
import '../theme/app_theme.dart';
import '../types/godude.dart';
import '../utils/calculations.dart';

class RestaurantModeView extends StatefulWidget {
  final ApiClient apiClient;
  final List<ActivityBooking> liveIncomingOrders;
  final VoidCallback? onBack;

  const RestaurantModeView({
    super.key,
    required this.apiClient,
    this.liveIncomingOrders = const [],
    this.onBack,
  });

  @override
  State<RestaurantModeView> createState() => _RestaurantModeViewState();
}

class _RestaurantModeViewState extends State<RestaurantModeView> {
  bool _loading = true;
  bool _isBusy = false;
  String _subTab = 'orders'; // 'orders' | 'menu'
  String? _statusMessage;

  Restaurant? _restaurant;
  List<Map<String, dynamic>> _claimable = [];
  List<ActivityBooking> _orders = [];
  List<Map<String, dynamic>> _menuItems = [];
  Timer? _pollTimer;

  // Registration form
  final TextEditingController _nameController = TextEditingController();
  final TextEditingController _cityController = TextEditingController();
  final TextEditingController _addressController = TextEditingController();
  final TextEditingController _taglineController = TextEditingController();

  // New dish form
  bool _showAddDish = false;
  final TextEditingController _dishNameController = TextEditingController();
  final TextEditingController _dishCategoryController = TextEditingController();
  final TextEditingController _dishDescController = TextEditingController();
  final TextEditingController _dishPriceController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _loadMerchantData();
    _pollTimer = Timer.periodic(const Duration(seconds: 8), (_) {
      if (_restaurant != null && mounted) _refreshOrders();
    });
  }

  @override
  void didUpdateWidget(covariant RestaurantModeView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.liveIncomingOrders.length != oldWidget.liveIncomingOrders.length &&
        _restaurant != null) {
      _refreshOrders();
    }
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    _nameController.dispose();
    _cityController.dispose();
    _addressController.dispose();
    _taglineController.dispose();
    _dishNameController.dispose();
    _dishCategoryController.dispose();
    _dishDescController.dispose();
    _dishPriceController.dispose();
    super.dispose();
  }

  Future<void> _loadMerchantData() async {
    setState(() => _loading = true);
    try {
      final res = await widget.apiClient.fetchMerchantRestaurant();
      if (res['restaurant'] != null) {
        final rest = Restaurant.fromJson(
            Map<String, dynamic>.from(res['restaurant'] as Map));
        final results = await Future.wait([
          widget.apiClient.fetchMerchantOrders(),
          widget.apiClient.fetchMerchantMenu(),
        ]);
        if (!mounted) return;
        setState(() {
          _restaurant = rest;
          _orders = results[0] as List<ActivityBooking>;
          _menuItems = results[1] as List<Map<String, dynamic>>;
          _loading = false;
        });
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
      setState(() => _statusMessage =
          'Enter restaurant name and address (at least 2 characters).');
      return;
    }
    setState(() => _isBusy = true);
    try {
      await widget.apiClient.registerOrClaimRestaurant(
        name: name,
        city: city,
        address: address,
        tagline: tagline,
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
      final updated =
          await widget.apiClient.updateMerchantRestaurant(isOpen: open);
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

  Future<void> _advanceOrderStatus(String orderId, String nextStatus) async {
    setState(() => _isBusy = true);
    try {
      final updated =
          await widget.apiClient.updateMerchantOrderStatus(orderId, nextStatus);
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

  Future<void> _addMenuItem() async {
    final name = _dishNameController.text.trim();
    final price = int.tryParse(_dishPriceController.text.trim()) ?? 0;
    if (name.length < 2 || price < 50) {
      setState(() => _statusMessage =
          'Enter dish name (min 2 letters) and valid LKR price (min LKR 50).');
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
      final item = await widget.apiClient.createMerchantMenuItem(
        name: name,
        category: category,
        description: description,
        priceLKR: price,
      );
      if (!mounted) return;
      setState(() {
        _menuItems.insert(0, item);
        _showAddDish = false;
        _dishNameController.clear();
        _dishDescController.clear();
        _statusMessage = 'Added "$name" to live menu!';
      });
    } catch (e) {
      if (mounted) setState(() => _statusMessage = e.toString());
    } finally {
      if (mounted) setState(() => _isBusy = false);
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
      return const Center(
        child: CircularProgressIndicator(color: AppTheme.foodGreen),
      );
    }

    return SingleChildScrollView(
      padding: const EdgeInsets.only(bottom: 110),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 18),
            decoration: const BoxDecoration(
              color: Color(0xFF0E3A1F),
              borderRadius: BorderRadius.vertical(bottom: Radius.circular(26)),
            ),
            child: SafeArea(
              bottom: false,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      if (widget.onBack != null)
                        IconButton(
                          icon: const Icon(Icons.arrow_back,
                              color: Colors.white),
                          onPressed: widget.onBack,
                        )
                      else
                        const Icon(Icons.storefront,
                            color: AppTheme.foodYellow, size: 24),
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
                                'orders', 'Orders (${_orders.length})'),
                          ),
                          Expanded(
                            child: _subTabBtn(
                                'menu', 'Menu (${_menuItems.length})'),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_statusMessage != null)
                  Container(
                    margin: const EdgeInsets.only(bottom: 12),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF0FDF4),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                          color: AppTheme.foodGreen.withValues(alpha: 0.4)),
                    ),
                    child: Text(
                      _statusMessage!,
                      style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          color: Color(0xFF166534)),
                    ),
                  ),
                if (_restaurant == null) ...[
                  _buildOnboardingSection(),
                ] else if (_subTab == 'orders') ...[
                  _buildOrdersSection(),
                ] else ...[
                  _buildMenuSection(),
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
            color: Colors.white,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: AppTheme.slate200),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Register New Restaurant',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w900),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _nameController,
                decoration: const InputDecoration(
                    labelText: 'Restaurant Name',
                    border: OutlineInputBorder(),
                    isDense: true),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _cityController,
                decoration: const InputDecoration(
                    labelText: 'City (Colombo, Kandy, Galle, Negombo)',
                    border: OutlineInputBorder(),
                    isDense: true),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _addressController,
                decoration: const InputDecoration(
                    labelText: 'Street Address',
                    border: OutlineInputBorder(),
                    isDense: true),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _taglineController,
                decoration: const InputDecoration(
                    labelText: 'Tagline (optional)',
                    border: OutlineInputBorder(),
                    isDense: true),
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
          ..._claimable.map((r) => Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: AppTheme.slate200),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(r['name'] as String,
                              style: const TextStyle(
                                  fontSize: 13, fontWeight: FontWeight.bold)),
                          Text('${r['city']} · ${r['address']}',
                              style: const TextStyle(
                                  fontSize: 11, color: AppTheme.slate500)),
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
              )),
        ],
      ],
    );
  }

  Widget _buildOrdersSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text('Incoming Eats Orders',
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w900)),
            TextButton.icon(
              onPressed: _refreshOrders,
              icon: const Icon(Icons.refresh, size: 16),
              label: const Text('Refresh'),
            ),
          ],
        ),
        if (_orders.isEmpty)
          Container(
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: AppTheme.slate200),
            ),
            child: const Text(
              'No food orders yet. New customer orders appear here in real time.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12, color: AppTheme.slate500),
            ),
          )
        else
          ..._orders.map((o) {
            return Container(
              margin: const EdgeInsets.only(bottom: 12),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(
                  color: o.status == 'Confirmed'
                      ? AppTheme.foodGreen
                      : AppTheme.slate200,
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(o.id,
                          style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w900,
                              color: AppTheme.primaryBlue)),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: const Color(0xFFDCFCE7),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(o.status,
                            style: const TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.bold,
                                color: Color(0xFF166534))),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(o.subtitle,
                      style: const TextStyle(
                          fontSize: 13, fontWeight: FontWeight.bold)),
                  Text('Deliver to: ${o.destinationAddress}',
                      style: const TextStyle(
                          fontSize: 11, color: AppTheme.slate600)),
                  const SizedBox(height: 6),
                  Text(
                    'Total: LKR ${formatLKR(o.totalPaidLKR)} · ${o.paymentMethod}',
                    style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                        color: AppTheme.slate900),
                  ),
                  if (o.driverOrRider != null) ...[
                    const SizedBox(height: 6),
                    Text(
                      'Assigned Driver: ${o.driverOrRider!.name} (${o.driverOrRider!.vehicleName} · ${o.driverOrRider!.plateNumber})',
                      style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                          color: AppTheme.primaryBlue),
                    ),
                  ],
                  const SizedBox(height: 10),
                  if (o.status == 'Confirmed')
                    Row(
                      children: [
                        Expanded(
                          flex: 2,
                          child: ElevatedButton(
                            onPressed: _isBusy
                                ? null
                                : () => _advanceOrderStatus(o.id, 'Preparing'),
                            style: ElevatedButton.styleFrom(
                                backgroundColor: AppTheme.foodGreen,
                                foregroundColor: Colors.white),
                            child: const Text('Accept & Start Preparing'),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: OutlinedButton(
                            onPressed: _isBusy
                                ? null
                                : () => _advanceOrderStatus(o.id, 'Cancelled'),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: Colors.red,
                              side: const BorderSide(color: Colors.red),
                            ),
                            child: const Text('Reject'),
                          ),
                        ),
                      ],
                    )
                  else if (o.status == 'Preparing')
                    Row(
                      children: [
                        Expanded(
                          flex: 2,
                          child: ElevatedButton(
                            onPressed: _isBusy
                                ? null
                                : () => _advanceOrderStatus(
                                    o.id, 'Rider Assigned'),
                            style: ElevatedButton.styleFrom(
                                backgroundColor: AppTheme.primaryBlue,
                                foregroundColor: Colors.white),
                            child: const Text('Ready · Dispatch Nearby Rider'),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: OutlinedButton(
                            onPressed: _isBusy
                                ? null
                                : () => _advanceOrderStatus(o.id, 'Cancelled'),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: Colors.red,
                              side: const BorderSide(color: Colors.red),
                            ),
                            child: const Text('Cancel'),
                          ),
                        ),
                      ],
                    )
                  else if (o.status == 'Rider Assigned' ||
                      o.status == 'Arrived' ||
                      o.status == 'On the Way')
                    ElevatedButton(
                      onPressed: _isBusy
                          ? null
                          : () => _advanceOrderStatus(o.id, 'Delivered'),
                      style: ElevatedButton.styleFrom(
                          backgroundColor: AppTheme.darkNavy,
                          foregroundColor: Colors.white),
                      child: const Text('Mark Delivered'),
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
            const Text('Menu Items',
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w900)),
            ElevatedButton.icon(
              onPressed: () => setState(() => _showAddDish = !_showAddDish),
              style: ElevatedButton.styleFrom(
                  backgroundColor: AppTheme.foodGreen,
                  foregroundColor: Colors.white),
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
              color: Colors.white,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: AppTheme.slate200),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: _dishNameController,
                  decoration: const InputDecoration(
                      labelText: 'Dish Name', isDense: true),
                ),
                TextField(
                  controller: _dishCategoryController,
                  decoration: const InputDecoration(
                      labelText: 'Category', isDense: true),
                ),
                TextField(
                  controller: _dishDescController,
                  decoration: const InputDecoration(
                      labelText: 'Description', isDense: true),
                ),
                TextField(
                  controller: _dishPriceController,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                      labelText: 'Price (LKR)', isDense: true),
                ),
                const SizedBox(height: 10),
                ElevatedButton(
                  onPressed: _isBusy ? null : _addMenuItem,
                  style: ElevatedButton.styleFrom(
                      backgroundColor: AppTheme.darkNavy,
                      foregroundColor: Colors.white),
                  child: const Text('Save Dish to Menu'),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 10),
        ..._menuItems.map((item) {
          final isAvail = item['isAvailable'] as bool? ?? true;
          return Container(
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: AppTheme.slate200),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(item['name'] as String,
                          style: const TextStyle(
                              fontSize: 13, fontWeight: FontWeight.bold)),
                      Text(
                        '${item['category']} · LKR ${formatLKR((item['priceLKR'] as num?) ?? 0)}',
                        style: const TextStyle(
                            fontSize: 11, color: AppTheme.slate600),
                      ),
                    ],
                  ),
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
}
