import { Server as HttpServer } from 'node:http';
import { Server as SocketIOServer, Socket } from 'socket.io';
import { createAdapter } from '@socket.io/redis-adapter';
import { env } from '../config/env.js';
import { getRedis } from '../config/redis.js';
import { query } from '../db/pool.js';
import { verifyAccessToken } from '../services/auth.service.js';
import { getBookingByIdForApi } from '../services/bookings.service.js';
import { mapRestaurantForApi, RestaurantRow } from '../services/food.service.js';
import {
  recordTripGpsPoint,
  registerSocketIo,
} from '../services/dispatch.service.js';
import { registerNotificationIo } from '../services/notification.service.js';
import {
  registerAvailabilityIo,
  UnifiedDriverState,
} from '../services/availability.service.js';
import {
  assertValidGpsCoordinates,
  findNearbyDrivers,
  updateDriverGeoLocation,
} from '../services/geo.service.js';

interface AuthedSocket extends Socket {
  data: {
    userId: string;
    phone: string;
    role?: string;
    driverId?: string;
    vehicleType?: string;
    restaurantId?: string;
  };
}

export async function createSocketServer(httpServer: HttpServer): Promise<SocketIOServer> {
  const io = new SocketIOServer(httpServer, {
    cors: {
      origin: env.corsOrigins === '*' ? '*' : env.corsOrigins.split(','),
      methods: ['GET', 'POST'],
    },
    pingInterval: 20_000,
    pingTimeout: 25_000,
  });

  const redis = getRedis();
  let pubClient: ReturnType<NonNullable<typeof redis>['duplicate']> | null = null;
  let subClient: ReturnType<NonNullable<typeof redis>['duplicate']> | null = null;
  if (redis) {
    try {
      pubClient = redis.duplicate();
      subClient = redis.duplicate();
      await Promise.all([pubClient.connect(), subClient.connect()]);
      io.adapter(createAdapter(pubClient, subClient));
      console.log('[Socket.IO] Redis pub/sub adapter attached');
    } catch (err) {
      console.warn(
        '[Socket.IO] Redis adapter skipped, using single-instance adapter:',
        err instanceof Error ? err.message : err
      );
    }
  }

  const origClose = io.close.bind(io);
  io.close = async (cb?: (err?: Error) => void) => {
    await new Promise<void>((resolve) => origClose(() => resolve()));
    await pubClient?.quit().catch(() => undefined);
    await subClient?.quit().catch(() => undefined);
    cb?.();
  };

  io.use(async (socket, next) => {
    try {
      const rawToken =
        (socket.handshake.auth?.token as string | undefined) ||
        (socket.handshake.headers.authorization?.replace(/^Bearer\s+/i, '') ?? '');

      if (!rawToken) {
        return next(new Error('Unauthorized: missing token'));
      }

      const payload = verifyAccessToken(rawToken);
      socket.data.userId = payload.sub;
      socket.data.phone = payload.phone;
      socket.data.role = payload.role;

      const [dRes, rRes] = await Promise.all([
        query<{ id: string; vehicle_type: string }>(
          'SELECT id, vehicle_type FROM drivers WHERE user_id = $1',
          [payload.sub]
        ),
        query<{ id: string }>(
          'SELECT id FROM restaurants WHERE owner_user_id = $1 LIMIT 1',
          [payload.sub]
        ),
      ]);
      if (dRes.rows[0]) {
        socket.data.driverId = dRes.rows[0].id;
        socket.data.vehicleType = dRes.rows[0].vehicle_type;
      }
      if (rRes.rows[0]) {
        socket.data.restaurantId = rRes.rows[0].id;
      }

      next();
    } catch {
      next(new Error('Unauthorized: invalid token'));
    }
  });

  io.on('connection', (rawSocket) => {
    const socket = rawSocket as AuthedSocket;
    socket.join(`user:${socket.data.userId}`);
    if (socket.data.driverId) {
      socket.join(`driver:${socket.data.driverId}`);
    }
    if (socket.data.restaurantId) {
      socket.join(`restaurant:${socket.data.restaurantId}`);
    }
    if (socket.data.role === 'admin') {
      socket.join('admin:operations');
    }

    // Push latest partner approval/availability snapshots on every connect/reconnect
    // so updates made while disconnected are reconciled immediately without manual refresh.
    const emitPartnerSnapshots = async () => {
      try {
        const [dSnap, rSnap] = await Promise.all([
          query<{
            id: string;
            is_verified: boolean;
            vehicle_approved: boolean;
            is_online: boolean;
            is_available: boolean;
            driver_state: string;
          }>(
            `SELECT id, is_verified, vehicle_approved, is_online, is_available, driver_state
             FROM drivers WHERE user_id = $1 LIMIT 1`,
            [socket.data.userId]
          ),
          query<RestaurantRow>(
            `SELECT * FROM restaurants WHERE owner_user_id = $1 LIMIT 1`,
            [socket.data.userId]
          ),
        ]);

        const drv = dSnap.rows[0];
        if (drv) {
          const isApproved = Boolean(drv.is_verified) && Boolean(drv.vehicle_approved);
          socket.emit('driver:approval:updated', {
            driverId: drv.id,
            isVerified: Boolean(drv.is_verified),
            vehicleApproved: Boolean(drv.vehicle_approved),
            isOnline: Boolean(drv.is_online),
            isAvailable: Boolean(drv.is_available),
            driverState: drv.driver_state,
            approvalStatus: isApproved
              ? 'approved'
              : drv.driver_state === 'UNAVAILABLE'
                ? 'rejected'
                : 'pending',
            reason: null,
            syncedAt: new Date().toISOString(),
          });
        }

        const rest = rSnap.rows[0];
        if (rest) {
          const mapped = mapRestaurantForApi(rest);
          socket.emit('restaurant:approval:updated', {
            reason: 'socket_reconnect_sync',
            restaurantId: mapped.id,
            approvalStatus: mapped.approvalStatus,
            rejectionReason: mapped.rejectionReason,
            isOpen: mapped.isOpen,
            storeStatus: mapped.storeStatus,
            effectiveStatus: mapped.effectiveStatus,
            restaurant: mapped,
          });
        }
      } catch {
        // Non-blocking reconnect reconciliation
      }
    };
    void emitPartnerSnapshots();
    socket.on('partner:sync', () => {
      void emitPartnerSnapshots();
    });

    // Automatically subscribe user to all their active booking rooms on connect/reconnect
    query<{ id: string }>(
      `SELECT b.id
       FROM bookings b
       LEFT JOIN drivers d ON d.id = b.driver_id
       WHERE (b.customer_id = $1 OR d.user_id = $1)
         AND b.status NOT IN ('Completed', 'Delivered', 'Cancelled')`,
      [socket.data.userId]
    )
      .then((res) => {
        for (const r of res.rows) {
          socket.join(`booking:${r.id}`);
        }
      })
      .catch(() => {});

    socket.on('booking:subscribe', async (payload: { bookingId?: string }) => {
      const bookingId = payload?.bookingId?.trim();
      if (!bookingId) return;

      const check = await query<{ id: string }>(
        `SELECT b.id
         FROM bookings b
         LEFT JOIN drivers d ON d.id = b.driver_id
         WHERE b.id = $1 AND (b.customer_id = $2 OR d.user_id = $2)`,
        [bookingId, socket.data.userId]
      );

      if (check.rows[0]) {
        socket.join(`booking:${bookingId}`);
        socket.emit('booking:subscribed', { bookingId });
        const latest = await getBookingByIdForApi(bookingId).catch(() => null);
        if (latest) {
          socket.emit('booking:status:updated', latest);
        }
      }
    });

    socket.on('booking:unsubscribe', (payload: { bookingId?: string }) => {
      if (payload?.bookingId) {
        socket.leave(`booking:${payload.bookingId}`);
      }
    });

    socket.on(
      'nearby:drivers:query',
      async (payload: {
        lat: number;
        lng: number;
        radiusKm?: number;
        vehicleType?: string;
      }) => {
        if (typeof payload?.lat !== 'number' || typeof payload?.lng !== 'number') {
          return;
        }
        const drivers = await findNearbyDrivers({
          lat: payload.lat,
          lng: payload.lng,
          radiusKm: payload.radiusKm ?? 8,
          vehicleType: payload.vehicleType,
        });
        socket.emit('nearby:drivers:snapshot', { drivers });
      }
    );

    socket.on(
      'driver:location:update',
      async (
        payload: {
          lat: number;
          lng: number;
          heading?: number;
          speedKmh?: number;
          accuracyM?: number;
          bookingId?: string;
        },
        ack?: (res: unknown) => void
      ) => {
        try {
          if (
            typeof payload?.lat !== 'number' ||
            typeof payload?.lng !== 'number' ||
            Number.isNaN(payload.lat) ||
            Number.isNaN(payload.lng)
          ) {
            ack?.({ ok: false, error: 'Invalid lat/lng coordinates' });
            return;
          }

          assertValidGpsCoordinates(payload.lat, payload.lng, 'socket GPS');

          let driverId = socket.data.driverId;
          let vehicleType = socket.data.vehicleType;
          if (!driverId) {
            const dRes = await query<{
              id: string;
              vehicle_type: string;
              is_online: boolean;
              is_available: boolean;
              driver_state: UnifiedDriverState;
              active_booking_id: string | null;
            }>(
              'SELECT id, vehicle_type, is_online, is_available, driver_state, active_booking_id FROM drivers WHERE user_id = $1',
              [socket.data.userId]
            );
            if (!dRes.rows[0]) {
              ack?.({ ok: false, error: 'Driver profile not found' });
              return;
            }
            driverId = dRes.rows[0].id;
            vehicleType = dRes.rows[0].vehicle_type;
            socket.data.driverId = driverId;
            socket.data.vehicleType = vehicleType;
            socket.join(`driver:${driverId}`);
          }

          const dState = await query<{
            is_online: boolean;
            is_available: boolean;
            driver_state: UnifiedDriverState;
            active_booking_id: string | null;
          }>(
            'SELECT is_online, is_available, driver_state, active_booking_id FROM drivers WHERE id = $1',
            [driverId]
          );

          await updateDriverGeoLocation({
            driverId,
            vehicleType: vehicleType!,
            lat: payload.lat,
            lng: payload.lng,
            heading: payload.heading ?? 0,
            speedKmh: payload.speedKmh ?? 0,
            accuracyM: payload.accuracyM,
            isOnline: dState.rows[0]?.is_online ?? false,
            isAvailable: dState.rows[0]?.is_available ?? false,
            driverState: dState.rows[0]?.driver_state ?? 'OFFLINE',
            activeBookingId: dState.rows[0]?.active_booking_id ?? null,
          });

          let tripTelemetry = null;
          if (payload.bookingId) {
            tripTelemetry = await recordTripGpsPoint({
              bookingId: payload.bookingId,
              driverId,
              lat: payload.lat,
              lng: payload.lng,
              speedKmh: payload.speedKmh ?? 0,
              heading: payload.heading ?? 0,
              accuracyM: payload.accuracyM ?? 10,
            });
          }

          ack?.({ ok: true, tripTelemetry });
        } catch (err) {
          ack?.({
            ok: false,
            error: err instanceof Error ? err.message : 'Location update failed',
          });
        }
      }
    );
  });

  registerSocketIo(io);
  registerAvailabilityIo(io);
  registerNotificationIo(io);
  return io;
}
