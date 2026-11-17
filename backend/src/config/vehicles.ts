/**
 * Centralized Vehicle Category Registry & Normalizer
 * Single source of truth used across registration, quoting, booking, and dispatch matching.
 */
export type CanonicalVehicleType = 'bike' | 'tuktuk' | 'car';

export const CANONICAL_VEHICLE_TYPES: readonly CanonicalVehicleType[] = [
  'bike',
  'tuktuk',
  'car',
] as const;

const VEHICLE_ALIAS_MAP: Record<string, CanonicalVehicleType> = {
  bike: 'bike',
  motorbike: 'bike',
  motorcycle: 'bike',
  scooter: 'bike',
  bicycle: 'bike',
  tuktuk: 'tuktuk',
  'tuk-tuk': 'tuktuk',
  tuk_tuk: 'tuktuk',
  threewheeler: 'tuktuk',
  'three-wheeler': 'tuktuk',
  three_wheeler: 'tuktuk',
  auto: 'tuktuk',
  car: 'car',
  sedan: 'car',
  ac_car: 'car',
  'ac sedan': 'car',
  mini: 'car',
};

export const VEHICLE_LABELS: Record<CanonicalVehicleType, string> = {
  bike: 'Scooter / Bike',
  tuktuk: 'Three-Wheeler (Tuk-Tuk)',
  car: 'Car (AC Sedan)',
};

export function normalizeVehicleCategory(raw: string | null | undefined): CanonicalVehicleType {
  if (!raw || typeof raw !== 'string') {
    throw new Error('Vehicle category is required.');
  }
  const key = raw.trim().toLowerCase();
  const mapped = VEHICLE_ALIAS_MAP[key];
  if (!mapped) {
    throw new Error(
      `Unsupported vehicle category "${raw}". Supported categories: bike, tuktuk, car.`
    );
  }
  return mapped;
}

export function tryNormalizeVehicleCategory(
  raw: string | null | undefined
): CanonicalVehicleType | null {
  if (!raw || typeof raw !== 'string') return null;
  return VEHICLE_ALIAS_MAP[raw.trim().toLowerCase()] ?? null;
}

export function isVehicleCategoryCompatible(params: {
  requestedCategory: string | null | undefined;
  driverCategory: string | null | undefined;
}): boolean {
  if (!params.requestedCategory) return true; // Food delivery does not require a specific passenger vehicle tier
  const reqNorm = tryNormalizeVehicleCategory(params.requestedCategory);
  const drvNorm = tryNormalizeVehicleCategory(params.driverCategory);
  return Boolean(reqNorm && drvNorm && reqNorm === drvNorm);
}
