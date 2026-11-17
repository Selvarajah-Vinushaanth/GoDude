import 'package:socket_io_client/socket_io_client.dart' as io;

import 'app_config.dart';

class SocketService {
  io.Socket? _socket;

  bool get isConnected => _socket?.connected ?? false;

  void connect(
    String accessToken, {
    void Function(Map<String, dynamic> booking)? onBookingStatusUpdated,
    void Function(Map<String, dynamic> telemetry)? onBookingLocationUpdated,
    void Function(Map<String, dynamic> offer)? onDriverRideOffer,
    void Function(Map<String, dynamic> order)? onMerchantOrderNew,
    void Function(Map<String, dynamic> event)? onCatalogUpdated,
    void Function(bool connected)? onConnectionChanged,
  }) {
    disconnect();

    final socket = io.io(
      AppConfig.apiBaseUrl,
      io.OptionBuilder()
          .setTransports(['websocket', 'polling'])
          .setAuth({'token': accessToken})
          .enableAutoConnect()
          .enableReconnection()
          .build(),
    );

    socket.onConnect((_) => onConnectionChanged?.call(true));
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

    socket.on('driver:ride:offer', (data) {
      if (data is Map) {
        onDriverRideOffer?.call(Map<String, dynamic>.from(data));
      }
    });

    socket.on('merchant:order:new', (data) {
      if (data is Map) {
        onMerchantOrderNew?.call(Map<String, dynamic>.from(data));
      }
    });

    socket.on('catalog:updated', (data) {
      if (data is Map) {
        onCatalogUpdated?.call(Map<String, dynamic>.from(data));
      } else {
        onCatalogUpdated?.call({});
      }
    });

    _socket = socket;
  }

  void subscribeToBooking(String bookingId) {
    _socket?.emit('booking:subscribe', {'bookingId': bookingId});
  }

  void unsubscribeFromBooking(String bookingId) {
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

  void disconnect() {
    _socket?.dispose();
    _socket = null;
  }
}
