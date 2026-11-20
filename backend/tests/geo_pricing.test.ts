import assert from 'node:assert/strict';
import test from 'node:test';
import {
  calculateHaversineKm,
  decodeGooglePolyline,
  validateGpsBreadcrumb,
} from '../src/services/geo.service.js';
import {
  calculateFlexibleRideFare,
  calculatePointToPointFare,
  calculateReturnTripFare,
  calculateSavingsAllocation,
} from '../src/services/pricing.service.js';
import { normalizeSriLankaPhone } from '../src/services/auth.service.js';

test('normalizeSriLankaPhone normalizes 07X and 947X to +947X', () => {
  assert.equal(normalizeSriLankaPhone('0772489100'), '+94772489100');
  assert.equal(normalizeSriLankaPhone('94772489100'), '+94772489100');
  assert.equal(normalizeSriLankaPhone('+94 77 248 9100'), '+94772489100');
  assert.throws(() => normalizeSriLankaPhone('12345'));
});

test('calculateHaversineKm measures Kollupitiya to WTC accurately (~2.1 km straight line)', () => {
  const dist = calculateHaversineKm(6.9147, 79.8501, 6.9328, 79.8438);
  assert.ok(dist > 1.8 && dist < 2.5, `Expected ~2.1km, got ${dist}`);
});

test('validateGpsBreadcrumb rejects low accuracy and impossible velocity spikes', () => {
  const lowAcc = validateGpsBreadcrumb({
    prevLat: 6.9147,
    prevLng: 79.8501,
    prevTimestampMs: 1000,
    lat: 6.915,
    lng: 79.8502,
    timestampMs: 5000,
    accuracyM: 120,
  });
  assert.equal(lowAcc.accepted, false);

  // Teleporting ~20km in 2 seconds
  const spike = validateGpsBreadcrumb({
    prevLat: 6.9147,
    prevLng: 79.8501,
    prevTimestampMs: 1000,
    lat: 7.1,
    lng: 79.8501,
    timestampMs: 3000,
    accuracyM: 8,
  });
  assert.equal(spike.accepted, false);

  // Valid ~110m movement over 12 seconds (~33 km/h)
  const valid = validateGpsBreadcrumb({
    prevLat: 6.9147,
    prevLng: 79.8501,
    prevTimestampMs: 1000,
    lat: 6.9157,
    lng: 79.8501,
    timestampMs: 13000,
    accuracyM: 8,
  });
  assert.equal(valid.accepted, true);
  assert.ok(valid.incrementalKm > 0.09 && valid.incrementalKm < 0.13);
});

test('pricing calculations match exact 10% savings rules', () => {
  const tuktuk = {
    id: 'tuktuk',
    name: 'Three-Wheeler',
    sinhala_tamil_sub: '',
    description: '',
    capacity: '',
    base_fare_lkr: 160,
    per_km_rate_lkr: 95,
    per_min_wait_lkr: 12,
    parcel_handling_fee_lkr: 80,
    eta_mins: 4,
    surge_multiplier: 1,
  };

  const p2p = calculatePointToPointFare(tuktuk, 4.0, true);
  // 160 + (3 * 95) = 445 ride + 80 parcel = 525; 10% of 445 = 45
  assert.equal(p2p.subtotalLKR, 445);
  assert.equal(p2p.parcelHandlingFeeLKR, 80);
  assert.equal(p2p.totalFareLKR, 525);
  assert.equal(p2p.savingsAllocationLKR, 45);

  const flex = calculateFlexibleRideFare(tuktuk, 3.0, 180);
  // 160 + 285 + (3 * 12) = 481
  assert.equal(flex.runningTotalLKR, 481);
  assert.equal(flex.estimatedSavingsLKR, 48);

  const sav = calculateSavingsAllocation(1000);
  assert.equal(sav.savingsCreditLKR, 100);

  // Return trip fare calculates outbound (4.0 km) and return (6.0 km) legs independently
  // Outbound: 160 + (3 * 95) = 445
  // Return: 160 + (5 * 95) = 635
  // Total: 445 + 635 = 1080 (not simply 2 * 445 = 890)
  const retFare = calculateReturnTripFare(tuktuk, 4.0, 6.0);
  assert.equal(retFare.outboundDistanceKm, 4.0);
  assert.equal(retFare.returnDistanceKm, 6.0);
  assert.equal(retFare.totalDistanceKm, 10.0);
  assert.equal(retFare.outboundFareLKR, 445);
  assert.equal(retFare.returnFareLKR, 635);
  assert.equal(retFare.totalFareLKR, 1080);
  assert.equal(retFare.savingsAllocationLKR, 108);

  // Wait-and-return with 15 min wait (15 * 12 = 180) and configured 12% savings
  const waitRet = calculateReturnTripFare(tuktuk, 4.0, 6.0, null, 15, 12);
  assert.equal(waitRet.waitMinutes, 15);
  assert.equal(waitRet.waitFeeLKR, 180);
  assert.equal(waitRet.totalFareLKR, 1260);
  assert.equal(waitRet.savingsAllocationLKR, Math.round(1260 * 0.12));

  // Delivery fee configurable savings (no extra service fees altered)
  const delSav10 = calculateSavingsAllocation(300, 10);
  assert.equal(delSav10.savingsCreditLKR, 30);
  const delSav15 = calculateSavingsAllocation(300, 15);
  assert.equal(delSav15.savingsCreditLKR, 45);
});

test('decodeGooglePolyline decodes standard Google Maps Routes API polylines', () => {
  const pts = decodeGooglePolyline('_p~iF~ps|U_ulLnnqC_mqNvxq`@');
  assert.equal(pts.length, 3);
  assert.ok(Math.abs(pts[0].lat - 38.5) < 0.001);
  assert.ok(Math.abs(pts[0].lng - -120.2) < 0.001);
  assert.ok(Math.abs(pts[2].lat - 43.252) < 0.001);
  assert.ok(Math.abs(pts[2].lng - -126.453) < 0.001);
});
