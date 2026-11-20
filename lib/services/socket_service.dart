import 'package:socket_io_client/socket_io_client.dart' as io;

import 'app_config.dart';

class SocketService {
  io.Socket? _socket;
  final Set<String> _subscribedBookingIds = <String>{};

  bool get isConnected => _socket?.connected ?? false;

  void connect(
    String accessToken, {
    void Function(Map<String, dynamic> booking)? onBookingStatusUpdated,
    void Function(Map<String, dynamic> telemetry)? onBookingLocationUpdated,
    void Function(Map<String, dynamic> requested)? onBookingDriverRequested,
    void Function(Map<String, dynamic> unavailable)? onDriverUnavailable,
    void Function(Map<String, dynamic> offer)? onDriverRideOffer,
    void Function(Map<String, dynamic> closed)? onDriverRideOfferClosed,
    void Function(Map<String, dynamic> order)? onMerchantOrderNew,
    void Function(Map<String, dynamic> order)? onMerchantOrderUpdated,
    void Function(Map<String, dynamic> notification)? onNotificationNew,
    void Function(Map<String, dynamic> event)? onCatalogUpdated,
    void Function(Map<String, dynamic> event)? onRestaurantAvailabilityUpdated,
    void Function(Map<String, dynamic> event)? onRestaurantApprovalUpdated,
    void Function(Map<String, dynamic> event)? onDriverApprovalUpdated,
    void Function(Map<String, dynamic> event)? onDriverAvailabilityUpdated,
    void Function(bool connected)? onConnectionChanged,
  }) {
    disconnect(clearSubscriptions: false);

    final socket = io.io(
      AppConfig.apiBaseUrl,
      io.OptionBuilder()
          .setTransports(['websocket', 'polling'])
          .setAuth({'token': accessToken})
          .enableForceNew()
          .enableForceNewConnection()
          .enableAutoConnect()
          .enableReconnection()
          .build(),
    );

    socket.onConnect((_) {
      for (final bookingId in _subscribedBookingIds) {
        socket.emit('booking:subscribe', {'bookingId': bookingId});
      }
      onConnectionChanged?.call(true);
    });
    socket.onDisconnect((_) => onConnectionChanged?.call(false));

    socket.on('booking:status:updated', (data) {
      if (data is Map) {
        onBookingStatusUpdated?.call(Map<String, dynamic>.from(data));
      }
    });

    socket.on('booking:location:updated', (data) {
      if (data is Map) {
        onBookingLocationUpdated?.call(Map<String, dynamic>.from(data));
      }
    });

    socket.on('booking:driver:requested', (data) {
      if (data is Map) {
        onBookingDriverRequested?.call(Map<String, dynamic>.from(data));
      }
    });

    socket.on('driver:unavailable', (data) {
      if (data is Map) {
        onDriverUnavailable?.call(Map<String, dynamic>.from(data));
      }
    });

    socket.on('driver:ride:offer', (data) {
      if (data is Map) {
        onDriverRideOffer?.call(Map<String, dynamic>.from(data));
      }
    });

    socket.on('driver:ride:offer:closed', (data) {
      if (data is Map) {
        onDriverRideOfferClosed?.call(Map<String, dynamic>.from(data));
      }
    });

    socket.on('merchant:order:new', (data) {
      if (data is Map) {
        onMerchantOrderNew?.call(Map<String, dynamic>.from(data));
      }
    });

    socket.on('merchant:order:updated', (data) {
      if (data is Map) {
        onMerchantOrderUpdated?.call(Map<String, dynamic>.from(data));
      }
    });

    socket.on('notification:new', (data) {
      if (data is Map) {
        onNotificationNew?.call(Map<String, dynamic>.from(data));
      }
    });

    socket.on('catalog:updated', (data) {
      if (data is Map) {
        onCatalogUpdated?.call(Map<String, dynamic>.from(data));
      } else {
        onCatalogUpdated?.call({});
      }
    });

    socket.on('restaurant:availability:updated', (data) {
      if (data is Map) {
        onRestaurantAvailabilityUpdated?.call(Map<String, dynamic>.from(data));
      }
    });

    socket.on('restaurant:approval:updated', (data) {
      if (data is Map) {
        onRestaurantApprovalUpdated?.call(Map<String, dynamic>.from(data));
      }
    });

    socket.on('driver:approval:updated', (data) {
      if (data is Map) {
        onDriverApprovalUpdated?.call(Map<String, dynamic>.from(data));
      }
    });

    socket.on('driver:availability:updated', (data) {
      if (data is Map) {
        onDriverAvailabilityUpdated?.call(Map<String, dynamic>.from(data));
      }
    });

    _socket = socket;
  }

  void requestPartnerSync() {
    _socket?.emit('partner:sync');
  }

  void subscribeToBooking(String bookingId) {
    if (bookingId.trim().isEmpty) return;
    _subscribedBookingIds.add(bookingId);
    _socket?.emit('booking:subscribe', {'bookingId': bookingId});
  }

  void unsubscribeFromBooking(String bookingId) {
    _subscribedBookingIds.remove(bookingId);
    _socket?.emit('booking:unsubscribe', {'bookingId': bookingId});
  }

  void emitDriverLocation({
    required double lat,
    required double lng,
    double heading = 0,
    double speedKmh = 0,
    double accuracyM = 10,
    String? bookingId,
    void Function(dynamic ack)? onAck,
  }) {
    _socket?.emitWithAck('driver:location:update', {
      'lat': lat,
      'lng': lng,
      'heading': heading,
      'speedKmh': speedKmh,
      'accuracyM': accuracyM,
      'bookingId': ?bookingId,
    }, ack: onAck);
  }

  void disconnect({bool clearSubscriptions = true}) {
    if (clearSubscriptions) {
      _subscribedBookingIds.clear();
    }
    _socket?.dispose();
    _socket = null;
  }
}
