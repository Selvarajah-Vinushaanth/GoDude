import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../components/visual_assets.dart';
import '../services/api_client.dart';
import '../theme/app_theme.dart';
import '../components/glass_ui.dart';
import '../types/godude.dart';
import '../utils/calculations.dart';

class ActivityView extends StatefulWidget {
  final List<ActivityBooking> bookings;
  final SriLankaLocation? currentLocation;
  final ApiClient? apiClient;
  final ValueChanged<String> onCancelBooking;
  final Future<void> Function(String bookingId)? onRetryDispatch;
  final void Function(String bookingId, int rating)? onRateBooking;
  final void Function(String bookingId, int rating, {int? restaurantRating})?
  onRateFoodBooking;
  final ValueChanged<ActivityBooking>? onReorderFoodOrder;
  final ValueChanged<ActivityBooking>? onRebookParcelOrder;
  final ValueChanged<ActivityBooking>? onOrderCreated;
  final Future<void> Function()? onRefreshBookings;
  final Function(ActiveServiceView service) onBookNewService;
  final bool isPartnerMode;

  const ActivityView({
    super.key,
    required this.bookings,
    this.currentLocation,
    this.apiClient,
    required this.onCancelBooking,
    this.onRetryDispatch,
    this.onRateBooking,
    this.onRateFoodBooking,
    this.onReorderFoodOrder,
    this.onRebookParcelOrder,
    this.onOrderCreated,
    this.onRefreshBookings,
    required this.onBookNewService,
    this.isPartnerMode = false,
  });

  @override
  State<ActivityView> createState() => _ActivityViewState();
}

class _ActivityViewState extends State<ActivityView> {
  String _filter = 'all'; // 'all' | 'active' | 'completed' | 'cancelled'
  String? _contactToast;
  final Map<String, int> _selectedRestaurantRatings = {};
  final Map<String, Map<String, dynamic>> _parcelOtpCache = {};
  final Set<String> _sharingBookingIds = {};

  Future<void> _shareLiveTrackingLink(ActivityBooking booking) async {
    final api = widget.apiClient;
    if (api == null) return;
    setState(() => _sharingBookingIds.add(booking.id));
    try {
      final res = await api.createBookingShareLink(booking.id);
      final shareUrl = res['shareUrl'] as String? ?? '';
      if (shareUrl.isEmpty || !mounted) return;
      await Clipboard.setData(ClipboardData(text: shareUrl));
      if (!mounted) return;
      setState(() => _contactToast = 'Share link copied: $shareUrl');
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Share link copied to clipboard!'),
          duration: Duration(seconds: 2),
        ),
      );
    } catch (e) {
      if (mounted) {
        setState(() => _contactToast = e.toString());
      }
    } finally {
      if (mounted) {
        setState(() => _sharingBookingIds.remove(booking.id));
      }
    }
  }

  Future<void> _loadParcelOtps(String bookingId) async {
    final api = widget.apiClient;
    if (api == null) return;
    try {
      final codes = await api.fetchParcelSecurityCodes(bookingId);
      if (mounted) {
        setState(() => _parcelOtpCache[bookingId] = codes);
      }
    } catch (e) {
      if (mounted) {
        setState(() => _contactToast = e.toString());
      }
    }
  }

  bool _isBookingActive(ActivityBooking b) {
    return b.status != 'Delivered' &&
        b.status != 'Completed' &&
        b.status != 'Cancelled' &&
        b.status != 'Returned to Sender';
  }

  int _effectiveProgressStep(ActivityBooking b) {
    switch (b.status) {
      case 'Searching':
        return math.max(b.progressStep, 1);
      case 'Confirmed':
      case 'Preparing':
      case 'Ready for Pickup':
        return math.max(b.progressStep, 2);
      case 'Rider Assigned':
      case 'Arrived':
        return math.max(b.progressStep, 3);
      case 'On the Way':
      case 'Waiting for Return':
      case 'Return Scheduled':
        return math.max(b.progressStep, 4);
      case 'Completed':
      case 'Delivered':
        return 5;
      default:
        return b.progressStep;
    }
  }

  String _inferBookingCity(ActivityBooking b, String? fallbackCity) {
    final text = '${b.pickupAddress} ${b.destinationAddress}'.toLowerCase();
    const knownCities = [
      'Jaffna',
      'Nallur',
      'Colombo',
      'Kandy',
      'Galle',
      'Negombo',
      'Kurunegala',
      'Batticaloa',
      'Anuradhapura',
      'Matara',
    ];
    for (final c in knownCities) {
      if (text.contains(c.toLowerCase())) return c;
    }
    if (b.pickupLat != null && b.pickupLat! > 9.3) return 'Jaffna';
    return fallbackCity?.isNotEmpty == true ? fallbackCity! : 'Sri Lanka';
  }

  @override
  Widget build(BuildContext context) {
    final seenIds = <String>{};
    final uniqueBookings = <ActivityBooking>[];
    for (final b in widget.bookings) {
      if (widget.isPartnerMode && _isBookingActive(b)) {
        // Active trips are managed in Driver / Restaurant Console; History shows finished trips only
        continue;
      }
      if (seenIds.add(b.id)) {
        uniqueBookings.add(b);
      }
    }

    final activeCount = uniqueBookings.where(_isBookingActive).length;
    final effectiveFilter = (widget.isPartnerMode && _filter == 'active')
        ? 'all'
        : _filter;

    final filtered = uniqueBookings.where((b) {
      if (effectiveFilter == 'active') return _isBookingActive(b);
      if (effectiveFilter == 'completed') {
        return b.status == 'Delivered' || b.status == 'Completed';
      }
      if (effectiveFilter == 'cancelled') return b.status == 'Cancelled';
      return true;
    }).toList();

    return SingleChildScrollView(
      padding: const EdgeInsets.only(bottom: 120),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          GlassHeroHeader(
            glowColor: AppTheme.skyBlue,
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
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
                            widget.isPartnerMode
                                ? 'Partner Trip History'
                                : 'Activity Hub',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 18,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                          Text(
                            widget.isPartnerMode
                                ? 'Completed & cancelled rides, parcels & deliveries'
                                : 'Live food deliveries, passenger rides & courier parcels',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: AppTheme.skyBlue,
                              fontSize: 11,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (widget.onRefreshBookings != null)
                          IconButton(
                            tooltip: 'Refresh Live Status',
                            onPressed: () => widget.onRefreshBookings!(),
                            icon: const Icon(
                              Icons.refresh,
                              color: AppTheme.skyBlue,
                              size: 20,
                            ),
                          ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xFFFACC15)
                                .withValues(alpha: 0.2),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: const Color(0xFFFACC15)
                                  .withValues(alpha: 0.4),
                            ),
                          ),
                          child: Text(
                            widget.isPartnerMode
                                ? '${uniqueBookings.length} Trips'
                                : '$activeCount Active',
                            style: const TextStyle(
                              color: AppTheme.foodYellow,
                              fontSize: 11,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Container(
                  padding: const EdgeInsets.all(4),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.25),
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Row(
                    children: [
                      _buildFilterTab('all', 'All (${uniqueBookings.length})'),
                      if (!widget.isPartnerMode)
                        _buildFilterTab('active', 'Active ($activeCount)'),
                      _buildFilterTab('completed', 'Done'),
                      _buildFilterTab('cancelled', 'Cancelled'),
                    ],
                  ),
                ),
              ],
            ),
          ),

          if (_contactToast != null)
            Container(
              margin: const EdgeInsets.all(12),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              decoration: BoxDecoration(
                color: AppTheme.darkNavy,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: AppTheme.skyBlue),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Text(
                      _contactToast!,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  IconButton(
                    constraints: const BoxConstraints(),
                    padding: EdgeInsets.zero,
                    icon: const Icon(
                      Icons.close,
                      size: 16,
                      color: Colors.white70,
                    ),
                    onPressed: () => setState(() => _contactToast = null),
                  ),
                ],
              ),
            ),

          Padding(
            padding: const EdgeInsets.all(16.0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (filtered.isEmpty) ...[
                  Container(
                    padding: const EdgeInsets.all(28),
                    decoration: BoxDecoration(
                      color: AppTheme.cardSurface(context),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: AppTheme.subtleBorder(context)),
                    ),
                    alignment: Alignment.center,
                    child: Column(
                      children: [
                        const Icon(
                          Icons.assignment_outlined,
                          size: 40,
                          color: AppTheme.slate400,
                        ),
                        const SizedBox(height: 10),
                        Text(
                          'No bookings found under this filter',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.bold,
                            color: AppTheme.primaryText(context),
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          widget.isPartnerMode
                              ? 'Your completed and cancelled partner trips will appear here.'
                              : 'Your live ride and food delivery history will appear here.',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 11,
                            color: AppTheme.mutedText(context),
                          ),
                        ),
                        if (!widget.isPartnerMode) ...[
                          const SizedBox(height: 16),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              ElevatedButton(
                                onPressed: () => widget.onBookNewService(
                                  ActiveServiceView.foods,
                                ),
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: AppTheme.foodGreen,
                                  foregroundColor: Colors.white,
                                ),
                                child: const Text('Order Food'),
                              ),
                              const SizedBox(width: 10),
                              ElevatedButton(
                                onPressed: () => widget.onBookNewService(
                                  ActiveServiceView.pickdrop,
                                ),
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: AppTheme.primaryBlue,
                                  foregroundColor: Colors.white,
                                ),
                                child: const Text('Book Ride'),
                              ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                ] else ...[
                  ListView.separated(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    itemCount: filtered.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 14),
                    itemBuilder: (context, idx) {
                      final b = filtered[idx];
                      final isActive = _isBookingActive(b);
                      final loc = widget.currentLocation;
                      final inferredCity = _inferBookingCity(b, loc?.city);
                      final originPin =
                          b.pickupLat != null && b.pickupLng != null
                          ? SriLankaLocation(
                              id: 'pickup-${b.id}',
                              name: b.pickupAddress,
                              area: loc?.area ?? inferredCity,
                              city: inferredCity,
                              address: b.pickupAddress,
                              lat: b.pickupLat!,
                              lng: b.pickupLng!,
                            )
                          : loc;
                      final destPin = b.destLat != null && b.destLng != null
                          ? SriLankaLocation(
                              id: 'dest-${b.id}',
                              name: b.destinationAddress,
                              area: loc?.area ?? inferredCity,
                              city: inferredCity,
                              address: b.destinationAddress,
                              lat: b.destLat!,
                              lng: b.destLng!,
                            )
                          : null;

                      final driverPos =
                          b.driverOrRider?.lat != null &&
                              b.driverOrRider?.lng != null
                          ? LatLngCoord(
                              lat: b.driverOrRider!.lat!,
                              lng: b.driverOrRider!.lng!,
                            )
                          : null;

                      return Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: AppTheme.cardSurface(context),
                          borderRadius: BorderRadius.circular(22),
                          border: Border.all(
                            color: isActive
                                ? AppTheme.primaryBlue.withValues(alpha: 0.5)
                                : AppTheme.subtleBorder(context),
                          ),
                          boxShadow: const [
                            BoxShadow(
                              color: Color(0x06000000),
                              blurRadius: 10,
                              offset: Offset(0, 3),
                            ),
                          ],
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(
                                  child: Wrap(
                                    spacing: 6,
                                    runSpacing: 4,
                                    crossAxisAlignment:
                                        WrapCrossAlignment.center,
                                    children: [
                                      _buildServiceBadge(b.serviceType),
                                      if (b.isReturnTrip)
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 7,
                                            vertical: 2,
                                          ),
                                          decoration: BoxDecoration(
                                            color: AppTheme.primaryBlue
                                                .withValues(alpha: 0.14),
                                            borderRadius: BorderRadius.circular(
                                              8,
                                            ),
                                          ),
                                          child: const Text(
                                            '⇄ Return Trip',
                                            style: TextStyle(
                                              fontSize: 10,
                                              fontWeight: FontWeight.w900,
                                              color: AppTheme.primaryBlue,
                                            ),
                                          ),
                                        ),
                                      Text(
                                        b.id,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.bold,
                                          color: AppTheme.mutedText(context),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 8),
                                _buildStatusBadge(b.status),
                              ],
                            ),
                            const SizedBox(height: 10),
                            Text(
                              b.title,
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w900,
                                color: AppTheme.primaryText(context),
                              ),
                            ),
                            Text(
                              '${b.subtitle} · ${b.createdAt}',
                              style: TextStyle(
                                fontSize: 11,
                                color: AppTheme.secondaryText(context),
                              ),
                            ),
                            const SizedBox(height: 10),
                            Container(
                              padding: const EdgeInsets.all(10),
                              decoration: BoxDecoration(
                                color: AppTheme.softSurface(context),
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Column(
                                children: [
                                  Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      const Icon(
                                        Icons.circle,
                                        size: 10,
                                        color: AppTheme.deepSky,
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: Text(
                                          b.pickupAddress,
                                          style: TextStyle(
                                            fontSize: 11,
                                            color: AppTheme.secondaryText(
                                              context,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 6),
                                  Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      const Icon(
                                        Icons.location_on,
                                        size: 12,
                                        color: AppTheme.savingsOrange,
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: Text(
                                          b.destinationAddress,
                                          style: const TextStyle(
                                            fontSize: 11,
                                            color: AppTheme.slate700,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                  if (b.isReturnTrip) ...[
                                    const Divider(height: 12),
                                    Row(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        const Icon(
                                          Icons.u_turn_left_rounded,
                                          size: 13,
                                          color: AppTheme.primaryBlue,
                                        ),
                                        const SizedBox(width: 8),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                'Return Leg: ${b.returnPickupAddress ?? b.destinationAddress} → ${b.returnDestinationAddress ?? b.pickupAddress}',
                                                style: TextStyle(
                                                  fontSize: 11,
                                                  fontWeight: FontWeight.w700,
                                                  color: AppTheme.primaryText(
                                                    context,
                                                  ),
                                                ),
                                              ),
                                              Text(
                                                'Outbound: ${b.outboundDistanceKm.toStringAsFixed(1)} km (LKR ${formatLKR(b.outboundFareLKR)}) · Return: ${b.returnDistanceKm.toStringAsFixed(1)} km (LKR ${formatLKR(b.returnFareLKR)})',
                                                style: TextStyle(
                                                  fontSize: 10,
                                                  color: AppTheme.mutedText(
                                                    context,
                                                  ),
                                                ),
                                              ),
                                              Text(
                                                '${b.returnMode == 'scheduled_return' ? 'Scheduled Return' : 'Wait & Return'} · Active Leg: ${b.currentLeg.toUpperCase()}${b.waitSeconds > 0
                                                    ? " · Waited ${(b.waitSeconds ~/ 60)}m ${b.waitSeconds % 60}s (LKR ${formatLKR(b.waitFeeLKR)})"
                                                    : b.status == 'Waiting for Return' && b.waitStartedAt != null
                                                    ? " · Driver Waiting Timer Active (LKR ${b.perMinWaitLKR}/min)"
                                                    : ""}',
                                                style: const TextStyle(
                                                  fontSize: 10,
                                                  fontWeight: FontWeight.bold,
                                                  color: AppTheme.primaryBlue,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ],
                                    ),
                                  ],
                                ],
                              ),
                            ),

                            if (b.serviceType == 'Parcel Delivery' &&
                                b.parcelDetails != null) ...[
                              const SizedBox(height: 10),
                              Container(
                                padding: const EdgeInsets.all(10),
                                decoration: BoxDecoration(
                                  color: AppTheme.softSurface(context),
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(
                                    color: AppTheme.subtleBorder(context),
                                  ),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'Parcel: ${b.parcelDetails!['parcelCount']}x · ${b.parcelDetails!['weightKg']} kg',
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w800,
                                        color: AppTheme.primaryText(context),
                                      ),
                                    ),
                                    const SizedBox(height: 3),
                                    Text(
                                      'Sender: ${b.parcelDetails!['senderName']} (${b.parcelDetails!['senderPhone']})',
                                      style: TextStyle(
                                        fontSize: 10,
                                        color: AppTheme.secondaryText(context),
                                      ),
                                    ),
                                    Text(
                                      'Recipient: ${b.parcelDetails!['recipientName']} (${b.parcelDetails!['recipientPhone']})',
                                      style: TextStyle(
                                        fontSize: 10,
                                        color: AppTheme.secondaryText(context),
                                      ),
                                    ),
                                    if (b.parcelDetails!['failureReason'] !=
                                        null)
                                      Padding(
                                        padding: const EdgeInsets.only(top: 4),
                                        child: Text(
                                          'Delivery Note: ${b.parcelDetails!['failureReason']}',
                                          style: const TextStyle(
                                            fontSize: 10,
                                            fontWeight: FontWeight.bold,
                                            color: Colors.red,
                                          ),
                                        ),
                                      ),
                                    if (isActive &&
                                        !widget.isPartnerMode &&
                                        widget.apiClient != null) ...[
                                      const SizedBox(height: 6),
                                      if (_parcelOtpCache[b.id] != null)
                                        Text(
                                          'Pickup OTP: ${_parcelOtpCache[b.id]!['pickupOtp']}  ·  Delivery OTP: ${_parcelOtpCache[b.id]!['deliveryOtp']}',
                                          style: const TextStyle(
                                            fontSize: 11,
                                            fontWeight: FontWeight.w900,
                                            color: AppTheme.primaryBlue,
                                          ),
                                        )
                                      else
                                        TextButton.icon(
                                          onPressed: () =>
                                              _loadParcelOtps(b.id),
                                          icon: const Icon(
                                            Icons.lock_outline,
                                            size: 14,
                                          ),
                                          label: const Text(
                                            'View Pickup & Delivery OTPs',
                                            style: TextStyle(fontSize: 11),
                                          ),
                                        ),
                                    ],
                                  ],
                                ),
                              ),
                            ],

                            if (b.serviceType == 'Food Delivery' &&
                                b.foodLineItems.isNotEmpty) ...[
                              const SizedBox(height: 10),
                              Container(
                                padding: const EdgeInsets.all(10),
                                decoration: BoxDecoration(
                                  color: AppTheme.softSurface(context),
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(
                                    color: AppTheme.subtleBorder(context),
                                  ),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'Order Items',
                                      style: TextStyle(
                                        fontSize: 10,
                                        fontWeight: FontWeight.w800,
                                        color: AppTheme.mutedText(context),
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    ...b.foodLineItems.map((line) {
                                      final qty =
                                          (line['quantity'] as num?)?.toInt() ??
                                          1;
                                      final name =
                                          line['name'] as String? ?? 'Item';
                                      final portion =
                                          line['portion'] as String? ??
                                          'Regular';
                                      final addonNames =
                                          (line['addonNames']
                                                      as List<dynamic>? ??
                                                  [])
                                              .map((e) => e.toString())
                                              .toList();
                                      final lineTotal =
                                          (line['lineTotalLKR'] as num?)
                                              ?.toInt() ??
                                          0;
                                      return Padding(
                                        padding: const EdgeInsets.only(
                                          bottom: 2,
                                        ),
                                        child: Text(
                                          '${qty}x $name ($portion)${addonNames.isNotEmpty ? " + ${addonNames.join(", ")}" : ""} · LKR ${formatLKR(lineTotal)}',
                                          style: TextStyle(
                                            fontSize: 11,
                                            color: AppTheme.primaryText(
                                              context,
                                            ),
                                          ),
                                        ),
                                      );
                                    }),
                                    if (b.estimatedPrepMins > 0) ...[
                                      const SizedBox(height: 2),
                                      Text(
                                        'Kitchen Prep Estimate: ~${b.estimatedPrepMins} mins',
                                        style: const TextStyle(
                                          fontSize: 10,
                                          fontWeight: FontWeight.w600,
                                          color: AppTheme.foodGreen,
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ],

                            if (isActive && !widget.isPartnerMode) ...[
                              if (originPin != null) ...[
                                const SizedBox(height: 12),
                                LiveRouteMap(
                                  origin: originPin,
                                  destination: destPin,
                                  vehicleType: parseVehicleTypeId(
                                    b.vehicleType ?? 'tuktuk',
                                  ),
                                  distanceKm: b.distanceKm,
                                  etaMins: b.etaMins,
                                  isFlexibleMode: b.bookingMode == 'flexible',
                                  isTripActive: b.status == 'On the Way',
                                  routePolyline: b.routePolyline,
                                  returnPolyline: b.isReturnTrip
                                      ? b.returnRoutePolyline
                                      : const [],
                                  liveDriverPosition: driverPos,
                                  progressPercent:
                                      (_effectiveProgressStep(b) / 5.0) * 100.0,
                                ),
                              ],
                              const SizedBox(height: 12),
                              _buildStepProgress(_effectiveProgressStep(b)),
                              const SizedBox(height: 12),
                              if (b.driverOrRider != null) ...[
                                Container(
                                  margin: const EdgeInsets.only(bottom: 8),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 8,
                                  ),
                                  decoration: BoxDecoration(
                                    color: b.status == 'Arrived'
                                        ? const Color(0xFFDCFCE7)
                                        : AppTheme.brandSoftMint,
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: Row(
                                    children: [
                                      Icon(
                                        b.status == 'Arrived'
                                            ? Icons.where_to_vote
                                            : b.status == 'On the Way'
                                            ? Icons.navigation
                                            : Icons.directions_car,
                                        size: 16,
                                        color: b.status == 'Arrived'
                                            ? const Color(0xFF15803D)
                                            : AppTheme.brandTeal,
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: Text(
                                          b.serviceType == 'Food Delivery'
                                              ? (b.status == 'Arrived'
                                                    ? 'Rider Arrived at Restaurant · Picking up your food'
                                                    : b.status == 'On the Way'
                                                    ? 'Food Picked Up · On the way to you (ETA ~${b.etaMins} min)'
                                                    : 'Rider Assigned · Heading to restaurant (ETA ~${b.etaMins} min)')
                                              : (b.status == 'Arrived'
                                                    ? 'Driver Arrived at Pickup! Please meet your driver.'
                                                    : b.status == 'On the Way'
                                                    ? 'Trip In Progress · Heading to destination (ETA ~${b.etaMins} min)'
                                                    : 'Driver Assigned · Heading to pickup (ETA ~${b.etaMins} min)'),
                                          style: TextStyle(
                                            fontSize: 11,
                                            fontWeight: FontWeight.w800,
                                            color: b.status == 'Arrived'
                                                ? const Color(0xFF15803D)
                                                : AppTheme.brandDeepTeal,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                Container(
                                  padding: const EdgeInsets.all(10),
                                  decoration: BoxDecoration(
                                    color: AppTheme.isDark(context)
                                        ? AppTheme.brandTeal.withValues(
                                            alpha: 0.18,
                                          )
                                        : AppTheme.brandSoftMint,
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(
                                      color: AppTheme.isDark(context)
                                          ? AppTheme.brandTeal.withValues(
                                              alpha: 0.35,
                                            )
                                          : const Color(0xFFAEE2E6),
                                    ),
                                  ),
                                  child: Row(
                                    mainAxisAlignment:
                                        MainAxisAlignment.spaceBetween,
                                    children: [
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              '${b.driverOrRider!.name} (${b.driverOrRider!.rating} ★)',
                                              style: TextStyle(
                                                fontSize: 12,
                                                fontWeight: FontWeight.bold,
                                                color: AppTheme.primaryText(
                                                  context,
                                                ),
                                              ),
                                            ),
                                            Text(
                                              '${b.driverOrRider!.vehicleName} · ${b.driverOrRider!.plateNumber}',
                                              style: TextStyle(
                                                fontSize: 10,
                                                color: AppTheme.secondaryText(
                                                  context,
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      IconButton(
                                        icon: const Icon(
                                          Icons.phone,
                                          size: 18,
                                          color: AppTheme.primaryBlue,
                                        ),
                                        onPressed: () {
                                          setState(() {
                                            _contactToast =
                                                'Driver phone: ${b.driverOrRider!.phone}';
                                          });
                                        },
                                      ),
                                    ],
                                  ),
                                ),
                              ] else ...[
                                Container(
                                  padding: const EdgeInsets.all(10),
                                  decoration: BoxDecoration(
                                    color: b.noDriverReason != null
                                        ? const Color(0xFFFFEDD5)
                                        : const Color(0xFFFEF3C7),
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(
                                      color: b.noDriverReason != null
                                          ? const Color(0xFFFDBA74)
                                          : const Color(0xFFFDE68A),
                                    ),
                                  ),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      Text(
                                        b.noDriverReason ??
                                            (b.serviceType == 'Food Delivery' &&
                                                    b.status == 'Confirmed'
                                                ? 'Waiting for restaurant to accept order...'
                                                : b.searchRadiusKm != null &&
                                                      b.searchRadiusKm! > 0
                                                ? 'Searching eligible drivers within ${b.searchRadiusKm!.toStringAsFixed(0)} km via WebSocket...'
                                                : b.serviceType ==
                                                      'Food Delivery'
                                                ? 'Restaurant ${b.status.toLowerCase()} · Matching nearby delivery rider...'
                                                : 'Dispatching via WebSocket to nearby eligible drivers...'),
                                        style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.bold,
                                          color: b.noDriverReason != null
                                              ? const Color(0xFF9A3412)
                                              : const Color(0xFF92400E),
                                        ),
                                      ),
                                      if (b.noDriverReason != null &&
                                          widget.onRetryDispatch != null) ...[
                                        const SizedBox(height: 8),
                                        ElevatedButton.icon(
                                          onPressed: () =>
                                              widget.onRetryDispatch!(b.id),
                                          icon: const Icon(
                                            Icons.refresh,
                                            size: 14,
                                          ),
                                          label: const Text(
                                            'Retry Driver Search',
                                            style: TextStyle(
                                              fontSize: 11,
                                              fontWeight: FontWeight.bold,
                                            ),
                                          ),
                                          style: ElevatedButton.styleFrom(
                                            backgroundColor:
                                                AppTheme.primaryBlue,
                                            foregroundColor: Colors.white,
                                            padding: const EdgeInsets.symmetric(
                                              vertical: 8,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                              ],
                              if (!widget.isPartnerMode &&
                                  widget.apiClient != null &&
                                  b.serviceType != 'Food Delivery') ...[
                                const SizedBox(height: 10),
                                OutlinedButton.icon(
                                  key: ValueKey('share_live_link_${b.id}'),
                                  onPressed: _sharingBookingIds.contains(b.id)
                                      ? null
                                      : () => _shareLiveTrackingLink(b),
                                  icon: _sharingBookingIds.contains(b.id)
                                      ? const SizedBox(
                                          width: 14,
                                          height: 14,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                          ),
                                        )
                                      : const Icon(
                                          Icons.copy_rounded,
                                          size: 16,
                                        ),
                                  label: const Text(
                                    'Copy Share Link',
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: AppTheme.primaryBlue,
                                    side: const BorderSide(
                                      color: AppTheme.primaryBlue,
                                    ),
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 10,
                                    ),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                  ),
                                ),
                              ],
                              if (!((b.serviceType == 'Food Delivery' &&
                                      b.status == 'On the Way') ||
                                  (b.serviceType == 'Parcel Delivery' &&
                                      [
                                        'On the Way',
                                        'Delivery Failed',
                                        'Return Initiated',
                                        'Returned to Sender',
                                      ].contains(b.status)))) ...[
                                const SizedBox(height: 10),
                                OutlinedButton(
                                  onPressed: () => widget.onCancelBooking(b.id),
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: Colors.red,
                                    side: const BorderSide(color: Colors.red),
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 10,
                                    ),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                  ),
                                  child: const Text(
                                    'Cancel & Refund',
                                    style: TextStyle(fontSize: 11),
                                  ),
                                ),
                              ],
                            ],

                            if ((b.status == 'Completed' ||
                                    b.status == 'Delivered') &&
                                !widget.isPartnerMode &&
                                b.customerRating == null &&
                                (widget.onRateBooking != null ||
                                    widget.onRateFoodBooking != null)) ...[
                              const SizedBox(height: 10),
                              if (b.serviceType == 'Food Delivery') ...[
                                Row(
                                  mainAxisAlignment:
                                      MainAxisAlignment.spaceBetween,
                                  children: [
                                    const Text(
                                      'Rate Food & Kitchen:',
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                    Row(
                                      children: List.generate(5, (starIdx) {
                                        final stars = starIdx + 1;
                                        final picked =
                                            _selectedRestaurantRatings[b.id] ??
                                            0;
                                        return InkWell(
                                          onTap: () => setState(() {
                                            _selectedRestaurantRatings[b.id] =
                                                stars;
                                          }),
                                          child: Padding(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 3,
                                            ),
                                            child: Icon(
                                              stars <= picked
                                                  ? Icons.star
                                                  : Icons.star_border,
                                              size: 20,
                                              color: AppTheme.foodYellow,
                                            ),
                                          ),
                                        );
                                      }),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 6),
                              ],
                              Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  Text(
                                    b.serviceType == 'Food Delivery'
                                        ? 'Rate Delivery Rider:'
                                        : 'Rate Trip:',
                                    style: const TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                  Row(
                                    children: List.generate(5, (starIdx) {
                                      final stars = starIdx + 1;
                                      return InkWell(
                                        onTap: () {
                                          if (b.serviceType ==
                                                  'Food Delivery' &&
                                              widget.onRateFoodBooking !=
                                                  null) {
                                            widget.onRateFoodBooking!(
                                              b.id,
                                              stars,
                                              restaurantRating:
                                                  _selectedRestaurantRatings[b
                                                      .id] ??
                                                  stars,
                                            );
                                          } else {
                                            widget.onRateBooking?.call(
                                              b.id,
                                              stars,
                                            );
                                          }
                                        },
                                        child: const Padding(
                                          padding: EdgeInsets.symmetric(
                                            horizontal: 3,
                                          ),
                                          child: Icon(
                                            Icons.star_border,
                                            size: 20,
                                            color: AppTheme.foodYellow,
                                          ),
                                        ),
                                      );
                                    }),
                                  ),
                                ],
                              ),
                            ],

                            if ((b.status == 'Delivered' ||
                                    b.status == 'Completed') &&
                                !widget.isPartnerMode &&
                                b.serviceType == 'Food Delivery' &&
                                (widget.onReorderFoodOrder != null ||
                                    widget.apiClient != null)) ...[
                              const SizedBox(height: 10),
                              OutlinedButton.icon(
                                onPressed: () => _handleOrderAgainPressed(b),
                                icon: const Icon(Icons.replay, size: 15),
                                label: const Text('Order Again'),
                              ),
                            ],
                            if ((b.status == 'Delivered' ||
                                    b.status == 'Returned to Sender') &&
                                !widget.isPartnerMode &&
                                b.serviceType == 'Parcel Delivery' &&
                                (widget.onRebookParcelOrder != null ||
                                    widget.apiClient != null)) ...[
                              const SizedBox(height: 10),
                              OutlinedButton.icon(
                                onPressed: () => _handleOrderAgainPressed(b),
                                icon: const Icon(
                                  Icons.local_shipping_outlined,
                                  size: 15,
                                ),
                                label: const Text('Rebook Parcel'),
                              ),
                            ],

                            const SizedBox(height: 10),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Expanded(
                                  child: Text(
                                    widget.isPartnerMode
                                        ? 'Trip Fare: LKR ${formatLKR(b.totalPaidLKR)}'
                                        : 'Total Paid: LKR ${formatLKR(b.totalPaidLKR)}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w900,
                                      color: AppTheme.primaryText(context),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                if (widget.isPartnerMode)
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 3,
                                    ),
                                    decoration: BoxDecoration(
                                      color: AppTheme.chipSurface(context),
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: Text(
                                      '${b.distanceKm.toStringAsFixed(1)} km · ${b.paymentMethod}',
                                      style: TextStyle(
                                        fontSize: 10,
                                        fontWeight: FontWeight.bold,
                                        color: AppTheme.secondaryText(context),
                                      ),
                                    ),
                                  )
                                else
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 3,
                                    ),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFFFFF7ED),
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: Text(
                                      '+LKR ${b.savingsEarnedLKR} Saved',
                                      style: const TextStyle(
                                        fontSize: 10,
                                        fontWeight: FontWeight.bold,
                                        color: AppTheme.savingsOrange,
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFilterTab(String id, String label) {
    final isSel = _filter == id;
    return Expanded(
      child: InkWell(
        onTap: () => setState(() => _filter = id),
        borderRadius: BorderRadius.circular(12),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 6),
          decoration: BoxDecoration(
            color: isSel ? AppTheme.primaryBlue : Colors.transparent,
            borderRadius: BorderRadius.circular(12),
          ),
          alignment: Alignment.center,
          child: Text(
            label,
            style: TextStyle(
              color: isSel ? Colors.white : AppTheme.slate300,
              fontSize: 11,
              fontWeight: FontWeight.bold,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildServiceBadge(String serviceType) {
    Color bg = const Color(0xFFDCFCE7);
    Color fg = const Color(0xFF166534);

    if (serviceType == 'Ride Booking' || serviceType == 'Flexible Ride') {
      bg = AppTheme.brandSoftMint;
      fg = AppTheme.brandDeepTeal;
    } else if (serviceType == 'Parcel Delivery') {
      bg = const Color(0xFFFEF3C7);
      fg = const Color(0xFF92400E);
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        serviceType,
        style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: fg),
      ),
    );
  }

  Future<void> _handleOrderAgainPressed(ActivityBooking b) async {
    final api = widget.apiClient;
    if (api == null || !api.hasSession) {
      if (b.serviceType == 'Food Delivery') {
        widget.onReorderFoodOrder?.call(b);
      } else {
        widget.onRebookParcelOrder?.call(b);
      }
      return;
    }

    try {
      if (b.serviceType == 'Food Delivery') {
        final preview = await api.previewFoodReorder(
          b.id,
          deliveryLat: b.destLat ?? widget.currentLocation?.lat,
          deliveryLng: b.destLng ?? widget.currentLocation?.lng,
          deliveryAddress: b.destinationAddress,
        );
        if (!mounted) return;
        await _showFoodReorderConfirmDialog(b, preview, api);
      } else if (b.serviceType == 'Parcel Delivery') {
        final preview = await api.previewParcelReorder(b.id);
        if (!mounted) return;
        await _showParcelReorderConfirmDialog(b, preview, api);
      }
    } catch (e) {
      if (!mounted) return;
      setState(
        () => _contactToast = e.toString().replaceFirst('Exception: ', ''),
      );
      if (b.serviceType == 'Food Delivery') {
        widget.onReorderFoodOrder?.call(b);
      } else {
        widget.onRebookParcelOrder?.call(b);
      }
    }
  }

  Future<void> _showFoodReorderConfirmDialog(
    ActivityBooking original,
    Map<String, dynamic> preview,
    ApiClient api,
  ) async {
    final rest = Map<String, dynamic>.from(preview['restaurant'] as Map? ?? {});
    final items = (preview['items'] as List<dynamic>? ?? [])
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
    final warnings = (preview['warnings'] as List<dynamic>? ?? [])
        .map((e) => e.toString())
        .toList();
    final estimate = preview['estimate'] is Map
        ? Map<String, dynamic>.from(preview['estimate'] as Map)
        : null;
    final canPlace = preview['canPlaceOrder'] == true && estimate != null;
    final addrCtrl = TextEditingController(
      text:
          preview['deliveryAddress'] as String? ?? original.destinationAddress,
    );
    bool submitting = false;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => AlertDialog(
          title: Text('Order Again · ${rest['name'] ?? original.title}'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (warnings.isNotEmpty)
                  Container(
                    margin: const EdgeInsets.only(bottom: 10),
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFEF3C7),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      warnings.join('\n'),
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                        color: Color(0xFF92400E),
                      ),
                    ),
                  ),
                ...items.map(
                  (it) => Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Text(
                      '${it['quantity']}x ${it['foodName']} (${it['portion']}) · LKR ${formatLKR((it['currentUnitPriceLKR'] as num?) ?? 0)}',
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: addrCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Delivery Address',
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                  style: const TextStyle(fontSize: 12),
                ),
                if (estimate != null) ...[
                  const SizedBox(height: 10),
                  Text(
                    'Subtotal: LKR ${formatLKR((estimate['subtotalLKR'] as num?) ?? 0)} · Delivery: LKR ${formatLKR((estimate['deliveryFeeLKR'] as num?) ?? 0)}',
                    style: const TextStyle(fontSize: 11),
                  ),
                  Text(
                    'Total: LKR ${formatLKR((estimate['finalPayableLKR'] as num?) ?? 0)} (+LKR ${formatLKR((estimate['savingsCreditLKR'] as num?) ?? 0)} Savings)',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w900,
                      color: AppTheme.foodGreen,
                    ),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            if (widget.onReorderFoodOrder != null)
              TextButton(
                onPressed: submitting
                    ? null
                    : () {
                        Navigator.of(ctx).pop();
                        widget.onReorderFoodOrder!(original);
                      },
                child: const Text('Edit in Cart'),
              ),
            TextButton(
              onPressed: submitting ? null : () => Navigator.of(ctx).pop(),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              onPressed: (!canPlace || submitting)
                  ? null
                  : () async {
                      setModalState(() => submitting = true);
                      try {
                        final created = await api.placeFoodOrder(
                          restaurantId: rest['id'] as String,
                          deliveryAddress: addrCtrl.text.trim(),
                          deliveryLat: (preview['deliveryLat'] as num?)
                              ?.toDouble(),
                          deliveryLng: (preview['deliveryLng'] as num?)
                              ?.toDouble(),
                          paymentMethod:
                              preview['paymentMethod'] as String? ??
                              original.paymentMethod,
                          idempotencyKey:
                              'reorder-${original.id}-${DateTime.now().microsecondsSinceEpoch}',
                          cartItems: items
                              .map(
                                (it) => CartItem(
                                  cartItemId: '${it['foodItemId']}-reorder',
                                  foodItem: FoodItem(
                                    id: it['foodItemId'] as String,
                                    restaurantId: rest['id'] as String,
                                    name: it['foodName'] as String,
                                    category: '',
                                    description: '',
                                    priceLKR:
                                        ((it['currentUnitPriceLKR'] as num?) ??
                                                0)
                                            .toInt(),
                                    largePriceDeltaLKR: 0,
                                    prepTimeMins: 20,
                                    calories: 400,
                                    illustrationType: 'rice',
                                    availableAddons: const [],
                                  ),
                                  restaurantId: rest['id'] as String,
                                  restaurantName: rest['name'] as String? ?? '',
                                  quantity: ((it['quantity'] as num?) ?? 1)
                                      .toInt(),
                                  portion:
                                      it['portion'] as String? ?? 'Regular',
                                  spiceLevel:
                                      it['spiceLevel'] as String? ??
                                      'Medium Spicy',
                                  selectedAddons:
                                      (it['addons'] as List<dynamic>? ?? [])
                                          .map(
                                            (a) =>
                                                FoodCustomizationOption.fromJson(
                                                  Map<String, dynamic>.from(
                                                    a as Map,
                                                  ),
                                                ),
                                          )
                                          .toList(),
                                  specialInstructions:
                                      it['specialInstructions'] as String? ??
                                      '',
                                  unitTotalLKR:
                                      ((it['currentUnitPriceLKR'] as num?) ?? 0)
                                          .toInt(),
                                ),
                              )
                              .toList(),
                        );
                        if (!ctx.mounted) return;
                        Navigator.of(ctx).pop();
                        widget.onOrderCreated?.call(created);
                        if (widget.onRefreshBookings != null) {
                          await widget.onRefreshBookings!();
                        }
                        if (mounted) {
                          setState(
                            () => _contactToast =
                                'Order ${created.id} placed cleanly!',
                          );
                        }
                      } catch (e) {
                        if (ctx.mounted) {
                          setModalState(() => submitting = false);
                        }
                        if (mounted) {
                          setState(
                            () => _contactToast = e.toString().replaceFirst(
                              'Exception: ',
                              '',
                            ),
                          );
                        }
                      }
                    },
              child: Text(submitting ? 'Placing...' : 'Confirm Order'),
            ),
          ],
        ),
      ),
    );
    addrCtrl.dispose();
  }

  Future<void> _showParcelReorderConfirmDialog(
    ActivityBooking original,
    Map<String, dynamic> preview,
    ApiClient api,
  ) async {
    final tpl = Map<String, dynamic>.from(
      preview['parcelTemplate'] as Map? ?? {},
    );
    final est = preview['estimate'] is Map
        ? Map<String, dynamic>.from(preview['estimate'] as Map)
        : null;
    final selEst = est?['selectedEstimate'] is Map
        ? Map<String, dynamic>.from(est!['selectedEstimate'] as Map)
        : null;
    final warnings = (preview['warnings'] as List<dynamic>? ?? [])
        .map((e) => e.toString())
        .toList();
    final canPlace = preview['canPlaceOrder'] == true && selEst != null;
    bool submitting = false;

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => AlertDialog(
          title: const Text('Rebook Parcel Delivery'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (warnings.isNotEmpty)
                  Container(
                    margin: const EdgeInsets.only(bottom: 10),
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFEF3C7),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      warnings.join('\n'),
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                        color: Color(0xFF92400E),
                      ),
                    ),
                  ),
                Text(
                  '${tpl['parcelCount']}x · ${tpl['weightKg']} kg',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'From: ${tpl['pickupAddress']}\nTo: ${tpl['destinationAddress']}',
                  style: const TextStyle(fontSize: 11),
                ),
                const SizedBox(height: 6),
                Text(
                  'Recipient: ${tpl['recipientName']} (${tpl['recipientPhone']})',
                  style: const TextStyle(fontSize: 11),
                ),
                if (selEst != null) ...[
                  const SizedBox(height: 8),
                  Text(
                    'Total Fare: LKR ${formatLKR((selEst['totalFareLKR'] as num?) ?? 0)} (+LKR ${formatLKR((selEst['savingsCreditLKR'] as num?) ?? 0)} Savings)',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w900,
                      color: AppTheme.primaryBlue,
                    ),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            if (widget.onRebookParcelOrder != null)
              TextButton(
                onPressed: submitting
                    ? null
                    : () {
                        Navigator.of(ctx).pop();
                        widget.onRebookParcelOrder!(original);
                      },
                child: const Text('Edit Details'),
              ),
            TextButton(
              onPressed: submitting ? null : () => Navigator.of(ctx).pop(),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              onPressed: (!canPlace || submitting)
                  ? null
                  : () async {
                      setModalState(() => submitting = true);
                      try {
                        final res = await api.createParcelBooking(
                          vehicleType: parseVehicleTypeId(
                            tpl['vehicleType'] as String? ?? 'tuk',
                          ),
                          senderName: tpl['senderName'] as String,
                          senderPhone: tpl['senderPhone'] as String,
                          pickupAddress: tpl['pickupAddress'] as String,
                          pickupLat: (tpl['pickupLat'] as num).toDouble(),
                          pickupLng: (tpl['pickupLng'] as num).toDouble(),
                          recipientName: tpl['recipientName'] as String,
                          recipientPhone: tpl['recipientPhone'] as String,
                          destinationAddress:
                              tpl['destinationAddress'] as String,
                          destLat: (tpl['destLat'] as num).toDouble(),
                          destLng: (tpl['destLng'] as num).toDouble(),
                          parcelCount: ((tpl['parcelCount'] as num?) ?? 1)
                              .toInt(),
                          weightKg: (tpl['weightKg'] as num).toDouble(),
                          paymentMethod:
                              tpl['paymentMethod'] as String? ??
                              original.paymentMethod,
                          idempotencyKey:
                              'rebook-${original.id}-${DateTime.now().microsecondsSinceEpoch}',
                        );
                        final created = ActivityBooking.fromJson(
                          Map<String, dynamic>.from(res['booking'] as Map),
                        );
                        if (!ctx.mounted) return;
                        Navigator.of(ctx).pop();
                        widget.onOrderCreated?.call(created);
                        if (widget.onRefreshBookings != null) {
                          await widget.onRefreshBookings!();
                        }
                        if (mounted) {
                          setState(
                            () => _contactToast =
                                'Parcel ${created.id} rebooked & dispatched!',
                          );
                        }
                      } catch (e) {
                        if (ctx.mounted) {
                          setModalState(() => submitting = false);
                        }
                        if (mounted) {
                          setState(
                            () => _contactToast = e.toString().replaceFirst(
                              'Exception: ',
                              '',
                            ),
                          );
                        }
                      }
                    },
              child: Text(submitting ? 'Dispatching...' : 'Confirm & Dispatch'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildStatusBadge(String status) {
    Color bg = const Color(0xFFFEF3C7);
    Color fg = const Color(0xFFB45309);

    if (status == 'Delivered' || status == 'Completed') {
      bg = const Color(0xFFDCFCE7);
      fg = const Color(0xFF15803D);
    } else if (status == 'Cancelled') {
      bg = const Color(0xFFFEE2E2);
      fg = const Color(0xFFB91C1C);
    } else if (status == 'On the Way' || status == 'Rider Assigned') {
      bg = AppTheme.brandSoftMint;
      fg = AppTheme.brandTealDark;
    } else if (status == 'Arrived') {
      bg = const Color(0xFFCCFBF1);
      fg = const Color(0xFF0F766E);
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        status,
        style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: fg),
      ),
    );
  }

  Widget _buildStepProgress(int step) {
    final stepLabels = [
      'Searching',
      'Preparing',
      'Assigned',
      'On the Way',
      'Done',
    ];

    return Row(
      children: List.generate(5, (idx) {
        final isPassed = (idx + 1) <= step;
        return Expanded(
          child: Column(
            children: [
              Container(
                height: 4,
                margin: const EdgeInsets.symmetric(horizontal: 2),
                decoration: BoxDecoration(
                  color: isPassed ? AppTheme.primaryBlue : AppTheme.slate200,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              const SizedBox(height: 4),
              Text(
                stepLabels[idx],
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 8,
                  fontWeight: isPassed ? FontWeight.bold : FontWeight.normal,
                  color: isPassed ? AppTheme.primaryBlue : AppTheme.slate400,
                ),
              ),
            ],
          ),
        );
      }),
    );
  }
}
