import type { PoolClient } from 'pg';

export const MAX_DRIVING_SECONDS = 12 * 3600; // 12 hours (43,200 s)
export const REQUIRED_OFFLINE_SECONDS = 6 * 3600; // 6 hours (21,600 s)

export interface DriverDrivingTimeRow {
  is_online: boolean;
  driving_seconds_used: number | string | null;
  last_offline_at: Date | string | null;
  offline_cooldown_until: Date | string | null;
  driving_limit_reached_at: Date | string | null;
}

export interface DrivingTimeSnapshot {
  maxDrivingSeconds: number;
  requiredOfflineSeconds: number;
  drivingSecondsUsed: number;
  drivingSecondsRemaining: number;
  offlineSecondsRemaining: number;
  isCooldownActive: boolean;
  canGoOnline: boolean;
  needsReset: boolean;
  cooldownUntil: string | null;
  lastOfflineAt: string | null;
  drivingLimitReachedAt: string | null;
}

export function formatDurationHrMin(totalSeconds: number): string {
  const safe = Math.max(0, Math.floor(totalSeconds));
  const totalMinutes = Math.ceil(safe / 60);
  if (totalMinutes <= 0) return '0 min';
  const hrs = Math.floor(totalMinutes / 60);
  const mins = totalMinutes % 60;
  if (hrs <= 0) return `${mins} min`;
  return `${hrs} hr ${mins} min`;
}

export function computeDrivingTimeSnapshot(
  row: DriverDrivingTimeRow,
  options?: {
    activeTripStartedAt?: Date | string | null;
    nowMs?: number;
  }
): DrivingTimeSnapshot {
  const nowMs = options?.nowMs ?? Date.now();
  const baseUsed = Math.max(
    0,
    Math.min(MAX_DRIVING_SECONDS, Number(row.driving_seconds_used ?? 0))
  );
  const lastOfflineDate = row.last_offline_at ? new Date(row.last_offline_at) : null;
  const cooldownDate = row.offline_cooldown_until
    ? new Date(row.offline_cooldown_until)
    : null;
  const limitReachedDate = row.driving_limit_reached_at
    ? new Date(row.driving_limit_reached_at)
    : null;

  // 1. Check if a mandatory 6-hour offline cooldown is active or expired
  if (cooldownDate) {
    const remainingMs = cooldownDate.getTime() - nowMs;
    if (remainingMs > 0) {
      const offlineSecondsRemaining = Math.ceil(remainingMs / 1000);
      return {
        maxDrivingSeconds: MAX_DRIVING_SECONDS,
        requiredOfflineSeconds: REQUIRED_OFFLINE_SECONDS,
        drivingSecondsUsed: MAX_DRIVING_SECONDS,
        drivingSecondsRemaining: 0,
        offlineSecondsRemaining,
        isCooldownActive: true,
        canGoOnline: false,
        needsReset: false,
        cooldownUntil: cooldownDate.toISOString(),
        lastOfflineAt: lastOfflineDate?.toISOString() ?? null,
        drivingLimitReachedAt: limitReachedDate?.toISOString() ?? null,
      };
    }
    // Mandatory 6-hour offline rest has completed -> full 12-hour reset
    return {
      maxDrivingSeconds: MAX_DRIVING_SECONDS,
      requiredOfflineSeconds: REQUIRED_OFFLINE_SECONDS,
      drivingSecondsUsed: 0,
      drivingSecondsRemaining: MAX_DRIVING_SECONDS,
      offlineSecondsRemaining: 0,
      isCooldownActive: false,
      canGoOnline: true,
      needsReset: true,
      cooldownUntil: null,
      lastOfflineAt: lastOfflineDate?.toISOString() ?? null,
      drivingLimitReachedAt: null,
    };
  }

  // 2. If driver is offline and has stayed continuously offline for >= 6 hours, reset driving time
  if (!row.is_online && lastOfflineDate && baseUsed > 0) {
    const offlineElapsedSec = Math.floor((nowMs - lastOfflineDate.getTime()) / 1000);
    if (offlineElapsedSec >= REQUIRED_OFFLINE_SECONDS) {
      return {
        maxDrivingSeconds: MAX_DRIVING_SECONDS,
        requiredOfflineSeconds: REQUIRED_OFFLINE_SECONDS,
        drivingSecondsUsed: 0,
        drivingSecondsRemaining: MAX_DRIVING_SECONDS,
        offlineSecondsRemaining: 0,
        isCooldownActive: false,
        canGoOnline: true,
        needsReset: true,
        cooldownUntil: null,
        lastOfflineAt: lastOfflineDate.toISOString(),
        drivingLimitReachedAt: null,
      };
    }
  }

  // 3. Only active driving time ("On the Way" trip) counts toward the 12-hour limit.
  // Time spent offline or stopped between trips is NOT counted.
  let activeTripSec = 0;
  if (options?.activeTripStartedAt) {
    const startedMs = new Date(options.activeTripStartedAt).getTime();
    if (Number.isFinite(startedMs) && startedMs < nowMs) {
      activeTripSec = Math.floor((nowMs - startedMs) / 1000);
    }
  }

  const effectiveUsed = Math.max(
    0,
    Math.min(MAX_DRIVING_SECONDS, baseUsed + activeTripSec)
  );
  const drivingSecondsRemaining = Math.max(0, MAX_DRIVING_SECONDS - effectiveUsed);

  return {
    maxDrivingSeconds: MAX_DRIVING_SECONDS,
    requiredOfflineSeconds: REQUIRED_OFFLINE_SECONDS,
    drivingSecondsUsed: effectiveUsed,
    drivingSecondsRemaining,
    offlineSecondsRemaining: 0,
    isCooldownActive: false,
    canGoOnline: true,
    needsReset: false,
    cooldownUntil: null,
    lastOfflineAt: lastOfflineDate?.toISOString() ?? null,
    drivingLimitReachedAt: limitReachedDate?.toISOString() ?? null,
  };
}

/**
 * Adds active driving seconds from a completed trip to the driver's accumulated driving time.
 * If the driver reaches or exceeds the 12-hour limit (43,200s), automatically places them
 * offline with a mandatory 6-hour rest cooldown.
 */
export async function recordCompletedTripDrivingSeconds(
  client: PoolClient,
  driverId: string,
  elapsedSeconds: number
): Promise<{
  limitReached: boolean;
  drivingSecondsUsed: number;
  offlineCooldownUntil: Date | null;
}> {
  const safeElapsed = Math.max(
    0,
    Math.min(MAX_DRIVING_SECONDS, Math.floor(elapsedSeconds))
  );
  const res = await client.query<{
    driving_seconds_used: number;
    offline_cooldown_until: Date | null;
  }>(
    `UPDATE drivers
     SET driving_seconds_used = LEAST($2, COALESCE(driving_seconds_used, 0) + $3),
         driving_limit_reached_at = CASE
           WHEN COALESCE(driving_seconds_used, 0) + $3 >= $2 THEN NOW()
           ELSE driving_limit_reached_at
         END,
         offline_cooldown_until = CASE
           WHEN COALESCE(driving_seconds_used, 0) + $3 >= $2
             THEN NOW() + ($4 || ' seconds')::interval
           ELSE offline_cooldown_until
         END,
         is_online = CASE
           WHEN COALESCE(driving_seconds_used, 0) + $3 >= $2 THEN FALSE
           ELSE is_online
         END,
         is_available = CASE
           WHEN COALESCE(driving_seconds_used, 0) + $3 >= $2 THEN FALSE
           ELSE is_available
         END,
         driver_state = CASE
           WHEN COALESCE(driving_seconds_used, 0) + $3 >= $2 THEN 'OFFLINE'
           ELSE driver_state
         END,
         last_offline_at = CASE
           WHEN COALESCE(driving_seconds_used, 0) + $3 >= $2 THEN NOW()
           ELSE last_offline_at
         END,
         online_session_started_at = CASE
           WHEN COALESCE(driving_seconds_used, 0) + $3 >= $2 THEN NULL
           ELSE online_session_started_at
         END,
         updated_at = NOW()
     WHERE id = $1
     RETURNING driving_seconds_used, offline_cooldown_until`,
    [driverId, MAX_DRIVING_SECONDS, safeElapsed, String(REQUIRED_OFFLINE_SECONDS)]
  );

  const row = res.rows[0];
  const used = Number(row?.driving_seconds_used ?? 0);
  const cooldownUntil = row?.offline_cooldown_until
    ? new Date(row.offline_cooldown_until)
    : null;
  return {
    limitReached: used >= MAX_DRIVING_SECONDS && cooldownUntil !== null,
    drivingSecondsUsed: used,
    offlineCooldownUntil: cooldownUntil,
  };
}
