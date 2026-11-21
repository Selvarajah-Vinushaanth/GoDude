import 'package:flutter/material.dart';
import '../theme/app_theme.dart';

class ConfirmationLineItem {
  final String title;
  final String? subtitle;
  final String amountText;
  final bool isDiscount;

  const ConfirmationLineItem({
    required this.title,
    this.subtitle,
    required this.amountText,
    this.isDiscount = false,
  });
}

class ConfirmationDetailRow {
  final IconData icon;
  final Color iconColor;
  final String label;
  final String value;
  final String? subtitle;

  const ConfirmationDetailRow({
    required this.icon,
    required this.iconColor,
    required this.label,
    required this.value,
    this.subtitle,
  });
}

/// Shared PickMe-style booking confirmation step used across
/// Food Delivery, Parcel Delivery, and Ride Booking before creating a booking.
class BookingConfirmationScreen extends StatefulWidget {
  final String serviceLabel;
  final Color accentColor;
  final IconData serviceIcon;
  final String headline;
  final String? subheadline;
  final List<ConfirmationDetailRow> routeAndDetailRows;
  final List<ConfirmationLineItem>? itemRows;
  final List<ConfirmationLineItem> fareRows;
  final String totalLabel;
  final String totalAmountText;
  final String paymentMethod;
  final String? savingsPreviewText;
  final String? errorText;
  final bool isSubmitting;
  final VoidCallback onGoBack;
  final Future<void> Function() onConfirmBooking;

  const BookingConfirmationScreen({
    super.key,
    required this.serviceLabel,
    required this.accentColor,
    required this.serviceIcon,
    required this.headline,
    this.subheadline,
    required this.routeAndDetailRows,
    this.itemRows,
    required this.fareRows,
    this.totalLabel = 'Total Payable',
    required this.totalAmountText,
    required this.paymentMethod,
    this.savingsPreviewText,
    this.errorText,
    this.isSubmitting = false,
    required this.onGoBack,
    required this.onConfirmBooking,
  });

  @override
  State<BookingConfirmationScreen> createState() =>
      _BookingConfirmationScreenState();
}

class _BookingConfirmationScreenState extends State<BookingConfirmationScreen> {
  bool _localTapLock = false;

  bool get _busy => widget.isSubmitting || _localTapLock;

  Future<void> _handleConfirmTap() async {
    if (_busy) return;
    setState(() => _localTapLock = true);
    try {
      await widget.onConfirmBooking();
    } finally {
      if (mounted) {
        setState(() => _localTapLock = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Positioned.fill(
      child: PopScope(
        canPop: !_busy,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop && !_busy) {
            widget.onGoBack();
          }
        },
        child: Material(
          color: Theme.of(context).scaffoldBackgroundColor,
          elevation: 8,
          child: SafeArea(
            child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Header
              Container(
                padding: const EdgeInsets.fromLTRB(12, 10, 16, 12),
                decoration: BoxDecoration(
                  color: AppTheme.cardSurface(context),
                  border: Border(
                    bottom: BorderSide(color: AppTheme.subtleBorder(context)),
                  ),
                ),
                child: Row(
                  children: [
                    IconButton(
                      key: const ValueKey('confirmation_header_back_btn'),
                      onPressed: _busy ? null : widget.onGoBack,
                      icon: const Icon(Icons.arrow_back_rounded),
                      tooltip: 'Go Back / Edit',
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 5),
                      decoration: BoxDecoration(
                        color: widget.accentColor.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(widget.serviceIcon,
                              size: 14, color: widget.accentColor),
                          const SizedBox(width: 6),
                          Text(
                            widget.serviceLabel,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w800,
                              color: widget.accentColor,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'Confirm Booking',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w900,
                          color: AppTheme.primaryText(context),
                        ),
                      ),
                    ),
                  ],
                ),
              ),

              // Scrollable Summary Body
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Title banner card
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: AppTheme.cardSurface(context),
                          borderRadius: BorderRadius.circular(18),
                          border:
                              Border.all(color: AppTheme.subtleBorder(context)),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              widget.headline,
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w900,
                                color: AppTheme.primaryText(context),
                              ),
                            ),
                            if (widget.subheadline != null &&
                                widget.subheadline!.trim().isNotEmpty) ...[
                              const SizedBox(height: 4),
                              Text(
                                widget.subheadline!,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: AppTheme.secondaryText(context),
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),

                      const SizedBox(height: 12),

                      // Locations & Service Details
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: AppTheme.cardSurface(context),
                          borderRadius: BorderRadius.circular(18),
                          border:
                              Border.all(color: AppTheme.subtleBorder(context)),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'TRIP & SERVICE DETAILS',
                              style: TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w900,
                                letterSpacing: 0.6,
                                color: AppTheme.mutedText(context),
                              ),
                            ),
                            const SizedBox(height: 10),
                            for (int i = 0;
                                i < widget.routeAndDetailRows.length;
                                i++) ...[
                              _buildDetailRow(
                                  context, widget.routeAndDetailRows[i]),
                              if (i < widget.routeAndDetailRows.length - 1)
                                Divider(
                                  height: 16,
                                  color: AppTheme.subtleBorder(context),
                                ),
                            ],
                          ],
                        ),
                      ),

                      if (widget.itemRows != null &&
                          widget.itemRows!.isNotEmpty) ...[
                        const SizedBox(height: 12),
                        Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: AppTheme.cardSurface(context),
                            borderRadius: BorderRadius.circular(18),
                            border: Border.all(
                                color: AppTheme.subtleBorder(context)),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'ORDER ITEMS (${widget.itemRows!.length})',
                                style: TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w900,
                                  letterSpacing: 0.6,
                                  color: AppTheme.mutedText(context),
                                ),
                              ),
                              const SizedBox(height: 10),
                              for (int i = 0;
                                  i < widget.itemRows!.length;
                                  i++) ...[
                                _buildLineItem(context, widget.itemRows![i]),
                                if (i < widget.itemRows!.length - 1)
                                  const SizedBox(height: 8),
                              ],
                            ],
                          ),
                        ),
                      ],

                      const SizedBox(height: 12),

                      // Payment & Price Breakdown
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: AppTheme.cardSurface(context),
                          borderRadius: BorderRadius.circular(18),
                          border:
                              Border.all(color: AppTheme.subtleBorder(context)),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    'PAYMENT & FARE SUMMARY',
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w900,
                                      letterSpacing: 0.6,
                                      color: AppTheme.mutedText(context),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Flexible(
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 8, vertical: 3),
                                    decoration: BoxDecoration(
                                      color: AppTheme.chipSurface(context),
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: Text(
                                      widget.paymentMethod,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.w800,
                                        color: AppTheme.primaryText(context),
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 10),
                            for (final row in widget.fareRows) ...[
                              _buildLineItem(context, row),
                              const SizedBox(height: 6),
                            ],
                            Divider(
                              height: 16,
                              color: AppTheme.subtleBorder(context),
                            ),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Expanded(
                                  child: Text(
                                    widget.totalLabel,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w900,
                                      color: AppTheme.primaryText(context),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  widget.totalAmountText,
                                  style: TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w900,
                                    color: widget.accentColor,
                                  ),
                                ),
                              ],
                            ),
                            if (widget.savingsPreviewText != null) ...[
                              const SizedBox(height: 10),
                              Container(
                                width: double.infinity,
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 10, vertical: 8),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFFFF7ED),
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Row(
                                  children: [
                                    const Icon(Icons.savings_rounded,
                                        size: 16,
                                        color: AppTheme.savingsOrange),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        widget.savingsPreviewText!,
                                        style: const TextStyle(
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w800,
                                          color: AppTheme.savingsOrange,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),

                      if (widget.errorText != null &&
                          widget.errorText!.trim().isNotEmpty) ...[
                        const SizedBox(height: 12),
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: const Color(0xFFFEF2F2),
                            borderRadius: BorderRadius.circular(12),
                            border:
                                Border.all(color: const Color(0xFFFCA5A5)),
                          ),
                          child: Text(
                            widget.errorText!,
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

              // Bottom Action Bar: Go Back / Edit & Confirm Booking
              Material(
                color: AppTheme.cardSurface(context),
                elevation: 10,
                child: Container(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                  decoration: BoxDecoration(
                    border: Border(
                      top: BorderSide(color: AppTheme.subtleBorder(context)),
                    ),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        flex: 2,
                        child: OutlinedButton(
                          key: const ValueKey('confirm_screen_go_back_btn'),
                          onPressed: _busy ? null : widget.onGoBack,
                          style: OutlinedButton.styleFrom(
                            padding: const EdgeInsets.symmetric(vertical: 14),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                          ),
                          child: const Text(
                            'Go Back / Edit',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        flex: 3,
                        child: ElevatedButton(
                          key: const ValueKey('confirm_booking_submit_btn'),
                          onPressed: _busy ? null : _handleConfirmTap,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: widget.accentColor,
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(vertical: 14),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                          ),
                          child: _busy
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    color: Colors.white,
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Text(
                                  'Confirm Booking',
                                  style: TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w900,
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
        ),
        ),
      ),
    );
  }

  Widget _buildDetailRow(BuildContext context, ConfirmationDetailRow row) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 30,
          height: 30,
          decoration: BoxDecoration(
            color: row.iconColor.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(8),
          ),
          alignment: Alignment.center,
          child: Icon(row.icon, size: 16, color: row.iconColor),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                row.label,
                style: TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w700,
                  color: AppTheme.mutedText(context),
                ),
              ),
              const SizedBox(height: 2),
              Text(
                row.value,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w800,
                  color: AppTheme.primaryText(context),
                ),
              ),
              if (row.subtitle != null && row.subtitle!.trim().isNotEmpty) ...[
                const SizedBox(height: 2),
                Text(
                  row.subtitle!,
                  style: TextStyle(
                    fontSize: 11,
                    color: AppTheme.secondaryText(context),
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildLineItem(BuildContext context, ConfirmationLineItem item) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                item.title,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: AppTheme.primaryText(context),
                ),
              ),
              if (item.subtitle != null && item.subtitle!.trim().isNotEmpty)
                Text(
                  item.subtitle!,
                  style: TextStyle(
                    fontSize: 11,
                    color: AppTheme.secondaryText(context),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        Text(
          item.amountText,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w800,
            color: item.isDiscount
                ? AppTheme.foodGreen
                : AppTheme.primaryText(context),
          ),
        ),
      ],
    );
  }
}
