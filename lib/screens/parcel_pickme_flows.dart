part of 'pick_drop_view.dart';

enum _ParcelFlowStep {
  deliveryType,
  parcelHub,
  stopDetails,
  stopLocationSearch,
  stopConfirmAddress,
  routeAndVehicles,
  confirmPickup,
  searchingDrivers,
  cancelReasons,
}

class _ParcelDropEntry {
  SriLankaLocation? location;
  String contactName;
  String contactPhone;
  String note;
  bool proofOfDelivery;

  _ParcelDropEntry({
    this.location,
    this.contactName = '',
    this.contactPhone = '',
  }) : note = '',
       proofOfDelivery = false;

  bool get hasLocation => location != null;
  bool get hasContact =>
      contactName.trim().length >= 2 && contactPhone.trim().length >= 9;
  bool get isComplete => hasLocation && hasContact;
}

const List<String> _kParcelItemTypes = [
  'Documents',
  'Food',
  'Groceries',
  'Business Supplies / Samples',
  'Clothes',
  'Household Goods',
  'Electronics',
  'Sports Goods',
  'Other',
];

extension _ParcelPickMeFlows on _PickDropViewState {
  Color _parcelCanvasBg(BuildContext context) => AppTheme.isDark(context)
      ? AppTheme.brandDeepTeal
      : AppTheme.slate100;

  bool get _isParcelPickupComplete =>
      _senderNameController.text.trim().length >= 2 &&
      _senderPhoneController.text.trim().length >= 9;

  bool get _isParcelHubReady =>
      _isParcelPickupComplete &&
      _parcelDrops.isNotEmpty &&
      _parcelDrops.first.isComplete &&
      _selectedParcelItemTypes.isNotEmpty;

  void _syncPrimaryDropToDest() {
    if (_parcelDrops.isEmpty) return;
    final firstDrop = _parcelDrops.first;
    if (firstDrop.location != null) {
      _customDestLocation = firstDrop.location;
      _customDestPin = LatLngCoord(
        lat: firstDrop.location!.lat,
        lng: firstDrop.location!.lng,
      );
      _hasSelectedStopOrDrop = true;
    }
    _recipientNameController.text = firstDrop.contactName;
    _recipientPhoneController.text = firstDrop.contactPhone;
  }

  void _selectParcelDirection(String direction) {
    final userName = widget.profile?.fullName.trim() ?? '';
    final userPhone = widget.profile?.phone.trim() ?? '';
    _updateState(() {
      _parcelDirection = direction;
      _showParcelDirectionModal = false;
      if (direction == 'send') {
        if (_senderNameController.text.trim().isEmpty && userName.isNotEmpty) {
          _senderNameController.text = userName;
        }
        if (_senderPhoneController.text.trim().isEmpty &&
            userPhone.isNotEmpty) {
          _senderPhoneController.text = userPhone;
        }
        _parcelPayerSide = 'sender';
      } else {
        // Receive: pre-fill Drop 1 with user's current location + contact
        if (_parcelDrops.isEmpty) {
          _parcelDrops = [_ParcelDropEntry()];
        }
        _parcelDrops.first.location = _originLoc;
        if (userName.isNotEmpty) _parcelDrops.first.contactName = userName;
        if (userPhone.isNotEmpty) _parcelDrops.first.contactPhone = userPhone;
        _senderNameController.clear();
        _senderPhoneController.clear();
        _parcelPayerSide = 'recipient';
        _syncPrimaryDropToDest();
      }
    });
  }

  void _openParcelStopDetails(int stopIndex) {
    _updateState(() {
      _editingParcelStopIdx = stopIndex;
      _parcelStep = _ParcelFlowStep.stopDetails;
    });
  }

  void _openParcelStopLocationSearch() {
    _parcelStopSearchController.clear();
    _updateState(() {
      _parcelStopSearchResults = [
        ..._recentLocations,
        ...widget.locations.where(
          (l) => !_recentLocations.any((r) => r.id == l.id),
        ),
      ];
      _isSearchingParcelStop = false;
      _parcelStep = _ParcelFlowStep.stopLocationSearch;
    });
  }

  void _runParcelStopLocationSearch(String raw) {
    _parcelStopSearchDebounce?.cancel();
    final q = raw.trim();
    if (q.isEmpty) {
      _updateState(() {
        _parcelStopSearchResults = [
          ..._recentLocations,
          ...widget.locations.where(
            (l) => !_recentLocations.any((r) => r.id == l.id),
          ),
        ];
        _isSearchingParcelStop = false;
      });
      return;
    }
    _updateState(() => _isSearchingParcelStop = true);
    _parcelStopSearchDebounce = Timer(
      const Duration(milliseconds: 220),
      () async {
        try {
          if (widget.apiClient != null) {
            final res = await widget.apiClient!.searchLocations(q);
            if (!mounted) return;
            _updateState(() {
              _parcelStopSearchResults = res;
              _isSearchingParcelStop = false;
            });
            return;
          }
        } catch (_) {}
        if (!mounted) return;
        final lower = q.toLowerCase();
        _updateState(() {
          _parcelStopSearchResults = widget.locations
              .where(
                (l) =>
                    l.name.toLowerCase().contains(lower) ||
                    l.city.toLowerCase().contains(lower) ||
                    l.address.toLowerCase().contains(lower),
              )
              .toList();
          _isSearchingParcelStop = false;
        });
      },
    );
  }

  void _openParcelConfirmAddress(SriLankaLocation loc) {
    _updateState(() {
      _parcelPendingConfirmLocation = loc;
      _parcelConfirmDragging = false;
      _parcelConfirmResolving = false;
      _parcelStep = _ParcelFlowStep.stopConfirmAddress;
    });
  }

  void _resolveParcelConfirmPin(double lat, double lng) {
    _parcelConfirmDebounce?.cancel();
    _updateState(() => _parcelConfirmResolving = true);
    _parcelConfirmDebounce = Timer(const Duration(milliseconds: 260), () async {
      try {
        if (widget.apiClient != null) {
          final loc = await widget.apiClient!.reverseGeocode(lat, lng);
          if (!mounted) return;
          _updateState(() {
            _parcelPendingConfirmLocation = loc;
            _parcelConfirmResolving = false;
          });
          return;
        }
      } catch (_) {}
      if (!mounted) return;
      _updateState(() {
        _parcelPendingConfirmLocation = SriLankaLocation(
          id: 'parcel-pin-${lat.toStringAsFixed(4)}-${lng.toStringAsFixed(4)}',
          name: 'Pinned (${lat.toStringAsFixed(4)}, ${lng.toStringAsFixed(4)})',
          area: _originLoc.area,
          city: _originLoc.city,
          address:
              'Pinned (${lat.toStringAsFixed(4)}, ${lng.toStringAsFixed(4)})',
          lat: lat,
          lng: lng,
        );
        _parcelConfirmResolving = false;
      });
    });
  }

  void _confirmParcelStopAddress() {
    final loc = _parcelPendingConfirmLocation;
    if (loc == null) return;
    _saveRecentLocation(loc);
    _updateState(() {
      if (_editingParcelStopIdx < 0) {
        _customOriginLocation = loc;
        _gpsOriginOverride = LatLngCoord(lat: loc.lat, lng: loc.lng);
        _hasManualOriginOverride = true;
      } else if (_editingParcelStopIdx < _parcelDrops.length) {
        _parcelDrops[_editingParcelStopIdx].location = loc;
        _syncPrimaryDropToDest();
      }
      _parcelStep = _ParcelFlowStep.stopDetails;
    });
  }

  // ===========================================================================
  // PARCEL FLOW ROUTER
  // ===========================================================================
  Widget _buildParcelPickMeFlow(BuildContext context) {
    switch (_parcelStep) {
      case _ParcelFlowStep.deliveryType:
        return _buildParcelDeliveryTypeStep(context);
      case _ParcelFlowStep.parcelHub:
        return _buildParcelHubStep(context);
      case _ParcelFlowStep.stopDetails:
        return _buildParcelStopDetailsStep(context);
      case _ParcelFlowStep.stopLocationSearch:
        return _buildParcelStopLocationSearchStep(context);
      case _ParcelFlowStep.stopConfirmAddress:
        return _buildParcelStopConfirmAddressStep(context);
      case _ParcelFlowStep.routeAndVehicles:
        return _buildParcelRouteAndVehiclesStep(context);
      case _ParcelFlowStep.confirmPickup:
        return _buildRideConfirmPickupStep(context);
      case _ParcelFlowStep.searchingDrivers:
        return _buildRideSearchingDriversStep(context);
      case _ParcelFlowStep.cancelReasons:
        return _buildRideCancelReasonsStep(context);
    }
  }

  // ===========================================================================
  // SCREEN 1: PICK A DELIVERY TYPE (Video 00:01–00:04)
  // ===========================================================================
  Widget _buildParcelDeliveryTypeStep(BuildContext context) {
    final dark = AppTheme.isDark(context);

    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: dark
              ? const [Color(0xFF2B1C10), AppTheme.brandDeepTeal]
              : const [Color(0xFFFAEBD8), Color(0xFFFFFBF5)],
        ),
      ),
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Top-left circular back button
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: Align(
                alignment: Alignment.centerLeft,
                child: _buildFloatingCircleButton(
                  icon: Icons.arrow_back_rounded,
                  tooltip: 'Back to Home',
                  onTap: widget.onBackHome,
                ),
              ),
            ),

            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 14, 20, 24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // 3D Parcel Box Icon
                    Center(
                      child: Container(
                        width: 82,
                        height: 82,
                        decoration: BoxDecoration(
                          gradient: const LinearGradient(
                            colors: [
                              AppTheme.brandTeal,
                              AppTheme.brandTealDark,
                            ],
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                          ),
                          borderRadius: BorderRadius.circular(22),
                          boxShadow: [
                            BoxShadow(
                              color: AppTheme.brandTealDark.withValues(
                                alpha: 0.28,
                              ),
                              blurRadius: 18,
                              offset: const Offset(0, 8),
                            ),
                          ],
                        ),
                        child: const Icon(
                          Icons.inventory_2_rounded,
                          size: 44,
                          color: Colors.white,
                        ),
                      ),
                    ),
                    const SizedBox(height: 18),
                    Text(
                      'Pick a delivery type',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w900,
                        color: AppTheme.primaryText(context),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Now you have options to select for instant delivery and courier',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 13.5,
                        color: AppTheme.mutedText(context),
                      ),
                    ),
                    const SizedBox(height: 28),

                    // Card 1: Instant Express (like PickMe Flash)
                    Material(
                      color: AppTheme.cardSurface(context),
                      borderRadius: BorderRadius.circular(18),
                      elevation: 2,
                      shadowColor: Colors.black.withValues(alpha: 0.08),
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        key: const ValueKey('parcel_type_instant_btn'),
                        onTap: () {
                          _updateState(() {
                            _parcelDeliveryType = 'instant';
                            _parcelStep = _ParcelFlowStep.parcelHub;
                            _showParcelDirectionModal =
                                _parcelDirection == null;
                          });
                        },
                        child: Padding(
                          padding: const EdgeInsets.all(18),
                          child: Row(
                            children: [
                              Container(
                                width: 48,
                                height: 48,
                                decoration: BoxDecoration(
                                  color: const Color(0xFFF59E0B)
                                      .withValues(alpha: 0.14),
                                  borderRadius: BorderRadius.circular(14),
                                ),
                                child: const Stack(
                                  alignment: Alignment.center,
                                  children: [
                                    Icon(
                                      Icons.inventory_2_rounded,
                                      size: 26,
                                      color: Color(0xFFD97706),
                                    ),
                                    Positioned(
                                      right: 6,
                                      top: 6,
                                      child: Icon(
                                        Icons.bolt_rounded,
                                        size: 16,
                                        color: AppTheme.brandTealDark,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 14),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'Express',
                                      style: TextStyle(
                                        fontSize: 16.5,
                                        fontWeight: FontWeight.w900,
                                        color: AppTheme.primaryText(context),
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      'Instant Delivery',
                                      style: TextStyle(
                                        fontSize: 13,
                                        color: AppTheme.mutedText(context),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              Icon(
                                Icons.chevron_right_rounded,
                                color: AppTheme.mutedText(context),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),

                    const SizedBox(height: 16),

                    // Card 2: Island-wide Courier (2-3 Delivery Days)
                    Material(
                      color: AppTheme.cardSurface(context),
                      borderRadius: BorderRadius.circular(18),
                      elevation: 2,
                      shadowColor: Colors.black.withValues(alpha: 0.08),
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        key: const ValueKey('parcel_type_courier_btn'),
                        onTap: () {
                          _updateState(() {
                            _parcelDeliveryType = 'courier';
                            _parcelStep = _ParcelFlowStep.parcelHub;
                            _showParcelDirectionModal =
                                _parcelDirection == null;
                          });
                        },
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Padding(
                              padding: const EdgeInsets.all(18),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Container(
                                    width: 48,
                                    height: 48,
                                    decoration: BoxDecoration(
                                      color: AppTheme.brandTeal.withValues(
                                        alpha: 0.14,
                                      ),
                                      borderRadius: BorderRadius.circular(14),
                                    ),
                                    child: const Icon(
                                      Icons.local_shipping_rounded,
                                      size: 26,
                                      color: AppTheme.brandTealDark,
                                    ),
                                  ),
                                  const SizedBox(width: 14),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          children: [
                                            Flexible(
                                              child: Text(
                                                'Courier',
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                  fontSize: 16.5,
                                                  fontWeight: FontWeight.w900,
                                                  color: AppTheme.primaryText(
                                                    context,
                                                  ),
                                                ),
                                              ),
                                            ),
                                            const SizedBox(width: 8),
                                            Container(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                    horizontal: 7,
                                                    vertical: 2,
                                                  ),
                                              decoration: BoxDecoration(
                                                color: const Color(0xFFEF4444),
                                                borderRadius:
                                                    BorderRadius.circular(6),
                                              ),
                                              child: const Text(
                                                'New',
                                                style: TextStyle(
                                                  color: Colors.white,
                                                  fontSize: 10,
                                                  fontWeight: FontWeight.w800,
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          '2–3 Delivery Days',
                                          style: TextStyle(
                                            fontSize: 13,
                                            color: AppTheme.mutedText(context),
                                          ),
                                        ),
                                        const SizedBox(height: 10),
                                        _courierBullet(
                                          'Island-wide delivery coverage',
                                        ),
                                        const SizedBox(height: 5),
                                        _courierBullet(
                                          'Affordable weight-based pricing',
                                        ),
                                        const SizedBox(height: 5),
                                        _courierBullet(
                                          'Powered by GoDude Express Network',
                                        ),
                                      ],
                                    ),
                                  ),
                                  Icon(
                                    Icons.chevron_right_rounded,
                                    color: AppTheme.mutedText(context),
                                  ),
                                ],
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 11,
                              ),
                              color: const Color(0xFF0F3D34),
                              child: const Row(
                                children: [
                                  Icon(
                                    Icons.verified_outlined,
                                    size: 16,
                                    color: AppTheme.skyBlue,
                                  ),
                                  SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      'Recommended for deliveries over 10 km',
                                      style: TextStyle(
                                        color: Colors.white,
                                        fontSize: 12,
                                        fontWeight: FontWeight.w700,
                                      ),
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
          ],
        ),
      ),
    );
  }

  Widget _courierBullet(String text) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(
                color: AppTheme.mutedText(context),
                width: 1.5,
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            text,
            style: TextStyle(
              fontSize: 12.5,
              color: AppTheme.secondaryText(context),
            ),
          ),
        ),
      ],
    );
  }

  // ===========================================================================
  // SCREENS 2 & 3: PARCEL HUB + "I WANT TO: SEND | RECEIVE" MODAL (Video 00:05–00:16, 00:57–01:12)
  // ===========================================================================
  Widget _buildParcelHubStep(BuildContext context) {
    final dark = AppTheme.isDark(context);
    final firstDrop = _parcelDrops.isNotEmpty ? _parcelDrops.first : null;
    final hasDropContact = firstDrop != null && firstDrop.hasContact;
    final itemTypeLabel = _selectedParcelItemTypes.isEmpty
        ? 'Please select an item type'
        : _selectedParcelItemTypes.join(', ');

    return Stack(
      children: [
        Material(
          color: _parcelCanvasBg(context),
          child: SafeArea(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Top Bar: ← Express / Courier
                Container(
                  padding: const EdgeInsets.fromLTRB(8, 8, 16, 8),
                  color: AppTheme.cardSurface(context),
                  child: Row(
                    children: [
                      IconButton(
                        icon: Icon(
                          Icons.arrow_back_rounded,
                          color: AppTheme.primaryText(context),
                        ),
                        onPressed: () => _updateState(
                          () => _parcelStep = _ParcelFlowStep.deliveryType,
                        ),
                      ),
                      Expanded(
                        child: Text(
                          _parcelDeliveryType == 'courier'
                              ? 'Courier'
                              : 'Express',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w900,
                            color: AppTheme.primaryText(context),
                          ),
                        ),
                      ),
                      TextButton.icon(
                        onPressed: () => _updateState(
                          () => _showParcelDirectionModal = true,
                        ),
                        icon: Icon(
                          _parcelDirection == 'receive'
                              ? Icons.call_received_rounded
                              : Icons.call_made_rounded,
                          size: 16,
                        ),
                        label: Text(
                          _parcelDirection == 'receive' ? 'Receive' : 'Send',
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                Divider(height: 1, color: AppTheme.subtleBorder(context)),

                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          'Where to pick up and drop your parcel?',
                          style: TextStyle(
                            fontSize: 19,
                            fontWeight: FontWeight.w900,
                            color: AppTheme.primaryText(context),
                          ),
                        ),
                        const SizedBox(height: 14),

                        // Pickup + Drop(s) Card
                        Material(
                          color: AppTheme.cardSurface(context),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(16),
                            side: BorderSide(
                              color: AppTheme.subtleBorder(context),
                            ),
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              // PICK UP ROW
                              InkWell(
                                key: const ValueKey('parcel_hub_pickup_row'),
                                onTap: () => _openParcelStopDetails(-1),
                                child: Padding(
                                  padding: const EdgeInsets.all(14),
                                  child: Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      const CircleAvatar(
                                        radius: 13,
                                        backgroundColor: AppTheme.brandDeepTeal,
                                        child: Icon(
                                          Icons.arrow_upward_rounded,
                                          size: 15,
                                          color: Colors.white,
                                        ),
                                      ),
                                      const SizedBox(width: 12),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Row(
                                              children: [
                                                Text(
                                                  'Pick up:',
                                                  style: TextStyle(
                                                    fontSize: 13.5,
                                                    fontWeight: FontWeight.w800,
                                                    color: AppTheme.primaryText(
                                                      context,
                                                    ),
                                                  ),
                                                ),
                                                const SizedBox(width: 6),
                                                Icon(
                                                  Icons.edit_outlined,
                                                  size: 14,
                                                  color: AppTheme.mutedText(
                                                    context,
                                                  ),
                                                ),
                                              ],
                                            ),
                                            const SizedBox(height: 2),
                                            Text(
                                              _hasManualOriginOverride
                                                  ? _originLoc.name
                                                  : 'Your Location (${_originLoc.name})',
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontSize: 13,
                                                color: AppTheme.secondaryText(
                                                  context,
                                                ),
                                              ),
                                            ),
                                            if (_senderNameController.text
                                                .trim()
                                                .isNotEmpty)
                                              Text(
                                                _senderNameController.text
                                                    .trim(),
                                                style: TextStyle(
                                                  fontSize: 12.5,
                                                  color: AppTheme.mutedText(
                                                    context,
                                                  ),
                                                ),
                                              ),
                                            if (_senderPhoneController.text
                                                .trim()
                                                .isNotEmpty)
                                              Text(
                                                _senderPhoneController.text
                                                    .trim(),
                                                style: TextStyle(
                                                  fontSize: 12,
                                                  color: AppTheme.mutedText(
                                                    context,
                                                  ),
                                                ),
                                              )
                                            else
                                              const Text(
                                                'Tap to set pickup contact',
                                                style: TextStyle(
                                                  fontSize: 12,
                                                  fontWeight: FontWeight.w700,
                                                  color: Color(0xFFD97706),
                                                ),
                                              ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),

                              Divider(
                                height: 1,
                                color: AppTheme.subtleBorder(context),
                              ),

                              // DROP ROWS (1 to 3 drops)
                              for (int i = 0; i < _parcelDrops.length; i++) ...[
                                if (i > 0)
                                  Divider(
                                    height: 1,
                                    color: AppTheme.subtleBorder(context),
                                  ),
                                _buildParcelDropRow(i, _parcelDrops[i]),
                              ],

                              Divider(
                                height: 1,
                                color: AppTheme.subtleBorder(context),
                              ),

                              // Footer: Maximum of 3 drop points per order | Add drop
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 10,
                                ),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Text(
                                        'Maximum of 3 drop points per order',
                                        style: TextStyle(
                                          fontSize: 11.5,
                                          color: AppTheme.mutedText(context),
                                        ),
                                      ),
                                    ),
                                    TextButton(
                                      onPressed: _parcelDrops.length < 3
                                          ? () {
                                              _updateState(() {
                                                _parcelDrops.add(
                                                  _ParcelDropEntry(),
                                                );
                                              });
                                              _openParcelStopDetails(
                                                _parcelDrops.length - 1,
                                              );
                                            }
                                          : null,
                                      style: TextButton.styleFrom(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 8,
                                        ),
                                        minimumSize: Size.zero,
                                        tapTargetSize:
                                            MaterialTapTargetSize.shrinkWrap,
                                      ),
                                      child: Text(
                                        'Add drop',
                                        style: TextStyle(
                                          fontSize: 12.5,
                                          fontWeight: FontWeight.w800,
                                          color: _parcelDrops.length < 3
                                              ? AppTheme.brandTeal
                                              : AppTheme.mutedText(context),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),

                        const SizedBox(height: 14),

                        // ITEM TYPE CARD
                        Material(
                          color: AppTheme.cardSurface(context),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(16),
                            side: BorderSide(
                              color: AppTheme.subtleBorder(context),
                            ),
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: ListTile(
                            key: const ValueKey('parcel_hub_item_type_btn'),
                            leading: Icon(
                              Icons.shopping_bag_outlined,
                              color: AppTheme.primaryText(context),
                            ),
                            title: Text(
                              'Item type',
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w800,
                                color: AppTheme.primaryText(context),
                              ),
                            ),
                            subtitle: Text(
                              itemTypeLabel,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: _selectedParcelItemTypes.isNotEmpty
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                                color: _selectedParcelItemTypes.isNotEmpty
                                    ? AppTheme.foodGreen
                                    : AppTheme.mutedText(context),
                              ),
                            ),
                            trailing: Icon(
                              Icons.chevron_right_rounded,
                              color: AppTheme.mutedText(context),
                            ),
                            onTap: _openParcelItemTypeSheet,
                          ),
                        ),

                        const SizedBox(height: 14),

                        // WHO PAYS FOR THE DELIVERY? CARD
                        Material(
                          color: AppTheme.cardSurface(context),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(16),
                            side: BorderSide(
                              color: AppTheme.subtleBorder(context),
                            ),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.all(14),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Text(
                                  'Who pays for the delivery?',
                                  style: TextStyle(
                                    fontSize: 14.5,
                                    fontWeight: FontWeight.w800,
                                    color: AppTheme.primaryText(context),
                                  ),
                                ),
                                const SizedBox(height: 10),
                                if (!hasDropContact)
                                  Row(
                                    children: [
                                      Icon(
                                        Icons.info_outline_rounded,
                                        size: 17,
                                        color: AppTheme.mutedText(context),
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: Text(
                                          'Enter drop details to select a payer.',
                                          style: TextStyle(
                                            fontSize: 12.5,
                                            color: AppTheme.mutedText(context),
                                          ),
                                        ),
                                      ),
                                    ],
                                  )
                                else
                                  Row(
                                    children: [
                                      Expanded(
                                        child: _payerChoiceCard(
                                          side: 'sender',
                                          name:
                                              _senderNameController.text
                                                  .trim()
                                                  .isNotEmpty
                                              ? _senderNameController.text
                                                    .trim()
                                              : 'Sender',
                                          phone: _senderPhoneController.text
                                              .trim(),
                                        ),
                                      ),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: _payerChoiceCard(
                                          side: 'recipient',
                                          name: firstDrop.contactName.trim(),
                                          phone: firstDrop.contactPhone.trim(),
                                        ),
                                      ),
                                    ],
                                  ),
                              ],
                            ),
                          ),
                        ),

                        if (_errorMsg != null) ...[
                          const SizedBox(height: 12),
                          Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: const Color(0xFFFEF2F2),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: const Color(0xFFFECACA),
                              ),
                            ),
                            child: Text(
                              _errorMsg!,
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: Color(0xFF991B1B),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),

                // Bottom Next -> CTA
                Container(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                  color: AppTheme.cardSurface(context),
                  child: SizedBox(
                    height: 52,
                    child: ElevatedButton(
                      key: const ValueKey('parcel_hub_next_btn'),
                      onPressed: _isParcelHubReady
                          ? () {
                              _syncPrimaryDropToDest();
                              _updateState(() {
                                _errorMsg = null;
                                _parcelStep = _ParcelFlowStep.routeAndVehicles;
                              });
                              unawaited(_refreshEstimateAndNearby());
                            }
                          : null,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppTheme.brandSunshine,
                        foregroundColor: Colors.black,
                        disabledBackgroundColor: dark
                            ? Colors.white.withValues(alpha: 0.12)
                            : AppTheme.slate200,
                        disabledForegroundColor: AppTheme.mutedText(context),
                        elevation: 0,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(28),
                        ),
                      ),
                      child: const Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(
                            'Next',
                            style: TextStyle(
                              fontSize: 15.5,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                          SizedBox(width: 6),
                          Icon(Icons.arrow_forward_rounded, size: 19),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),

        // SCREEN 2 OVERLAY: "I want to: Send | Receive" Modal Sheet (Video 00:05–00:10)
        if (_showParcelDirectionModal)
          Positioned.fill(
            child: GestureDetector(
              onTap: () {
                if (_parcelDirection == null) {
                  _selectParcelDirection('send');
                } else {
                  _updateState(() => _showParcelDirectionModal = false);
                }
              },
              child: Container(
                color: Colors.black.withValues(alpha: 0.45),
                alignment: Alignment.bottomCenter,
                child: GestureDetector(
                  onTap: () {},
                  child: Container(
                    padding: const EdgeInsets.fromLTRB(20, 18, 20, 26),
                    decoration: BoxDecoration(
                      color: AppTheme.cardSurface(context),
                      borderRadius: const BorderRadius.vertical(
                        top: Radius.circular(26),
                      ),
                    ),
                    child: SafeArea(
                      top: false,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              const SizedBox(width: 36),
                              Expanded(
                                child: Text(
                                  'I want to',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    fontSize: 18,
                                    fontWeight: FontWeight.w900,
                                    color: AppTheme.primaryText(context),
                                  ),
                                ),
                              ),
                              IconButton(
                                icon: Icon(
                                  Icons.close_rounded,
                                  color: AppTheme.primaryText(context),
                                ),
                                onPressed: () {
                                  if (_parcelDirection == null) {
                                    _selectParcelDirection('send');
                                  } else {
                                    _updateState(
                                      () => _showParcelDirectionModal = false,
                                    );
                                  }
                                },
                              ),
                            ],
                          ),
                          const SizedBox(height: 14),
                          Row(
                            children: [
                              Expanded(
                                child: _directionCard(
                                  key: const ValueKey('parcel_dir_send_btn'),
                                  label: 'Send',
                                  bgColor: dark
                                      ? AppTheme.brandDeepTeal.withValues(
                                          alpha: 0.35,
                                        )
                                      : AppTheme.slate100,
                                  borderColor: dark
                                      ? AppTheme.brandTeal.withValues(
                                          alpha: 0.4,
                                        )
                                      : AppTheme.slate300,
                                  badgeColor: AppTheme.brandDeepTeal,
                                  arrowIcon: Icons.arrow_upward_rounded,
                                  onTap: () => _selectParcelDirection('send'),
                                ),
                              ),
                              const SizedBox(width: 14),
                              Expanded(
                                child: _directionCard(
                                  key: const ValueKey('parcel_dir_receive_btn'),
                                  label: 'Receive',
                                  bgColor: dark
                                      ? AppTheme.brandTeal.withValues(
                                          alpha: 0.18,
                                        )
                                      : const Color(0xFFFFF8EE),
                                  borderColor: AppTheme.brandSunshine,
                                  badgeColor: AppTheme.brandTeal,
                                  arrowIcon: Icons.arrow_downward_rounded,
                                  onTap: () =>
                                      _selectParcelDirection('receive'),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 16),
                          Text(
                            'Select if you want to send or receive',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 12.5,
                              color: AppTheme.mutedText(context),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _directionCard({
    required Key key,
    required String label,
    required Color bgColor,
    required Color borderColor,
    required Color badgeColor,
    required IconData arrowIcon,
    required VoidCallback onTap,
  }) {
    return Material(
      color: bgColor,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: borderColor, width: 1.5),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        key: key,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CircleAvatar(
                radius: 17,
                backgroundColor: badgeColor,
                child: Icon(arrowIcon, size: 19, color: Colors.white),
              ),
              const SizedBox(height: 8),
              const Icon(
                Icons.inventory_2_rounded,
                size: 46,
                color: Color(0xFFB48A5A),
              ),
              const SizedBox(height: 10),
              Text(
                label,
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                  color: AppTheme.primaryText(context),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildParcelDropRow(int idx, _ParcelDropEntry drop) {
    final isEmpty = !drop.hasLocation && !drop.hasContact;
    return InkWell(
      key: ValueKey('parcel_hub_drop_${idx}_row'),
      onTap: () => _openParcelStopDetails(idx),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const CircleAvatar(
              radius: 13,
              backgroundColor: AppTheme.brandTeal,
              child: Icon(
                Icons.arrow_downward_rounded,
                size: 15,
                color: Colors.white,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: isEmpty
                  ? Row(
                      children: [
                        Text(
                          _parcelDrops.length == 1
                              ? 'Drop:'
                              : 'Drop ${idx + 1}:',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w800,
                            color: AppTheme.primaryText(context),
                          ),
                        ),
                        const Spacer(),
                        const Text(
                          'Set location',
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFFD97706),
                          ),
                        ),
                        const SizedBox(width: 4),
                        const Icon(
                          Icons.chevron_right_rounded,
                          size: 18,
                          color: Color(0xFFD97706),
                        ),
                      ],
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Text(
                              'Drop ${idx + 1}:',
                              style: TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w800,
                                color: AppTheme.primaryText(context),
                              ),
                            ),
                            const SizedBox(width: 6),
                            Icon(
                              Icons.edit_outlined,
                              size: 14,
                              color: AppTheme.mutedText(context),
                            ),
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          drop.location?.address ?? 'Set location',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13,
                            color: drop.hasLocation
                                ? AppTheme.secondaryText(context)
                                : const Color(0xFFD97706),
                          ),
                        ),
                        if (drop.contactName.trim().isNotEmpty)
                          Text(
                            drop.contactName.trim(),
                            style: TextStyle(
                              fontSize: 12.5,
                              color: AppTheme.mutedText(context),
                            ),
                          ),
                        if (drop.contactPhone.trim().isNotEmpty)
                          Text(
                            drop.contactPhone.trim(),
                            style: TextStyle(
                              fontSize: 12,
                              color: AppTheme.mutedText(context),
                            ),
                          )
                        else
                          const Text(
                            'Tap to set contact',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFFD97706),
                            ),
                          ),
                      ],
                    ),
            ),
            if (!isEmpty)
              IconButton(
                constraints: const BoxConstraints(),
                padding: const EdgeInsets.all(4),
                icon: Icon(
                  Icons.close_rounded,
                  size: 18,
                  color: AppTheme.mutedText(context),
                ),
                onPressed: () {
                  _updateState(() {
                    if (_parcelDrops.length > 1) {
                      _parcelDrops.removeAt(idx);
                    } else {
                      _parcelDrops[0] = _ParcelDropEntry();
                    }
                    _syncPrimaryDropToDest();
                  });
                },
              ),
          ],
        ),
      ),
    );
  }

  Widget _payerChoiceCard({
    required String side,
    required String name,
    required String phone,
  }) {
    final active = _parcelPayerSide == side;
    return Material(
      color: active
          ? AppTheme.brandTeal.withValues(alpha: 0.08)
          : AppTheme.softSurface(context),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
          color: active
              ? AppTheme.brandDeepTeal
              : AppTheme.subtleBorder(context),
          width: active ? 1.8 : 1,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _updateState(() => _parcelPayerSide = side),
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Row(
            children: [
              Icon(
                active
                    ? Icons.radio_button_checked_rounded
                    : Icons.radio_button_unchecked_rounded,
                size: 18,
                color: active
                    ? AppTheme.brandTeal
                    : AppTheme.mutedText(context),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w800,
                        color: AppTheme.primaryText(context),
                      ),
                    ),
                    Text(
                      phone,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11,
                        color: AppTheme.mutedText(context),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ===========================================================================
  // SCREEN 4: DROP / PICKUP DETAILS (Video 00:17–00:56)
  // ===========================================================================
  Widget _buildParcelStopDetailsStep(BuildContext context) {
    final dark = AppTheme.isDark(context);
    final isPickup = _editingParcelStopIdx < 0;
    final drop = isPickup ? null : _parcelDrops[_editingParcelStopIdx];

    final hasLoc = isPickup ? true : (drop?.hasLocation ?? false);
    final locText = isPickup
        ? _originLoc.address
        : (drop?.location?.address ?? 'Location');
    final contactName = isPickup
        ? _senderNameController.text.trim()
        : (drop?.contactName.trim() ?? '');
    final contactPhone = isPickup
        ? _senderPhoneController.text.trim()
        : (drop?.contactPhone.trim() ?? '');
    final hasContact = contactName.length >= 2 && contactPhone.length >= 9;
    final noteText = isPickup ? _parcelPickupNote : (drop?.note ?? '');
    final podChecked = isPickup ? false : (drop?.proofOfDelivery ?? false);
    final canDone = hasLoc && hasContact;

    return Material(
      color: _parcelCanvasBg(context),
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Top Back Arrow
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 8, 16, 0),
              child: Align(
                alignment: Alignment.centerLeft,
                child: IconButton(
                  icon: Icon(
                    Icons.arrow_back_rounded,
                    color: AppTheme.primaryText(context),
                  ),
                  onPressed: () => _updateState(
                    () => _parcelStep = _ParcelFlowStep.parcelHub,
                  ),
                ),
              ),
            ),

            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(18, 4, 18, 20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Parcel Box Graphic + Badge
                    Center(
                      child: Column(
                        children: [
                          CircleAvatar(
                            radius: 14,
                            backgroundColor: isPickup
                                ? AppTheme.brandDeepTeal
                                : AppTheme.brandTeal,
                            child: Icon(
                              isPickup
                                  ? Icons.arrow_upward_rounded
                                  : Icons.arrow_downward_rounded,
                              size: 16,
                              color: Colors.white,
                            ),
                          ),
                          const SizedBox(height: 4),
                          const Icon(
                            Icons.inventory_2_rounded,
                            size: 46,
                            color: Color(0xFFB48A5A),
                          ),
                          const SizedBox(height: 10),
                          Text(
                            isPickup
                                ? 'Pick up details'
                                : 'Drop ${_editingParcelStopIdx + 1} details',
                            style: TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.w900,
                              color: AppTheme.primaryText(context),
                            ),
                          ),
                        ],
                      ),
                    ),

                    const SizedBox(height: 22),

                    // Card 1: Location & Contact
                    Material(
                      color: AppTheme.cardSurface(context),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                        side: BorderSide(color: AppTheme.subtleBorder(context)),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: Column(
                        children: [
                          ListTile(
                            key: const ValueKey('parcel_stop_set_location_btn'),
                            leading: Icon(
                              Icons.location_on_outlined,
                              color: AppTheme.primaryText(context),
                            ),
                            title: Text(
                              hasLoc ? 'Location' : 'Set location',
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w800,
                                color: AppTheme.primaryText(context),
                              ),
                            ),
                            subtitle: Text(
                              locText,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12.5,
                                color: AppTheme.mutedText(context),
                              ),
                            ),
                            trailing: Icon(
                              Icons.chevron_right_rounded,
                              color: AppTheme.mutedText(context),
                            ),
                            onTap: _openParcelStopLocationSearch,
                          ),
                          Divider(
                            height: 1,
                            color: AppTheme.subtleBorder(context),
                          ),
                          ListTile(
                            key: const ValueKey('parcel_stop_set_contact_btn'),
                            leading: Icon(
                              Icons.person_outline_rounded,
                              color: AppTheme.primaryText(context),
                            ),
                            title: Text(
                              hasContact ? 'Contact' : 'Set Contact',
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w800,
                                color: AppTheme.primaryText(context),
                              ),
                            ),
                            subtitle: hasContact
                                ? Text(
                                    '$contactName\n$contactPhone',
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      color: AppTheme.secondaryText(context),
                                    ),
                                  )
                                : null,
                            trailing: Icon(
                              Icons.chevron_right_rounded,
                              color: AppTheme.mutedText(context),
                            ),
                            onTap: () =>
                                _openSetContactFlow(isPickup: isPickup),
                          ),
                        ],
                      ),
                    ),

                    const SizedBox(height: 14),

                    // Card 2: Note / Photo & Proof of delivery
                    Material(
                      color: AppTheme.cardSurface(context),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),
                        side: BorderSide(color: AppTheme.subtleBorder(context)),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: Column(
                        children: [
                          ListTile(
                            leading: Icon(
                              Icons.note_alt_outlined,
                              color: AppTheme.primaryText(context),
                            ),
                            title: Text(
                              'Note / Weight (${_parcelWeightController.text} kg · ${_parcelCountController.text} pc)',
                              style: TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w700,
                                color: AppTheme.primaryText(context),
                              ),
                            ),
                            subtitle: noteText.trim().isNotEmpty
                                ? Text(
                                    noteText.trim(),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 12,
                                      color: AppTheme.foodGreen,
                                    ),
                                  )
                                : null,
                            trailing: Icon(
                              Icons.chevron_right_rounded,
                              color: AppTheme.mutedText(context),
                            ),
                            onTap: () =>
                                _openParcelNoteWeightSheet(isPickup: isPickup),
                          ),
                          if (!isPickup) ...[
                            Divider(
                              height: 1,
                              color: AppTheme.subtleBorder(context),
                            ),
                            ListTile(
                              key: const ValueKey('parcel_stop_pod_tile'),
                              title: Text(
                                'Proof of delivery',
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w700,
                                  color: AppTheme.primaryText(context),
                                ),
                              ),
                              trailing: Checkbox(
                                value: podChecked,
                                activeColor: AppTheme.brandTeal,
                                onChanged: (val) =>
                                    _toggleProofOfDelivery(drop!, val ?? false),
                              ),
                              onTap: () =>
                                  _toggleProofOfDelivery(drop!, !podChecked),
                            ),
                          ],
                        ],
                      ),
                    ),

                    const SizedBox(height: 14),

                    // Cash note (matching Video 00:18 verbatim)
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          Icons.info_rounded,
                          size: 16,
                          color: AppTheme.mutedText(context),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            "Note: If your payment method is cash, you'll be charged at the Pick up point.",
                            style: TextStyle(
                              fontSize: 12,
                              color: AppTheme.mutedText(context),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),

            // Bottom Done CTA
            Container(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
              color: AppTheme.cardSurface(context),
              child: SizedBox(
                height: 52,
                child: ElevatedButton(
                  key: const ValueKey('parcel_stop_done_btn'),
                  onPressed: canDone
                      ? () {
                          _syncPrimaryDropToDest();
                          _updateState(
                            () => _parcelStep = _ParcelFlowStep.parcelHub,
                          );
                        }
                      : null,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.brandSunshine,
                    foregroundColor: Colors.black,
                    disabledBackgroundColor: dark
                        ? Colors.white.withValues(alpha: 0.12)
                        : AppTheme.slate200,
                    disabledForegroundColor: AppTheme.mutedText(context),
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(28),
                    ),
                  ),
                  child: const Text(
                    'Done',
                    style: TextStyle(
                      fontSize: 15.5,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _toggleProofOfDelivery(
    _ParcelDropEntry drop,
    bool checked,
  ) async {
    _updateState(() => drop.proofOfDelivery = checked);
    if (!checked || !mounted) return;
    // Show PickMe POD info bottom sheet (Video 00:54)
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Container(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
        decoration: BoxDecoration(
          color: AppTheme.cardSurface(ctx),
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        ),
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Center(
                child: CircleAvatar(
                  radius: 34,
                  backgroundColor: AppTheme.brandSoftMint,
                  child: Icon(
                    Icons.assignment_turned_in_rounded,
                    size: 36,
                    color: AppTheme.brandTeal,
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Text(
                'Please make sure to provide the proof of delivery (POD) document to the driver at the pickup point',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w700,
                  color: AppTheme.primaryText(ctx),
                ),
              ),
              const SizedBox(height: 18),
              SizedBox(
                height: 48,
                child: ElevatedButton(
                  key: const ValueKey('parcel_pod_okay_btn'),
                  onPressed: () => Navigator.of(ctx).pop(),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.brandSunshine,
                    foregroundColor: Colors.black,
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(26),
                    ),
                  ),
                  child: const Text(
                    'Okay, Got it',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w900),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// PickMe "Set Contact" -> "Confirm contact" bottom sheets (Video 00:37 & 00:48)
  Future<void> _openSetContactFlow({required bool isPickup}) async {
    final userName = widget.profile?.fullName.trim() ?? '';
    final userPhone = widget.profile?.phone.trim() ?? '';

    final choice = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Material(
        color: AppTheme.cardSurface(ctx),
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
          child: SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: Container(
                    width: 38,
                    height: 4,
                    decoration: BoxDecoration(
                      color: AppTheme.subtleBorder(ctx),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  'Set Contact',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w900,
                    color: AppTheme.primaryText(ctx),
                  ),
                ),
                const SizedBox(height: 12),
                if (userName.isNotEmpty || userPhone.isNotEmpty)
                  ListTile(
                    key: const ValueKey('parcel_contact_set_as_you'),
                    leading: const Icon(Icons.person_outline_rounded),
                    title: const Text(
                      'Set as you',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                    subtitle: Text('$userName · $userPhone'),
                    trailing: const Icon(Icons.chevron_right_rounded),
                    onTap: () => Navigator.of(ctx).pop('self'),
                  ),
                if (_recentParcelContacts.isNotEmpty) ...[
                  Divider(height: 1, color: AppTheme.subtleBorder(ctx)),
                  for (int i = 0; i < _recentParcelContacts.length; i++)
                    ListTile(
                      leading: const Icon(Icons.history_rounded),
                      title: Text(
                        _recentParcelContacts[i]['name'] ?? '',
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                      subtitle: Text(_recentParcelContacts[i]['phone'] ?? ''),
                      trailing: const Icon(Icons.chevron_right_rounded),
                      onTap: () => Navigator.of(ctx).pop('recent:$i'),
                    ),
                ],
                Divider(height: 1, color: AppTheme.subtleBorder(ctx)),
                ListTile(
                  key: const ValueKey('parcel_contact_create_new'),
                  leading: const Icon(Icons.person_add_alt_1_outlined),
                  title: const Text(
                    'Create new contact',
                    style: TextStyle(fontWeight: FontWeight.w700),
                  ),
                  trailing: const Icon(Icons.add_rounded),
                  onTap: () => Navigator.of(ctx).pop('new'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (choice == null || !mounted) return;

    String seedName = isPickup
        ? _senderNameController.text.trim()
        : _parcelDrops[_editingParcelStopIdx].contactName;
    String seedPhone = isPickup
        ? _senderPhoneController.text.trim()
        : _parcelDrops[_editingParcelStopIdx].contactPhone;

    if (choice == 'self') {
      seedName = userName;
      seedPhone = userPhone;
    } else if (choice.startsWith('recent:')) {
      final idx = int.tryParse(choice.split(':').last) ?? 0;
      if (idx >= 0 && idx < _recentParcelContacts.length) {
        seedName = _recentParcelContacts[idx]['name'] ?? '';
        seedPhone = _recentParcelContacts[idx]['phone'] ?? '';
      }
    }

    await _openConfirmContactSheet(
      isPickup: isPickup,
      initialName: seedName,
      initialPhone: seedPhone,
    );
  }

  /// PickMe "Confirm contact" sheet (Video 00:48: Name + Phone + Yellow Done)
  Future<void> _openConfirmContactSheet({
    required bool isPickup,
    required String initialName,
    required String initialPhone,
  }) async {
    _parcelContactNameCtrl.text = initialName;
    _parcelContactPhoneCtrl.text = initialPhone;
    String? err;

    final saved = await showModalBottomSheet<(String, String)>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => Padding(
          padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
          child: Material(
            color: AppTheme.cardSurface(ctx),
            borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
            clipBehavior: Clip.antiAlias,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 18, 20, 22),
              child: SafeArea(
                top: false,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      'Confirm contact',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w900,
                        color: AppTheme.primaryText(ctx),
                      ),
                    ),
                    const SizedBox(height: 14),
                    TextField(
                      key: const ValueKey('parcel_contact_name_input'),
                      controller: _parcelContactNameCtrl,
                      decoration: InputDecoration(
                        prefixIcon: const Icon(Icons.person_outline_rounded),
                        hintText: isPickup ? 'Sender Name' : 'Recipient Name',
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      key: const ValueKey('parcel_contact_phone_input'),
                      controller: _parcelContactPhoneCtrl,
                      keyboardType: TextInputType.phone,
                      decoration: InputDecoration(
                        prefixIcon: const Icon(Icons.phone_outlined),
                        hintText: '+94 77 123 4567',
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                    ),
                    if (err != null) ...[
                      const SizedBox(height: 8),
                      Text(
                        err!,
                        style: const TextStyle(
                          color: Colors.redAccent,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                    const SizedBox(height: 16),
                    SizedBox(
                      height: 48,
                      child: ElevatedButton(
                        key: const ValueKey('parcel_contact_done_btn'),
                        onPressed: () {
                          final n = _parcelContactNameCtrl.text.trim();
                          final p = _parcelContactPhoneCtrl.text.trim();
                          if (n.length < 2) {
                            setModalState(
                              () => err = 'Enter a valid contact name.',
                            );
                            return;
                          }
                          if (p.length < 9) {
                            setModalState(
                              () => err = 'Enter a valid 10-digit Sri Lankan phone number.',
                            );
                            return;
                          }
                          Navigator.of(ctx).pop((n, p));
                        },
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppTheme.brandSunshine,
                          foregroundColor: Colors.black,
                          elevation: 0,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(26),
                          ),
                        ),
                        child: const Text(
                          'Done',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    if (saved == null || !mounted) return;

    _updateState(() {
      if (isPickup) {
        _senderNameController.text = saved.$1;
        _senderPhoneController.text = saved.$2;
      } else if (_editingParcelStopIdx < _parcelDrops.length) {
        _parcelDrops[_editingParcelStopIdx].contactName = saved.$1;
        _parcelDrops[_editingParcelStopIdx].contactPhone = saved.$2;
        _syncPrimaryDropToDest();
      }
      _recentParcelContacts.removeWhere((c) => c['phone'] == saved.$2);
      _recentParcelContacts.insert(0, {'name': saved.$1, 'phone': saved.$2});
      if (_recentParcelContacts.length > 5) {
        _recentParcelContacts.removeLast();
      }
    });
  }

  Future<void> _openParcelNoteWeightSheet({required bool isPickup}) async {
    _parcelNoteModalCtrl.text = isPickup
        ? _parcelPickupNote
        : _parcelDrops[_editingParcelStopIdx].note;
    _parcelWeightModalCtrl.text = _parcelWeightController.text;
    _parcelCountModalCtrl.text = _parcelCountController.text;

    final ok = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
        child: Material(
          color: AppTheme.cardSurface(ctx),
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          clipBehavior: Clip.antiAlias,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 22),
            child: SafeArea(
              top: false,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Parcel Note & Weight',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w900,
                      color: AppTheme.primaryText(ctx),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _parcelWeightModalCtrl,
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          decoration: InputDecoration(
                            labelText: 'Weight (kg)',
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: TextField(
                          controller: _parcelCountModalCtrl,
                          keyboardType: TextInputType.number,
                          decoration: InputDecoration(
                            labelText: 'Parcel Count',
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _parcelNoteModalCtrl,
                    maxLines: 2,
                    decoration: InputDecoration(
                      labelText: 'Delivery Note (optional)',
                      hintText: 'e.g. Call on arrival, handle with care',
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  SizedBox(
                    height: 48,
                    child: ElevatedButton(
                      onPressed: () => Navigator.of(ctx).pop(true),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppTheme.brandSunshine,
                        foregroundColor: Colors.black,
                        elevation: 0,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(26),
                        ),
                      ),
                      child: const Text(
                        'Save Details',
                        style: TextStyle(fontWeight: FontWeight.w900),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    if (ok == true && mounted) {
      final w = double.tryParse(_parcelWeightModalCtrl.text.trim());
      final c = int.tryParse(_parcelCountModalCtrl.text.trim());
      _updateState(() {
        if (w != null && w > 0) _parcelWeightController.text = w.toString();
        if (c != null && c >= 1) _parcelCountController.text = c.toString();
        if (isPickup) {
          _parcelPickupNote = _parcelNoteModalCtrl.text.trim();
        } else if (_editingParcelStopIdx < _parcelDrops.length) {
          _parcelDrops[_editingParcelStopIdx].note = _parcelNoteModalCtrl.text
              .trim();
        }
      });
    }
  }

  /// PickMe "Select item type" Multi-Select Sheet (Video 01:00–01:07)
  Future<void> _openParcelItemTypeSheet() async {
    final tempSelected = Set<String>.from(_selectedParcelItemTypes);
    final confirmed = await showModalBottomSheet<Set<String>>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => Material(
          color: AppTheme.cardSurface(ctx),
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          clipBehavior: Clip.antiAlias,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(ctx).height * 0.78,
            ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 20),
              child: SafeArea(
                top: false,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      'Select item type',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w900,
                        color: AppTheme.primaryText(ctx),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Flexible(
                      child: ListView.builder(
                        shrinkWrap: true,
                        itemCount: _kParcelItemTypes.length,
                        itemBuilder: (ctx, i) {
                          final type = _kParcelItemTypes[i];
                          final checked = tempSelected.contains(type);
                          return CheckboxListTile(
                            dense: true,
                            controlAffinity: ListTileControlAffinity.leading,
                            activeColor: AppTheme.brandTeal,
                            value: checked,
                            title: Text(
                              type,
                              style: TextStyle(
                                fontSize: 14.5,
                                fontWeight: FontWeight.w600,
                                color: AppTheme.primaryText(ctx),
                              ),
                            ),
                            onChanged: (val) {
                              setModalState(() {
                                if (val == true) {
                                  tempSelected.add(type);
                                } else {
                                  tempSelected.remove(type);
                                }
                              });
                            },
                          );
                        },
                      ),
                    ),
                    const SizedBox(height: 12),
                    SizedBox(
                      height: 50,
                      child: ElevatedButton(
                        key: const ValueKey('parcel_item_type_next_btn'),
                        onPressed: tempSelected.isEmpty
                            ? null
                            : () => Navigator.of(ctx).pop(tempSelected),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppTheme.brandSunshine,
                          foregroundColor: Colors.black,
                          elevation: 0,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(26),
                          ),
                        ),
                        child: const Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(
                              'Next',
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w900,
                              ),
                            ),
                            SizedBox(width: 6),
                            Icon(Icons.arrow_forward_rounded, size: 18),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    if (confirmed != null && mounted) {
      _updateState(() => _selectedParcelItemTypes = confirmed);
    }
  }

  // ===========================================================================
  // SCREEN 4A: LOCATION SEARCH (Video 00:20–00:28)
  // ===========================================================================
  Widget _buildParcelStopLocationSearchStep(BuildContext context) {
    final dark = AppTheme.isDark(context);
    final query = _parcelStopSearchController.text.trim();
    final savedAddrs = widget.profile?.savedAddresses ?? const [];

    return Material(
      color: AppTheme.cardSurface(context),
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Header: ← Location
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 8, 12, 6),
              child: Row(
                children: [
                  IconButton(
                    icon: Icon(
                      Icons.arrow_back_rounded,
                      color: AppTheme.primaryText(context),
                    ),
                    onPressed: () => _updateState(
                      () => _parcelStep = _ParcelFlowStep.stopDetails,
                    ),
                  ),
                  Expanded(
                    child: Text(
                      'Location',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w900,
                        color: AppTheme.primaryText(context),
                      ),
                    ),
                  ),
                  const SizedBox(width: 48),
                ],
              ),
            ),

            // Search Input
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
              child: TextField(
                key: const ValueKey('parcel_location_search_input'),
                controller: _parcelStopSearchController,
                onChanged: _runParcelStopLocationSearch,
                style: TextStyle(
                  fontSize: 14,
                  color: AppTheme.primaryText(context),
                ),
                decoration: InputDecoration(
                  hintText: 'Search location',
                  filled: true,
                  fillColor: dark
                      ? Colors.white.withValues(alpha: 0.08)
                      : AppTheme.slate100,
                  prefixIcon: Icon(
                    Icons.search_rounded,
                    color: AppTheme.primaryText(context),
                  ),
                  suffixIcon: query.isNotEmpty
                      ? IconButton(
                          icon: const Icon(Icons.close_rounded, size: 18),
                          onPressed: () {
                            _parcelStopSearchController.clear();
                            _runParcelStopLocationSearch('');
                          },
                        )
                      : null,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(26),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
            ),

            Expanded(
              child: query.isNotEmpty
                  ? (_isSearchingParcelStop
                        ? const Center(child: CircularProgressIndicator())
                        : ListView.separated(
                            itemCount: _parcelStopSearchResults.length,
                            separatorBuilder: (_, _) => Divider(
                              height: 1,
                              color: AppTheme.subtleBorder(context),
                            ),
                            itemBuilder: (ctx, i) {
                              final loc = _parcelStopSearchResults[i];
                              return ListTile(
                                leading: const CircleAvatar(
                                  radius: 17,
                                  backgroundColor: AppTheme.brandSoftMint,
                                  child: Icon(
                                    Icons.location_on_rounded,
                                    size: 19,
                                    color: AppTheme.brandTeal,
                                  ),
                                ),
                                title: Text(
                                  loc.name,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w700,
                                    fontSize: 14,
                                  ),
                                ),
                                subtitle: Text(
                                  loc.address,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 12),
                                ),
                                trailing: const Icon(
                                  Icons.chevron_right_rounded,
                                ),
                                onTap: () => _openParcelConfirmAddress(loc),
                              );
                            },
                          ))
                  : ListView(
                      padding: const EdgeInsets.only(bottom: 24),
                      children: [
                        // Grouped Actions Card
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          child: Material(
                            color: AppTheme.cardSurface(context),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                              side: BorderSide(
                                color: AppTheme.subtleBorder(context),
                              ),
                            ),
                            clipBehavior: Clip.antiAlias,
                            child: Column(
                              children: [
                                ListTile(
                                  leading: const Icon(
                                    Icons.my_location_rounded,
                                  ),
                                  title: const Text(
                                    'Your current location',
                                    style: TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  trailing: const Icon(
                                    Icons.chevron_right_rounded,
                                  ),
                                  onTap: () =>
                                      _openParcelConfirmAddress(_originLoc),
                                ),
                                Divider(
                                  height: 1,
                                  color: AppTheme.subtleBorder(context),
                                ),
                                ListTile(
                                  leading: const Icon(Icons.pin_drop_outlined),
                                  title: const Text(
                                    'Set on map',
                                    style: TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  trailing: const Icon(
                                    Icons.chevron_right_rounded,
                                  ),
                                  onTap: () =>
                                      _openParcelConfirmAddress(_destLoc),
                                ),
                                Divider(
                                  height: 1,
                                  color: AppTheme.subtleBorder(context),
                                ),
                                ListTile(
                                  leading: const Icon(
                                    Icons.favorite_border_rounded,
                                  ),
                                  title: const Text(
                                    'Saved Addresses',
                                    style: TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  trailing: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text('${savedAddrs.length}'),
                                      const Icon(Icons.chevron_right_rounded),
                                    ],
                                  ),
                                  onTap: savedAddrs.isNotEmpty
                                      ? () {
                                          final sa = savedAddrs.first;
                                          _openParcelConfirmAddress(
                                            SriLankaLocation(
                                              id: 'saved-${sa.id}',
                                              name: sa.label,
                                              area: sa.city,
                                              city: sa.city,
                                              address:
                                                  '${sa.addressLine}, ${sa.city}',
                                              lat: sa.lat ?? _originLoc.lat,
                                              lng: sa.lng ?? _originLoc.lng,
                                            ),
                                          );
                                        }
                                      : null,
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 18,
                            vertical: 10,
                          ),
                          color: dark
                              ? Colors.white.withValues(alpha: 0.04)
                              : AppTheme.slate100,
                          child: Text(
                            'Recent locations (${_parcelStopSearchResults.take(6).length})',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: AppTheme.primaryText(context),
                            ),
                          ),
                        ),
                        for (final loc in _parcelStopSearchResults.take(6)) ...[
                          ListTile(
                            leading: const CircleAvatar(
                              radius: 17,
                              backgroundColor: AppTheme.brandSoftMint,
                              child: Icon(
                                Icons.history_rounded,
                                size: 19,
                                color: AppTheme.brandTeal,
                              ),
                            ),
                            title: Text(
                              loc.name,
                              style: const TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            subtitle: Text(
                              loc.address,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 12),
                            ),
                            trailing: const Icon(Icons.chevron_right_rounded),
                            onTap: () => _openParcelConfirmAddress(loc),
                          ),
                          Divider(
                            height: 1,
                            color: AppTheme.subtleBorder(context),
                          ),
                        ],
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }

  // ===========================================================================
  // SCREEN 4B: CONFIRM ADDRESS MAP (Video 00:29–00:33)
  // ===========================================================================
  Widget _buildParcelStopConfirmAddressStep(BuildContext context) {
    final loc = _parcelPendingConfirmLocation ?? _destLoc;

    return Stack(
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: Stack(
                children: [
                  Positioned.fill(
                    child: (_isAutomatedTest || _useDesktopStaticMap)
                        ? LiveRouteMap(
                            height: double.infinity,
                            borderRadius: 0,
                            showOverlays: false,
                            origin: loc,
                            destination: null,
                            vehicleType: _selectedVehicleId,
                            distanceKm: 0,
                            etaMins: 0,
                            onTapMap: (c) =>
                                _resolveParcelConfirmPin(c.lat, c.lng),
                          )
                        : gmap.GoogleMap(
                            style: GodudeMapTheme.styleOf(context),
                            buildingsEnabled: false,
                            initialCameraPosition: gmap.CameraPosition(
                              target: gmap.LatLng(loc.lat, loc.lng),
                              zoom: 16.5,
                            ),
                            myLocationEnabled:
                                _pickupGpsStatus == GpsFixStatus.ok,
                            myLocationButtonEnabled: false,
                            zoomControlsEnabled: false,
                            onCameraMoveStarted: () => _updateState(
                              () => _parcelConfirmDragging = true,
                            ),
                            onCameraMove: (pos) {
                              _parcelPendingConfirmLocation = SriLankaLocation(
                                id: loc.id,
                                name: loc.name,
                                area: loc.area,
                                city: loc.city,
                                address: loc.address,
                                lat: pos.target.latitude,
                                lng: pos.target.longitude,
                              );
                            },
                            onCameraIdle: () {
                              _updateState(
                                () => _parcelConfirmDragging = false,
                              );
                              final cur = _parcelPendingConfirmLocation;
                              if (cur != null) {
                                _resolveParcelConfirmPin(cur.lat, cur.lng);
                              }
                            },
                          ),
                  ),

                  // Centered PickMe Orange Pin
                  Center(
                    child: IgnorePointer(
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 140),
                        transform: Matrix4.translationValues(
                          0,
                          _parcelConfirmDragging ? -10 : 0,
                          0,
                        ),
                        width: 32,
                        height: 32,
                        decoration: BoxDecoration(
                          color: Colors.white,
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: AppTheme.brandTeal,
                            width: 4.5,
                          ),
                          boxShadow: const [
                            BoxShadow(
                              color: Colors.black26,
                              blurRadius: 8,
                              offset: Offset(0, 3),
                            ),
                          ],
                        ),
                        alignment: Alignment.center,
                        child: Container(
                          width: 10,
                          height: 10,
                          decoration: const BoxDecoration(
                            color: AppTheme.brandTeal,
                            shape: BoxShape.circle,
                          ),
                        ),
                      ),
                    ),
                  ),

                  // Bottom-left ← Back + Bottom-right GPS button
                  Positioned(
                    left: 16,
                    bottom: 16,
                    child: _buildFloatingCircleButton(
                      icon: Icons.arrow_back_rounded,
                      tooltip: 'Back',
                      onTap: () => _updateState(
                        () => _parcelStep = _ParcelFlowStep.stopLocationSearch,
                      ),
                    ),
                  ),
                  Positioned(
                    right: 16,
                    bottom: 16,
                    child: _buildFloatingCircleButton(
                      icon: Icons.my_location_rounded,
                      tooltip: 'Current location',
                      onTap: () => _resolveParcelConfirmPin(
                        _originLoc.lat,
                        _originLoc.lng,
                      ),
                    ),
                  ),
                ],
              ),
            ),

            // Bottom Sheet: Confirm Address + Navy Confirm Button
            Container(
              padding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
              decoration: BoxDecoration(
                color: AppTheme.cardSurface(context),
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(22),
                ),
                boxShadow: const [
                  BoxShadow(
                    color: Colors.black12,
                    blurRadius: 14,
                    offset: Offset(0, -3),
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
                      'Confirm Address',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w900,
                        color: AppTheme.primaryText(context),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        const Icon(
                          Icons.location_on_rounded,
                          color: AppTheme.brandTeal,
                          size: 24,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                _parcelConfirmResolving
                                    ? 'Resolving address...'
                                    : loc.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 14.5,
                                  fontWeight: FontWeight.w800,
                                  color: AppTheme.primaryText(context),
                                ),
                              ),
                              Text(
                                loc.address,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12.5,
                                  color: AppTheme.mutedText(context),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    SizedBox(
                      height: 50,
                      child: ElevatedButton(
                        key: const ValueKey('parcel_confirm_address_btn'),
                        onPressed: _confirmParcelStopAddress,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppTheme.brandDeepTeal,
                          foregroundColor: Colors.white,
                          elevation: 0,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                        child: const Text(
                          'Confirm',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  // ===========================================================================
  // SCREEN 6: MAP + EXACT RIDE-STYLE PICKME VEHICLE DISPLAY (Video 01:13–01:22)
  // ===========================================================================
  Widget _buildParcelRouteAndVehiclesStep(BuildContext context) {
    final dark = AppTheme.isDark(context);
    final orderedVehicles = _orderedParcelVehicles();

    return Stack(
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // TOP MAP WITH PICKUP & DROP PILLS
            Expanded(
              child: Stack(
                children: [
                  Positioned.fill(
                    child: (_isAutomatedTest || _useDesktopStaticMap)
                        ? LiveRouteMap(
                            height: double.infinity,
                            borderRadius: 0,
                            showOverlays: false,
                            origin: _originLoc,
                            destination: _destLoc,
                            vehicleType: _selectedVehicleId,
                            distanceKm: _routeMetrics.distanceKm,
                            etaMins: _routeMetrics.estimatedMinutes,
                            routePolyline:
                                _serverEstimate?.polyline ?? const [],
                            nearbyDrivers: _nearbyDrivers,
                          )
                        : gmap.GoogleMap(
                            style: GodudeMapTheme.styleOf(context),
                            buildingsEnabled: false,
                            initialCameraPosition: gmap.CameraPosition(
                              target: gmap.LatLng(
                                (_originLoc.lat + _destLoc.lat) / 2,
                                (_originLoc.lng + _destLoc.lng) / 2,
                              ),
                              zoom: 12.8,
                            ),
                            myLocationEnabled:
                                _pickupGpsStatus == GpsFixStatus.ok,
                            myLocationButtonEnabled: false,
                            zoomControlsEnabled: false,
                            polylines: GodudeMapTheme.routeLine(
                              id: 'parcel_route',
                              color: AppTheme.brandTeal,
                              width: 5,
                              points:
                                  (_serverEstimate != null &&
                                      _serverEstimate!.polyline.isNotEmpty)
                                  ? _serverEstimate!.polyline
                                        .map((c) => gmap.LatLng(c.lat, c.lng))
                                        .toList()
                                  : [
                                      gmap.LatLng(
                                        _originLoc.lat,
                                        _originLoc.lng,
                                      ),
                                      gmap.LatLng(_destLoc.lat, _destLoc.lng),
                                    ],
                            ),
                            markers: {
                              gmap.Marker(
                                markerId: const gmap.MarkerId('parcel_pickup'),
                                icon: GodudeMapMarkers.pickup,
                                position: gmap.LatLng(
                                  _originLoc.lat,
                                  _originLoc.lng,
                                ),
                                infoWindow: gmap.InfoWindow(
                                  title: 'Pickup',
                                  snippet: _originLoc.name,
                                ),
                              ),
                              gmap.Marker(
                                markerId: const gmap.MarkerId('parcel_drop'),
                                icon: GodudeMapMarkers.drop,
                                position: gmap.LatLng(
                                  _destLoc.lat,
                                  _destLoc.lng,
                                ),
                                infoWindow: gmap.InfoWindow(
                                  title: 'Drop',
                                  snippet: _destLoc.name,
                                ),
                              ),
                            },
                          ),
                  ),

                  // Top Back Button + Floating Pickup / Drop Route Pills
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    child: SafeArea(
                      bottom: false,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(14, 10, 14, 0),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            _buildFloatingCircleButton(
                              icon: Icons.arrow_back_rounded,
                              tooltip: 'Back to parcel details',
                              onTap: () => _updateState(
                                () => _parcelStep = _ParcelFlowStep.parcelHub,
                              ),
                            ),
                            const SizedBox(height: 10),
                            Row(
                              children: [
                                Expanded(
                                  child: _routePinPill(
                                    badgeText: 'Pickup',
                                    badgeColor: AppTheme.brandTeal,
                                    address: _originLoc.name,
                                    onTap: () => _openParcelStopDetails(-1),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: _routePinPill(
                                    badgeText: _parcelDrops.length > 1
                                        ? 'Drop (${_parcelDrops.length})'
                                        : 'Drop',
                                    badgeColor: AppTheme.brandTeal,
                                    address: _destLoc.name,
                                    onTap: () => _openParcelStopDetails(0),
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
            ),

            // BOTTOM VEHICLE SELECTOR SHEET (EXACT RIDE BOOKING PICKME STYLE!)
            Container(
              decoration: BoxDecoration(
                color: dark ? AppTheme.cardSurface(context) : Colors.white,
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(24),
                ),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.14),
                    blurRadius: 18,
                    offset: const Offset(0, -4),
                  ),
                ],
              ),
              child: SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Horizontal PickMe Vehicle Cards (same layout as Ride Booking!)
                      SizedBox(
                        height: 158,
                        child: ListView.separated(
                          scrollDirection: Axis.horizontal,
                          itemCount: orderedVehicles.length,
                          separatorBuilder: (_, _) => const SizedBox(width: 10),
                          itemBuilder: (context, idx) {
                            final v = orderedVehicles[idx];
                            final selected = _selectedVehicleId == v.id;
                            final pEst = _parcelEstForVehicle(v.id);
                            final compatible =
                                (pEst?['compatible'] as bool?) ?? true;
                            final totalLkr =
                                (pEst?['totalFareLKR'] as num?)?.toInt() ??
                                calculatePointToPointFare(
                                  v,
                                  _routeMetrics.distanceKm,
                                  true,
                                  _activeSavingsPct,
                                ).totalFareLKR;
                            final savLkr =
                                (pEst?['savingsCreditLKR'] as num?)?.toInt() ??
                                (totalLkr * _activeSavingsPct / 100).round();
                            final etaMins =
                                (pEst?['etaMins'] as num?)?.toInt() ??
                                (v.id == VehicleTypeId.bike
                                    ? 4
                                    : (v.id == VehicleTypeId.tuktuk ? 2 : 5));

                            return GestureDetector(
                              onTap: compatible
                                  ? () => _updateState(
                                      () => _selectedVehicleId = v.id,
                                    )
                                  : null,
                              child: Opacity(
                                opacity: compatible ? 1.0 : 0.45,
                                child: Container(
                                  width: 122,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 10,
                                  ),
                                  decoration: BoxDecoration(
                                    color: selected
                                        ? (dark
                                              ? Colors.white.withValues(
                                                  alpha: 0.10,
                                                )
                                              : AppTheme.slate100)
                                        : AppTheme.cardSurface(context),
                                    borderRadius: BorderRadius.circular(14),
                                    border: Border.all(
                                      color: selected
                                          ? (dark
                                                ? Colors.white
                                                : AppTheme.brandDeepTeal)
                                          : AppTheme.subtleBorder(context),
                                      width: selected ? 1.8 : 1,
                                    ),
                                  ),
                                  child: Column(
                                    mainAxisAlignment:
                                        MainAxisAlignment.spaceBetween,
                                    children: [
                                      Text(
                                        'In $etaMins min',
                                        style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w700,
                                          color: AppTheme.mutedText(context),
                                        ),
                                      ),
                                      VehicleIllustration(
                                        type: v.id,
                                        width: 66,
                                        height: 40,
                                      ),
                                      Row(
                                        mainAxisAlignment:
                                            MainAxisAlignment.center,
                                        children: [
                                          Flexible(
                                            child: Text(
                                              _parcelVehicleLabel(v),
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontSize: 12.5,
                                                fontWeight: FontWeight.w800,
                                                color: AppTheme.primaryText(
                                                  context,
                                                ),
                                              ),
                                            ),
                                          ),
                                          const SizedBox(width: 4),
                                          Text(
                                            _parcelMaxWeightShort(v),
                                            style: TextStyle(
                                              fontSize: 10.5,
                                              color: AppTheme.mutedText(
                                                context,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                      Row(
                                        mainAxisAlignment:
                                            MainAxisAlignment.center,
                                        children: [
                                          Flexible(
                                            child: Text(
                                              'LKR ${formatLKR(totalLkr)}',
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontSize: 12.5,
                                                fontWeight: FontWeight.w900,
                                                color: AppTheme.primaryText(
                                                  context,
                                                ),
                                              ),
                                            ),
                                          ),
                                          const SizedBox(width: 3),
                                          GestureDetector(
                                            onTap: () =>
                                                _showVehicleFareInfoDialog(
                                                  v,
                                                  totalLkr,
                                                  savLkr,
                                                ),
                                            child: const Icon(
                                              Icons.info_outline_rounded,
                                              size: 13,
                                              color: AppTheme.brandTeal,
                                            ),
                                          ),
                                        ],
                                      ),
                                      Row(
                                        mainAxisAlignment:
                                            MainAxisAlignment.center,
                                        children: [
                                          const Icon(
                                            Icons.star_rounded,
                                            size: 13,
                                            color: Color(0xFFF59E0B),
                                          ),
                                          const SizedBox(width: 2),
                                          Flexible(
                                            child: Text(
                                              '+LKR $savLkr',
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontSize: 10.5,
                                                fontWeight: FontWeight.w700,
                                                color: AppTheme.mutedText(
                                                  context,
                                                ),
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                      ),

                      const SizedBox(height: 12),

                      // 2-Column Payment | Add Promo Strip (Video 01:15)
                      Container(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: AppTheme.subtleBorder(context),
                          ),
                        ),
                        child: IntrinsicHeight(
                          child: Row(
                            children: [
                              Expanded(
                                child: InkWell(
                                  onTap: _openPaymentMethodSheet,
                                  borderRadius: const BorderRadius.horizontal(
                                    left: Radius.circular(12),
                                  ),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 12,
                                      horizontal: 10,
                                    ),
                                    child: Row(
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      children: [
                                        const Icon(
                                          Icons.payments_outlined,
                                          size: 19,
                                          color: AppTheme.brandTeal,
                                        ),
                                        const SizedBox(width: 6),
                                        Flexible(
                                          child: Text(
                                            _shortPaymentLabel(),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                              fontSize: 13.5,
                                              fontWeight: FontWeight.w800,
                                              color: AppTheme.primaryText(
                                                context,
                                              ),
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                              VerticalDivider(
                                width: 1,
                                color: AppTheme.subtleBorder(context),
                              ),
                              Expanded(
                                child: InkWell(
                                  onTap: _openRidePromoSheet,
                                  borderRadius: const BorderRadius.horizontal(
                                    right: Radius.circular(12),
                                  ),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 12,
                                      horizontal: 10,
                                    ),
                                    child: Row(
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      children: [
                                        Icon(
                                          Icons.confirmation_number_outlined,
                                          size: 18,
                                          color: AppTheme.mutedText(context),
                                        ),
                                        const SizedBox(width: 5),
                                        Flexible(
                                          child: Text(
                                            _ridePromoController.text
                                                    .trim()
                                                    .isNotEmpty
                                                ? _ridePromoController.text
                                                      .trim()
                                                : 'Add Promo',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              fontSize: 13.5,
                                              fontWeight: FontWeight.w800,
                                              color: AppTheme.brandTeal,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),

                      const SizedBox(height: 10),

                      // Terms & Conditions Checkbox (Video 01:15)
                      InkWell(
                        onTap: () => _updateState(
                          () => _parcelTermsAccepted = !_parcelTermsAccepted,
                        ),
                        child: Row(
                          children: [
                            SizedBox(
                              width: 24,
                              height: 24,
                              child: Checkbox(
                                value: _parcelTermsAccepted,
                                activeColor: AppTheme.brandDeepTeal,
                                onChanged: (v) => _updateState(
                                  () => _parcelTermsAccepted = v ?? false,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                'I confirm that I have read, consent and agree to the Terms and Conditions',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: AppTheme.secondaryText(context),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),

                      if (_errorMsg != null) ...[
                        const SizedBox(height: 8),
                        Text(
                          _errorMsg!,
                          style: const TextStyle(
                            color: Colors.redAccent,
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],

                      const SizedBox(height: 12),

                      // Yellow "Book now" CTA -> Opens Confirm Pickup Map (Screen 7)
                      SizedBox(
                        height: 52,
                        child: ElevatedButton(
                          key: const ValueKey('pickdrop_review_booking_btn'),
                          onPressed:
                              (!_parcelTermsAccepted || _isConfirmingPayment)
                              ? null
                              : () {
                                  final err = _validateParcelForm();
                                  if (err != null) {
                                    _updateState(() => _errorMsg = err);
                                    return;
                                  }
                                  _updateState(() {
                                    _errorMsg = null;
                                    _activeBookingIdempotencyKey ??=
                                        'parcel-${DateTime.now().microsecondsSinceEpoch}-${_selectedVehicle.id.name}';
                                    _parcelStep = _ParcelFlowStep.confirmPickup;
                                  });
                                },
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppTheme.brandSunshine,
                            foregroundColor: AppTheme.brandDeepTeal,
                            elevation: 0,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(28),
                            ),
                          ),
                          child: const Text(
                            'Book now',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),

        // Centered Loading Spinner while computing parcel route & vehicle quotes (Video 01:13)
        if (_isEstimating)
          Positioned.fill(
            child: IgnorePointer(
              child: Container(
                color: Colors.black.withValues(alpha: 0.16),
                alignment: Alignment.center,
                child: Container(
                  width: 72,
                  height: 72,
                  decoration: BoxDecoration(
                    color: AppTheme.cardSurface(context),
                    borderRadius: BorderRadius.circular(16),
                    boxShadow: const [
                      BoxShadow(color: Colors.black26, blurRadius: 14),
                    ],
                  ),
                  alignment: Alignment.center,
                  child: const SizedBox(
                    width: 28,
                    height: 28,
                    child: CircularProgressIndicator(
                      strokeWidth: 3,
                      color: AppTheme.brandDeepTeal,
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  List<VehicleOption> _orderedParcelVehicles() {
    final list = List<VehicleOption>.from(widget.vehicles);
    const rank = {
      VehicleTypeId.bike: 0,
      VehicleTypeId.tuktuk: 1,
      VehicleTypeId.car: 2,
    };
    list.sort((a, b) => (rank[a.id] ?? 9).compareTo(rank[b.id] ?? 9));
    return list;
  }

  String _parcelVehicleLabel(VehicleOption v) {
    switch (v.id) {
      case VehicleTypeId.bike:
        return 'Express';
      case VehicleTypeId.tuktuk:
        return 'Express L';
      case VehicleTypeId.car:
        return 'Express XL';
    }
  }

  Widget _routePinPill({
    required String badgeText,
    required Color badgeColor,
    required String address,
    required VoidCallback onTap,
  }) {
    final dark = AppTheme.isDark(context);
    return Material(
      color: dark ? AppTheme.cardSurface(context) : Colors.white,
      borderRadius: BorderRadius.circular(20),
      elevation: 3,
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(5, 5, 10, 5),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: badgeColor,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Text(
                  badgeText,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 10.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  address,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.primaryText(context),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
