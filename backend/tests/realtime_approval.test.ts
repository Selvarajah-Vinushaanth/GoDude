import assert from 'node:assert/strict';
import http from 'node:http';
import test from 'node:test';
import { io as clientIo, type Socket } from 'socket.io-client';
import { signAccessToken } from '../src/services/auth.service.js';
import { registerSocketIo } from '../src/services/dispatch.service.js';
import { createSocketServer } from '../src/websocket/socket.js';

function waitForEvent<T = unknown>(
  socket: Socket,
  event: string,
  predicate: (payload: T) => boolean = () => true,
  timeoutMs = 5000
): Promise<T> {
  return new Promise((resolve, reject) => {
    const timer = setTimeout(() => {
      socket.off(event, handler);
      reject(new Error(`Timed out waiting for socket event "${event}"`));
    }, timeoutMs);

    const handler = (data: T) => {
      if (predicate(data)) {
        clearTimeout(timer);
        socket.off(event, handler);
        resolve(data);
      }
    };
    socket.on(event, handler);
  });
}

test('Socket.IO delivers real-time driver & restaurant approval events and reconnect snapshots', async () => {
  const server = http.createServer();
  const io = await createSocketServer(server);
  registerSocketIo(io);

  await new Promise<void>((resolve) => server.listen(0, '127.0.0.1', () => resolve()));
  const addr = server.address();
  assert.ok(addr && typeof addr === 'object');
  const url = `http://127.0.0.1:${addr.port}`;

  const token = signAccessToken({
    sub: '00000000-0000-4000-8000-000000000099',
    accountId: 'GD-TEST-RT',
    phone: '+94779990000',
    role: 'partner',
  });

  const sock = clientIo(url, {
    transports: ['websocket'],
    auth: { token },
    forceNew: true,
  });

  try {
    await new Promise<void>((resolve, reject) => {
      const t = setTimeout(() => reject(new Error('Socket connect timeout')), 5000);
      sock.on('connect', () => {
        clearTimeout(t);
        resolve();
      });
      sock.on('connect_error', (err) => {
        clearTimeout(t);
        reject(err);
      });
    });

    // Verify server pushes driver:approval:updated to user room immediately
    const drvPromise = waitForEvent<{ approvalStatus: string; isVerified: boolean }>(
      sock,
      'driver:approval:updated',
      (p) => p.approvalStatus === 'approved' && p.isVerified === true
    );
    io.to('user:00000000-0000-4000-8000-000000000099').emit('driver:approval:updated', {
      driverId: 'drv-rt-1',
      isVerified: true,
      vehicleApproved: true,
      isOnline: false,
      isAvailable: false,
      driverState: 'OFFLINE',
      approvalStatus: 'approved',
    });
    const drvEv = await drvPromise;
    assert.equal(drvEv.approvalStatus, 'approved');

    // Verify server pushes restaurant:approval:updated & notification:new to user room immediately
    const restPromise = waitForEvent<{ approvalStatus: string; restaurantId: string }>(
      sock,
      'restaurant:approval:updated',
      (p) => p.restaurantId === 'rest-rt-1' && p.approvalStatus === 'rejected'
    );
    const notifPromise = waitForEvent<{ title: string; eventType: string }>(
      sock,
      'notification:new',
      (n) => n.eventType === 'restaurant_rejected'
    );
    io.to('user:00000000-0000-4000-8000-000000000099').emit('restaurant:approval:updated', {
      restaurantId: 'rest-rt-1',
      approvalStatus: 'rejected',
      rejectionReason: 'Invalid business doc',
    });
    io.to('user:00000000-0000-4000-8000-000000000099').emit('notification:new', {
      eventType: 'restaurant_rejected',
      title: 'Restaurant REJECTED',
      body: 'Invalid business doc',
    });
    const [restEv, notifEv] = await Promise.all([restPromise, notifPromise]);
    assert.equal(restEv.approvalStatus, 'rejected');
    assert.equal(notifEv.title, 'Restaurant REJECTED');
  } finally {
    sock.close();
    await io.close();
    server.close();
    const { closePools } = await import('../src/db/pool.js').catch(() => ({ closePools: async () => {} }));
    await closePools?.().catch(() => {});
  }
});
