import { query } from '../db/pool.js';

export interface BookingApiRecord {
  id: string;
  customerId: string;
  driverId: string | null;
  restaurantId: string | null;
  serviceType: string;
  bookingMode: string;
  tripType: 'one_way' | 'return';
  returnMode: 'wait_and_return' | 'scheduled_return';
  currentLeg: 'outbound' | 'waiting_return' | 'return' | 'completed';
  waitMinutes: number;
  waitSeconds: number;
  waitFeeLKR: number;
  perMinWaitLKR: number;
  waitStartedAt: string | null;
  waitEndedAt: string | null;
  outboundCompletedAt: string | null;
  returnStartedAt: string | null;
  returnCompletedAt: string | null;
  returnDispatchedAt: string | null;
  title: string;
  subtitle: string;
  createdAt: string;
  createdAtIso: string;
  status: string;
  paymentMethod: string;
  paymentStatus: string;
  pickupAddress: string;
  pickupLat: number | null;
  pickupLng: number | null;
  destinationAddress: string;
  destLat: number | null;
  destLng: number | null;
  returnPickupAddress: string | null;
  returnPickupLat: number | null;
  returnPickupLng: number | null;
  returnDestinationAddress: string | null;
  returnDestLat: number | null;
  returnDestLng: number | null;
  returnScheduledAt: string | null;
  outboundDistanceKm: number;
  returnDistanceKm: number;
  outboundFareLKR: number;
  returnFareLKR: number;
  returnRoutePolyline: Array<{ lat: number; lng: number }>;
  vehicleType: string | null;
  routePolyline: Array<{ lat: number; lng: number }>;
  subtotalLKR: number;
  deliveryOrServiceFeeLKR: number;
  discountLKR: number;
  totalPaidLKR: number;
  savingsEarnedLKR: number;
  etaMins: number;
  distanceKm: number;
  actualDistanceKm: number;
  elapsedSeconds: number;
  driverOrRider: {
    id: string;
    name: string;
    phone: string;
    vehicleName: string;
    plateNumber: string;
    rating: number;
    lat: number | null;
    lng: number | null;
    heading: number;
  } | null;
  itemsSummary: string[];
  foodLineItems: Array<{
    id: string;
    foodItemId: string;
    foodName: string;
    quantity: number;
    portion: string;
    spiceLevel: string;
    selectedAddons: Array<{ id: string; label: string; priceLKR: number }>;
    specialInstructions: string;
    unitTotalLKR: number;
  }>;
  progressStep: number;
  customerRating: number | null;
  restaurantRating: number | null;
  serviceFeeLKR: number;
  riderEarningsLKR: number;
  platformCommissionLKR: number;
  cancellationFeeLKR: number;
  estimatedPrepMins: number;
  searchRadiusKm: number | null;
  noDriverReason: string | null;
  parcelDetails: {
    senderName: string;
    senderPhone: string;
    pickupInstructions: string;
    recipientName: string;
    recipientPhone: string;
    deliveryInstructions: string;
    parcelCategory: string;
    parcelDescription: string;
    parcelCount: number;
    weightKg: number;
    lengthCm: number | null;
    widthCm: number | null;
    heightCm: number | null;
    isFragile: boolean;
    handlingPrecautions: string;
    lifecycleStage: string;
    pickupVerifiedAt: string | null;
    parcelCondition: string;
    arrivedAtDestAt: string | null;
    deliveryVerifiedAt: string | null;
    recipientVerifiedName: string;
    failureReason: string | null;
    returnReason: string | null;
    returnedAt: string | null;
  } | null;
}

function formatColomboTimestamp(date: Date): string {
  return new Intl.DateTimeFormat('en-US', {
    timeZone: 'Asia/Colombo',
    month: 'short',
    day: 'numeric',
    hour: 'numeric',
    minute: '2-digit',
  }).format(date);
}

export async function getBookingByIdForApi(
  bookingId: string
): Promise<BookingApiRecord | null> {
  const res = await query<{
    id: string;
    customer_id: string;
    driver_id: string | null;
    restaurant_id: string | null;
    service_type: string;
    booking_mode: string;
    title: string;
    subtitle: string;
    created_at: Date;
    status: string;
    payment_method: string;
    payment_status: string;
    pickup_address: string;
    pickup_lat: number | null;
    pickup_lng: number | null;
    destination_address: string;
    dest_lat: number | null;
    dest_lng: number | null;
    trip_type?: string | null;
    return_mode?: string | null;
    current_leg?: string | null;
    wait_minutes?: number | null;
    wait_seconds?: number | null;
    wait_fee_lkr?: number | null;
    per_min_wait_lkr?: number | null;
    wait_started_at?: Date | string | null;
    wait_ended_at?: Date | string | null;
    outbound_completed_at?: Date | string | null;
    return_started_at?: Date | string | null;
    return_completed_at?: Date | string | null;
    return_dispatched_at?: Date | string | null;
    return_pickup_address?: string | null;
    return_pickup_lat?: number | null;
    return_pickup_lng?: number | null;
    return_destination_address?: string | null;
    return_dest_lat?: number | null;
    return_dest_lng?: number | null;
    return_scheduled_at?: Date | string | null;
    outbound_distance_km?: string | number | null;
    return_distance_km?: string | number | null;
    outbound_fare_lkr?: number | null;
    return_fare_lkr?: number | null;
    return_route_polyline?: Array<{ lat: number; lng: number }> | null;
    vehicle_type: string | null;
    route_polyline: Array<{ lat: number; lng: number }> | null;
    subtotal_lkr: number;
    delivery_or_service_fee_lkr: number;
    discount_lkr: number;
    total_paid_lkr: number;
    savings_earned_lkr: number;
    eta_mins: number;
    estimated_distance_km: string;
    actual_distance_km: string;
    elapsed_seconds: number;
    items_summary: string[] | null;
    progress_step: number;
    customer_rating: number | null;
    restaurant_rating?: number | null;
    service_fee_lkr?: number;
    rider_earnings_lkr?: number;
    platform_commission_lkr?: number;
    cancellation_fee_lkr?: number;
    estimated_prep_mins?: number;
    search_radius_km?: string | number | null;
    no_driver_reason?: string | null;
    driver_full_name: string | null;
    driver_phone: string | null;
    driver_vehicle_name: string | null;
    driver_plate_number: string | null;
    driver_rating: string | null;
    driver_lat: number | null;
    driver_lng: number | null;
    driver_heading: number | null;
  }>(
    `SELECT b.*,
            du.full_name AS driver_full_name,
            du.phone AS driver_phone,
            d.vehicle_name AS driver_vehicle_name,
            d.plate_number AS driver_plate_number,
            d.rating AS driver_rating,
            d.current_lat AS driver_lat,
            d.current_lng AS driver_lng,
            d.current_heading AS driver_heading,
            vt.per_min_wait_lkr AS per_min_wait_lkr
     FROM bookings b
     LEFT JOIN drivers d ON d.id = b.driver_id
     LEFT JOIN users du ON du.id = d.user_id
     LEFT JOIN vehicle_types vt ON vt.id = b.vehicle_type
     WHERE b.id = $1`,
    [bookingId]
  );

  const row = res.rows[0];
  if (!row) return null;

  let foodLineItems: BookingApiRecord['foodLineItems'] = [];
  if (row.service_type === 'Food Delivery') {
    const fiRes = await query<{
      id: string;
      food_item_id: string;
      food_name: string;
      quantity: number;
      portion: string;
      spice_level: string;
      selected_addons: Array<{ id: string; label: string; priceLKR: number }> | null;
      special_instructions: string;
      unit_total_lkr: number;
    }>(
      `SELECT id, food_item_id, food_name, quantity, portion, spice_level,
              selected_addons, special_instructions, unit_total_lkr
       FROM booking_food_items
       WHERE booking_id = $1
       ORDER BY id ASC`,
      [bookingId]
    );
    foodLineItems = fiRes.rows.map((fi) => ({
      id: fi.id,
      foodItemId: fi.food_item_id,
      foodName: fi.food_name,
      quantity: Number(fi.quantity),
      portion: fi.portion,
      spiceLevel: fi.spice_level,
      selectedAddons: Array.isArray(fi.selected_addons) ? fi.selected_addons : [],
      specialInstructions: fi.special_instructions ?? '',
      unitTotalLKR: Number(fi.unit_total_lkr),
    }));
  }

  let parcelDetails: BookingApiRecord['parcelDetails'] = null;
  if (row.service_type === 'Parcel Delivery') {
    const pdRes = await query<{
      sender_name: string;
      sender_phone: string;
      pickup_instructions: string;
      recipient_name: string;
      recipient_phone: string;
      delivery_instructions: string;
      parcel_category: string;
      parcel_description: string;
      parcel_count: number;
      weight_kg: string;
      length_cm: number | null;
      width_cm: number | null;
      height_cm: number | null;
      is_fragile: boolean;
      handling_precautions: string;
      lifecycle_stage: string;
      pickup_verified_at: Date | null;
      parcel_condition: string;
      arrived_at_dest_at: Date | null;
      delivery_verified_at: Date | null;
      recipient_verified_name: string;
      failure_reason: string | null;
      return_reason: string | null;
      returned_at: Date | null;
    }>(
      `SELECT sender_name, sender_phone, pickup_instructions,
              recipient_name, recipient_phone, delivery_instructions,
              parcel_category, parcel_description, parcel_count, weight_kg,
              length_cm, width_cm, height_cm, is_fragile, handling_precautions,
              lifecycle_stage, pickup_verified_at, parcel_condition,
              arrived_at_dest_at, delivery_verified_at, recipient_verified_name,
              failure_reason, return_reason, returned_at
       FROM parcel_deliveries
       WHERE booking_id = $1
       LIMIT 1`,
      [bookingId]
    );
    const pd = pdRes.rows[0];
    if (pd) {
      parcelDetails = {
        senderName: pd.sender_name,
        senderPhone: pd.sender_phone,
        pickupInstructions: pd.pickup_instructions ?? '',
        recipientName: pd.recipient_name,
        recipientPhone: pd.recipient_phone,
        deliveryInstructions: pd.delivery_instructions ?? '',
        parcelCategory: pd.parcel_category,
        parcelDescription: pd.parcel_description,
        parcelCount: Number(pd.parcel_count),
        weightKg: Number(pd.weight_kg),
        lengthCm: pd.length_cm !== null ? Number(pd.length_cm) : null,
        widthCm: pd.width_cm !== null ? Number(pd.width_cm) : null,
        heightCm: pd.height_cm !== null ? Number(pd.height_cm) : null,
        isFragile: Boolean(pd.is_fragile),
        handlingPrecautions: pd.handling_precautions ?? '',
        lifecycleStage: pd.lifecycle_stage,
        pickupVerifiedAt: pd.pickup_verified_at ? new Date(pd.pickup_verified_at).toISOString() : null,
        parcelCondition: pd.parcel_condition ?? '',
        arrivedAtDestAt: pd.arrived_at_dest_at ? new Date(pd.arrived_at_dest_at).toISOString() : null,
        deliveryVerifiedAt: pd.delivery_verified_at ? new Date(pd.delivery_verified_at).toISOString() : null,
        recipientVerifiedName: pd.recipient_verified_name ?? '',
        failureReason: pd.failure_reason ?? null,
        returnReason: pd.return_reason ?? null,
        returnedAt: pd.returned_at ? new Date(pd.returned_at).toISOString() : null,
      };
    }
  }

  return {
    id: row.id,
    customerId: row.customer_id,
    driverId: row.driver_id,
    restaurantId: row.restaurant_id,
    serviceType: row.service_type,
    bookingMode: row.booking_mode,
    tripType: row.trip_type === 'return' ? 'return' : 'one_way',
    returnMode:
      row.return_mode === 'scheduled_return'
        ? 'scheduled_return'
        : 'wait_and_return',
    currentLeg:
      row.current_leg === 'waiting_return' ||
      row.current_leg === 'return' ||
      row.current_leg === 'completed'
        ? row.current_leg
        : 'outbound',
    waitMinutes: Number(row.wait_minutes ?? 0),
    waitSeconds: Number(row.wait_seconds ?? 0),
    waitFeeLKR: Number(row.wait_fee_lkr ?? 0),
    perMinWaitLKR: Number(row.per_min_wait_lkr ?? 12),
    waitStartedAt: row.wait_started_at
      ? new Date(row.wait_started_at).toISOString()
      : null,
    waitEndedAt: row.wait_ended_at
      ? new Date(row.wait_ended_at).toISOString()
      : null,
    outboundCompletedAt: row.outbound_completed_at
      ? new Date(row.outbound_completed_at).toISOString()
      : null,
    returnStartedAt: row.return_started_at
      ? new Date(row.return_started_at).toISOString()
      : null,
    returnCompletedAt: row.return_completed_at
      ? new Date(row.return_completed_at).toISOString()
      : null,
    returnDispatchedAt: row.return_dispatched_at
      ? new Date(row.return_dispatched_at).toISOString()
      : null,
    title: row.title,
    subtitle: row.subtitle,
    createdAt: formatColomboTimestamp(new Date(row.created_at)),
    createdAtIso: new Date(row.created_at).toISOString(),
    status: row.status,
    paymentMethod: row.payment_method,
    paymentStatus: row.payment_status,
    pickupAddress: row.pickup_address,
    pickupLat: row.pickup_lat !== null ? Number(row.pickup_lat) : null,
    pickupLng: row.pickup_lng !== null ? Number(row.pickup_lng) : null,
    destinationAddress: row.destination_address,
    destLat: row.dest_lat !== null ? Number(row.dest_lat) : null,
    destLng: row.dest_lng !== null ? Number(row.dest_lng) : null,
    returnPickupAddress: row.return_pickup_address ?? null,
    returnPickupLat:
      row.return_pickup_lat !== null && row.return_pickup_lat !== undefined
        ? Number(row.return_pickup_lat)
        : null,
    returnPickupLng:
      row.return_pickup_lng !== null && row.return_pickup_lng !== undefined
        ? Number(row.return_pickup_lng)
        : null,
    returnDestinationAddress: row.return_destination_address ?? null,
    returnDestLat:
      row.return_dest_lat !== null && row.return_dest_lat !== undefined
        ? Number(row.return_dest_lat)
        : null,
    returnDestLng:
      row.return_dest_lng !== null && row.return_dest_lng !== undefined
        ? Number(row.return_dest_lng)
        : null,
    returnScheduledAt: row.return_scheduled_at
      ? new Date(row.return_scheduled_at).toISOString()
      : null,
    outboundDistanceKm: Number(
      row.outbound_distance_km ?? row.estimated_distance_km ?? 0
    ),
    returnDistanceKm: Number(row.return_distance_km ?? 0),
    outboundFareLKR: Number(row.outbound_fare_lkr ?? row.total_paid_lkr ?? 0),
    returnFareLKR: Number(row.return_fare_lkr ?? 0),
    returnRoutePolyline: Array.isArray(row.return_route_polyline)
      ? row.return_route_polyline
      : [],
    vehicleType: row.vehicle_type,
    routePolyline: Array.isArray(row.route_polyline) ? row.route_polyline : [],
    subtotalLKR: Number(row.subtotal_lkr),
    deliveryOrServiceFeeLKR: Number(row.delivery_or_service_fee_lkr),
    discountLKR: Number(row.discount_lkr),
    totalPaidLKR: Number(row.total_paid_lkr),
    savingsEarnedLKR: Number(row.savings_earned_lkr),
    etaMins: Number(row.eta_mins),
    distanceKm:
      Number(row.actual_distance_km) > 0
        ? Number(Number(row.actual_distance_km).toFixed(2))
        : Number(row.estimated_distance_km),
    actualDistanceKm: Number(Number(row.actual_distance_km).toFixed(3)),
    elapsedSeconds: Number(row.elapsed_seconds),
    driverOrRider:
      row.driver_id && row.driver_full_name
        ? {
            id: row.driver_id,
            name: row.driver_full_name,
            phone: row.driver_phone ?? '',
            vehicleName: row.driver_vehicle_name ?? '',
            plateNumber: row.driver_plate_number ?? '',
            rating: Number(row.driver_rating ?? 4.9),
            lat: row.driver_lat !== null ? Number(row.driver_lat) : null,
            lng: row.driver_lng !== null ? Number(row.driver_lng) : null,
            heading: Number(row.driver_heading ?? 0),
          }
        : null,
    itemsSummary: Array.isArray(row.items_summary) ? row.items_summary : [],
    foodLineItems,
    progressStep: Number(row.progress_step),
    customerRating: row.customer_rating,
    restaurantRating: row.restaurant_rating ?? null,
    serviceFeeLKR: Number(row.service_fee_lkr ?? 0),
    riderEarningsLKR: Number(row.rider_earnings_lkr ?? 0),
    platformCommissionLKR: Number(row.platform_commission_lkr ?? 0),
    cancellationFeeLKR: Number(row.cancellation_fee_lkr ?? 0),
    estimatedPrepMins: Number(row.estimated_prep_mins ?? row.eta_mins ?? 20),
    searchRadiusKm:
      row.search_radius_km !== undefined && row.search_radius_km !== null
        ? Number(row.search_radius_km)
        : null,
    noDriverReason: row.no_driver_reason ?? null,
    parcelDetails,
  };
}

export async function listBookingsForUser(
  userId: string,
  statusFilter?: string
): Promise<BookingApiRecord[]> {
  let whereExtra = '';
  if (statusFilter === 'active') {
    whereExtra = `AND b.status NOT IN ('Delivered', 'Completed', 'Cancelled')`;
  } else if (statusFilter === 'completed') {
    whereExtra = `AND b.status IN ('Delivered', 'Completed')`;
  } else if (statusFilter === 'cancelled') {
    whereExtra = `AND b.status = 'Cancelled'`;
  }

  const res = await query<{ id: string }>(
    `SELECT b.id
     FROM bookings b
     LEFT JOIN drivers d ON d.id = b.driver_id
     WHERE (b.customer_id = $1 OR d.user_id = $1)
       ${whereExtra}
     ORDER BY b.created_at DESC
     LIMIT 100`,
    [userId]
  );

  const records = await Promise.all(res.rows.map((r) => getBookingByIdForApi(r.id)));
  return records.filter((b): b is BookingApiRecord => b !== null);
}
