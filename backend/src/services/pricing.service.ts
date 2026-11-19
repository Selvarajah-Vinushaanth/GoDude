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
}

export function calculateSavingsAllocation(eligibleAmountLKR: number): {
  eligibleAmountLKR: number;
  savingsCreditLKR: number;
  remainingSettlementLKR: number;
} {
  const cleanEligible = Math.max(0, Math.round(eligibleAmountLKR));
  const savingsCreditLKR = Math.round(cleanEligible * 0.1);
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
  promoOffer?: PromoOfferRow | null
) {
  const outboundLeg = calculatePointToPointFare(vehicle, outboundDistanceKm, false, null);
  const returnLeg = calculatePointToPointFare(vehicle, returnDistanceKm, false, null);
  const totalDistanceKm = Number(
    (Math.max(0.5, outboundDistanceKm) + Math.max(0.5, returnDistanceKm)).toFixed(2)
  );
  const baseFareLKR = outboundLeg.baseFareLKR + returnLeg.baseFareLKR;
  const distanceChargeLKR = outboundLeg.distanceChargeLKR + returnLeg.distanceChargeLKR;
  const subtotalLKR = outboundLeg.subtotalLKR + returnLeg.subtotalLKR;
  const discountLKR = calculatePromoDiscount(subtotalLKR, promoOffer);
  const totalFareLKR = Math.max(0, subtotalLKR - discountLKR);
  const savings = calculateSavingsAllocation(totalFareLKR);

  return {
    outboundDistanceKm: Number(Math.max(0.5, outboundDistanceKm).toFixed(2)),
    returnDistanceKm: Number(Math.max(0.5, returnDistanceKm).toFixed(2)),
    totalDistanceKm,
    outboundFareLKR: outboundLeg.subtotalLKR,
    returnFareLKR: returnLeg.subtotalLKR,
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
  promoOffer?: PromoOfferRow | null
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
  const savings = calculateSavingsAllocation(netRideFare);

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
  elapsedSeconds: number
) {
  const surge = Number(vehicle.surge_multiplier ?? 1);
  const baseFareLKR = Math.round(vehicle.base_fare_lkr * surge);
  const distanceFareLKR = Math.round(Math.max(0, travelledKm) * vehicle.per_km_rate_lkr * surge);
  const elapsedMinutes = Math.floor(Math.max(0, elapsedSeconds) / 60);
  const timeChargeLKR = elapsedMinutes * vehicle.per_min_wait_lkr;
  const runningTotalLKR = baseFareLKR + distanceFareLKR + timeChargeLKR;
  const savings = calculateSavingsAllocation(runningTotalLKR);

  return {
    baseFareLKR,
    distanceFareLKR,
    timeChargeLKR,
    runningTotalLKR,
    estimatedSavingsLKR: savings.savingsCreditLKR,
  };
}
