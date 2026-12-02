export interface VehicleTierRow {
  id: string;
  name: string;
  sinhala_tamil_sub: string;
  description: string;
  capacity: string;
  base_fare_lkr: number;
  per_km_rate_lkr: number;
  per_min_wait_lkr: number;
  parcel_handling_fee_lkr: number;
  eta_mins: number;
  surge_multiplier: string | number;
}

export interface PromoOfferRow {
  id: string;
  promo_code: string;
  discount_label: string;
  min_spend_lkr: number;
  max_discount_lkr: number;
  valid_until: string;
  approval_status?: string | null;
  max_redemptions?: number | null;
  redemption_count?: number | null;
  radius_km?: number | string | null;
  lat?: number | string | null;
  lng?: number | string | null;
}

function offerHaversineKm(lat1: number, lng1: number, lat2: number, lng2: number): number {
  const R = 6371;
  const dLat = ((lat2 - lat1) * Math.PI) / 180;
  const dLng = ((lng2 - lng1) * Math.PI) / 180;
  const a =
    Math.sin(dLat / 2) * Math.sin(dLat / 2) +
    Math.cos((lat1 * Math.PI) / 180) *
      Math.cos((lat2 * Math.PI) / 180) *
      Math.sin(dLng / 2) *
      Math.sin(dLng / 2);
  return R * 2 * Math.atan2(Math.sqrt(a), Math.sqrt(1 - a));
}

export function assertPromoOfferEligible(
  offer: PromoOfferRow,
  coords?: { lat?: number | null; lng?: number | null }
): void {
  const status = String(offer.approval_status ?? 'approved').toLowerCase();
  if (status === 'rejected') {
    throw new Error(`Promo code "${offer.promo_code}" was rejected and is no longer active.`);
  }
  if (status !== 'approved') {
    throw new Error(`Promo code "${offer.promo_code}" is pending admin approval.`);
  }
  if (isPromoOfferExpired(offer.valid_until)) {
    throw new Error(`Promo code "${offer.promo_code}" has expired.`);
  }
  if (
    offer.max_redemptions !== null &&
    offer.max_redemptions !== undefined &&
    Number(offer.redemption_count ?? 0) >= Number(offer.max_redemptions)
  ) {
    throw new Error(
      `Promo code "${offer.promo_code}" was limited to the first ${offer.max_redemptions} customers and is now fully claimed.`
    );
  }
  if (
    coords?.lat !== null &&
    coords?.lat !== undefined &&
    coords?.lng !== null &&
    coords?.lng !== undefined &&
    Number.isFinite(coords.lat) &&
    Number.isFinite(coords.lng) &&
    offer.lat !== null &&
    offer.lat !== undefined &&
    offer.lng !== null &&
    offer.lng !== undefined
  ) {
    const distKm = offerHaversineKm(
      coords.lat,
      coords.lng,
      Number(offer.lat),
      Number(offer.lng)
    );
    const radiusKm = Number(offer.radius_km ?? 15);
    if (distKm > radiusKm) {
      throw new Error(
        `Promo code "${offer.promo_code}" is only valid within ${radiusKm} km of the offer area (${distKm.toFixed(1)} km away).`
      );
    }
  }
}

export function calculateSavingsAllocation(
  eligibleAmountLKR: number,
  savingsPct = 10
): {
  eligibleAmountLKR: number;
  savingsCreditLKR: number;
  remainingSettlementLKR: number;
} {
  const cleanEligible = Math.max(0, Math.round(eligibleAmountLKR));
  const cleanPct = Math.max(0, Math.min(100, Number.isFinite(savingsPct) ? savingsPct : 10));
  const savingsCreditLKR = Math.round(cleanEligible * (cleanPct / 100));
  return {
    eligibleAmountLKR: cleanEligible,
    savingsCreditLKR,
    remainingSettlementLKR: cleanEligible - savingsCreditLKR,
  };
}

export function isPromoOfferExpired(validUntil: string | null | undefined): boolean {
  if (!validUntil) return false;
  const trimmed = validUntil.trim();
  if (!/^\d{4}-\d{2}-\d{2}/.test(trimmed)) return false;
  const expiryEnd = new Date(`${trimmed.slice(0, 10)}T23:59:59.999Z`);
  return !Number.isNaN(expiryEnd.getTime()) && expiryEnd.getTime() < Date.now();
}

export function calculatePromoDiscount(
  subtotalLKR: number,
  offer: PromoOfferRow | null | undefined
): number {
  if (!offer || subtotalLKR < offer.min_spend_lkr) return 0;
  if (isPromoOfferExpired(offer.valid_until)) return 0;
  const pctMatch = /(\d+)%/.exec(offer.discount_label);
  if (pctMatch) {
    const pct = Number(pctMatch[1]) / 100;
    return Math.min(Math.round(subtotalLKR * pct), offer.max_discount_lkr);
  }
  return Math.min(offer.max_discount_lkr, subtotalLKR);
}

export function calculateReturnTripFare(
  vehicle: VehicleTierRow,
  outboundDistanceKm: number,
  returnDistanceKm: number,
  promoOffer?: PromoOfferRow | null,
  waitMinutes = 0,
  savingsPct = 10
) {
  const outboundLeg = calculatePointToPointFare(vehicle, outboundDistanceKm, false, null, savingsPct);
  const returnLeg = calculatePointToPointFare(vehicle, returnDistanceKm, false, null, savingsPct);
  const totalDistanceKm = Number(
    (Math.max(0.5, outboundDistanceKm) + Math.max(0.5, returnDistanceKm)).toFixed(2)
  );
  const cleanWaitMinutes = Math.max(0, Math.round(waitMinutes));
  const waitFeeLKR = cleanWaitMinutes * Math.max(0, Number(vehicle.per_min_wait_lkr ?? 0));
  const baseFareLKR = outboundLeg.baseFareLKR + returnLeg.baseFareLKR;
  const distanceChargeLKR = outboundLeg.distanceChargeLKR + returnLeg.distanceChargeLKR;
  const subtotalLKR = outboundLeg.subtotalLKR + returnLeg.subtotalLKR + waitFeeLKR;
  const discountLKR = calculatePromoDiscount(subtotalLKR, promoOffer);
  const totalFareLKR = Math.max(0, subtotalLKR - discountLKR);
  const savings = calculateSavingsAllocation(totalFareLKR, savingsPct);

  return {
    outboundDistanceKm: Number(Math.max(0.5, outboundDistanceKm).toFixed(2)),
    returnDistanceKm: Number(Math.max(0.5, returnDistanceKm).toFixed(2)),
    totalDistanceKm,
    outboundFareLKR: outboundLeg.subtotalLKR,
    returnFareLKR: returnLeg.subtotalLKR,
    waitMinutes: cleanWaitMinutes,
    waitFeeLKR,
    baseFareLKR,
    distanceChargeLKR,
    parcelHandlingFeeLKR: 0,
    subtotalLKR,
    discountLKR,
    totalFareLKR,
    savingsAllocationLKR: savings.savingsCreditLKR,
  };
}

export function calculatePointToPointFare(
  vehicle: VehicleTierRow,
  distanceKm: number,
  isParcelDelivery: boolean,
  promoOffer?: PromoOfferRow | null,
  savingsPct = 10
) {
  const surge = Number(vehicle.surge_multiplier ?? 1);
  const baseFareLKR = Math.round(vehicle.base_fare_lkr * surge);
  const billableKm = Math.max(0, distanceKm - 1.0);
  const distanceChargeLKR = Math.round(billableKm * vehicle.per_km_rate_lkr * surge);
  const parcelHandlingFeeLKR = isParcelDelivery ? vehicle.parcel_handling_fee_lkr : 0;

  const grossRideFare = baseFareLKR + distanceChargeLKR;
  const discountLKR = calculatePromoDiscount(grossRideFare, promoOffer);
  const netRideFare = Math.max(0, grossRideFare - discountLKR);
  const totalFareLKR = netRideFare + parcelHandlingFeeLKR;
  const savings = calculateSavingsAllocation(netRideFare, savingsPct);

  return {
    baseFareLKR,
    distanceChargeLKR,
    parcelHandlingFeeLKR,
    discountLKR,
    subtotalLKR: grossRideFare,
    totalFareLKR,
    savingsAllocationLKR: savings.savingsCreditLKR,
  };
}

export function calculateFlexibleRideFare(
  vehicle: VehicleTierRow,
  travelledKm: number,
  elapsedSeconds: number,
  savingsPct = 10
) {
  const surge = Number(vehicle.surge_multiplier ?? 1);
  const baseFareLKR = Math.round(vehicle.base_fare_lkr * surge);
  const distanceFareLKR = Math.round(Math.max(0, travelledKm) * vehicle.per_km_rate_lkr * surge);
  const elapsedMinutes = Math.floor(Math.max(0, elapsedSeconds) / 60);
  const timeChargeLKR = elapsedMinutes * vehicle.per_min_wait_lkr;
  const runningTotalLKR = baseFareLKR + distanceFareLKR + timeChargeLKR;
  const savings = calculateSavingsAllocation(runningTotalLKR, savingsPct);

  return {
    baseFareLKR,
    distanceFareLKR,
    timeChargeLKR,
    runningTotalLKR,
    estimatedSavingsLKR: savings.savingsCreditLKR,
  };
}
