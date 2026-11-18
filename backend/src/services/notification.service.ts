import { Server as SocketIOServer } from 'socket.io';
import { query, PoolClient } from '../db/pool.js';

let notificationIo: SocketIOServer | null = null;

export function registerNotificationIo(io: SocketIOServer) {
  notificationIo = io;
}

export async function notifyUser(
  params: {
    userId: string;
    bookingId?: string | null;
    roleTarget: 'customer' | 'merchant' | 'driver' | 'admin';
    eventType: string;
    title: string;
    body: string;
    data?: Record<string, unknown>;
    deduplicate?: boolean;
  },
  client?: PoolClient
): Promise<void> {
  const exec = client ? client.query.bind(client) : query;
  try {
    let insertedRow: Record<string, unknown> | undefined;
    if (params.deduplicate && params.bookingId) {
      const res = await exec(
        `INSERT INTO notifications (user_id, booking_id, role_target, event_type, title, body, data)
         VALUES ($1, $2, $3, $4, $5, $6, $7::jsonb)
         ON CONFLICT (user_id, booking_id, event_type) WHERE booking_id IS NOT NULL
         DO NOTHING
         RETURNING id, user_id, booking_id, role_target, event_type, title, body, data, is_read, created_at`,
        [
          params.userId,
          params.bookingId,
          params.roleTarget,
          params.eventType,
          params.title,
          params.body,
          JSON.stringify(params.data ?? {}),
        ]
      );
      insertedRow = res.rows[0];
    } else {
      const res = await exec(
        `INSERT INTO notifications (user_id, booking_id, role_target, event_type, title, body, data)
         VALUES ($1, $2, $3, $4, $5, $6, $7::jsonb)
         ON CONFLICT (user_id, booking_id, event_type) WHERE booking_id IS NOT NULL
         DO UPDATE SET title = EXCLUDED.title, body = EXCLUDED.body, data = EXCLUDED.data, is_read = FALSE, created_at = NOW()
         RETURNING id, user_id, booking_id, role_target, event_type, title, body, data, is_read, created_at`,
        [
          params.userId,
          params.bookingId ?? null,
          params.roleTarget,
          params.eventType,
          params.title,
          params.body,
          JSON.stringify(params.data ?? {}),
        ]
      );
      insertedRow = res.rows[0];
    }

    if (insertedRow && notificationIo) {
      notificationIo.to(`user:${params.userId}`).emit('notification:new', {
        id: insertedRow.id,
        bookingId: insertedRow.booking_id,
        roleTarget: insertedRow.role_target,
        eventType: insertedRow.event_type,
        title: insertedRow.title,
        body: insertedRow.body,
        data: insertedRow.data,
        isRead: Boolean(insertedRow.is_read),
        createdAt: insertedRow.created_at,
      });
    }
  } catch (err) {
    console.warn('[Notifications] Persist/emit warning:', err);
  }
}

export async function notifyRestaurantOwner(
  params: {
    restaurantId: string;
    bookingId?: string | null;
    eventType: string;
    title: string;
    body: string;
    data?: Record<string, unknown>;
  },
  client?: PoolClient
): Promise<void> {
  const exec = client ? client.query.bind(client) : query;
  const rRes = await exec<{ owner_user_id: string | null }>(
    'SELECT owner_user_id FROM restaurants WHERE id = $1 LIMIT 1',
    [params.restaurantId]
  );
  const ownerId = rRes.rows[0]?.owner_user_id;
  if (!ownerId) return;

  await notifyUser(
    {
      userId: ownerId,
      bookingId: params.bookingId,
      roleTarget: 'merchant',
      eventType: params.eventType,
      title: params.title,
      body: params.body,
      data: { restaurantId: params.restaurantId, ...(params.data ?? {}) },
    },
    client
  );
}
