-- GO dUDe Sri Lanka Production Reference Catalog Seed (idempotent)

INSERT INTO locations_catalog (id, name, area, city, address, lat, lng) VALUES
  ('loc-kollupitiya', 'Kollupitiya Junction', 'Colombo 03', 'Colombo', '42 Galle Road, Kollupitiya, Colombo 03', 6.9147, 79.8501),
  ('loc-wtc', 'World Trade Center', 'Colombo 01 (Fort)', 'Colombo', 'Echelon Square, Colombo 01', 6.9328, 79.8438),
  ('loc-bambalapitiya', 'Bambalapitiya Junction', 'Colombo 04', 'Colombo', '218 Marine Drive, Bambalapitiya, Colombo 04', 6.8935, 79.8552),
  ('loc-galleface', 'Galle Face Green Promenade', 'Colombo 01', 'Colombo', 'Galle Face Center Rd, Colombo 01', 6.9238, 79.8449),
  ('loc-cinnamon', 'Independence Square · Cinnamon Gardens', 'Colombo 07', 'Colombo', '7 Independence Ave, Colombo 07', 6.9044, 79.8686),
  ('loc-mtlavinia', 'Mount Lavinia Beach Road', 'Dehiwala-Mount Lavinia', 'Colombo', '104 Hotel Road, Mount Lavinia', 6.8329, 79.8631),
  ('loc-kandy', 'Kandy City Centre (KCC)', 'Dalada Veediya', 'Kandy', '5 Dalada Veediya, Kandy 20000', 7.2931, 80.6371),
  ('loc-galle', 'Galle Dutch Fort Lighthouse', 'Church Street', 'Galle', '18 Church St, Galle Fort 80000', 6.0248, 80.2194),
  ('loc-negombo', 'Negombo Lagoon Promenade', 'Lewis Place', 'Negombo', '88 Lewis Place, Negombo', 7.2314, 79.8412)
ON CONFLICT (id) DO NOTHING;

INSERT INTO vehicle_types (id, name, sinhala_tamil_sub, description, capacity, base_fare_lkr, per_km_rate_lkr, per_min_wait_lkr, parcel_handling_fee_lkr, eta_mins) VALUES
  ('bike', 'Scooter / Bike', 'මෝටර් බයිසිකල් · ஸ்கூட்டர்', 'Beat Colombo traffic fast · Solo rider or urgent parcels', '1 Passenger · Max 8kg Parcel', 110, 65, 8, 80, 3),
  ('tuktuk', 'Three-Wheeler (Tuk-Tuk)', 'ත්‍රීවීලර් · ஆட்டோ', 'Sri Lanka’s favourite open-breeze city ride & market courier', '3 Passengers · Max 25kg Load', 160, 95, 12, 80, 4),
  ('car', 'Car (AC Sedan)', 'මෝටර් රථය · சொகுசு கார்', 'Air-conditioned comfort for family & business travel', '4 Passengers · Full Boot Space', 320, 165, 18, 120, 6)
ON CONFLICT (id) DO NOTHING;

INSERT INTO charity_organizations (id, name, category, registration_no, summary, impact_metric, total_raised_on_platform_lkr, verified_badge) VALUES
  ('char-suwaseriya', '1990 Suwa Seriya Emergency Ambulance Foundation', 'Emergency Healthcare', 'SL-PARL-ACT-18-2018', 'Provides free pre-hospital emergency ambulance care across all 9 provinces of Sri Lanka with an average response time under 12 minutes.', 'LKR 1,000 funds medical oxygen & consumables for 2 emergency rescues', 1485000, TRUE),
  ('char-littlehearts', 'Little Hearts – Lady Ridgeway Children’s Hospital', 'Children & Education', 'SL-MOH-LH-2016', 'National cardiac and critical care complex project saving children born with congenital heart disease across Sri Lanka.', 'LKR 500 supports pediatric ICU diagnostic consumables for a child', 2190000, TRUE),
  ('char-sos', 'SOS Children’s Villages Sri Lanka (Piliyandala & Nuwara Eliya)', 'Children & Education', 'SL-VOL-SOC-1981-04', 'Provides loving family homes, school books, and nutrition for vulnerable children across 6 villages in Sri Lanka.', 'LKR 750 provides 3 nutritious hot meals and school stationery for a child', 940000, TRUE),
  ('char-redcross', 'Sri Lanka Red Cross Flood & Landslide Relief Fund', 'Disaster Relief', 'SL-RC-CHARTER-1936', 'Delivers emergency dry rations, clean drinking water, and medical relief to families affected by monsoon floods in Ratnapura, Galle, and Kalutara.', 'LKR 1,500 supplies a 3-day emergency dry ration pack for a rural family', 1120000, TRUE),
  ('char-sarvodaya', 'Sarvodaya Community Midday Meal Initiative', 'Community Nutrition', 'SL-ACT-16-1972', 'Supports rural pre-school nutrition kitchens providing warm rice, dhal, egg, and leafy greens to children in plantation and dry-zone districts.', 'LKR 500 sponsors 4 wholesome village preschool lunches', 785000, TRUE)
ON CONFLICT (id) DO NOTHING;

INSERT INTO business_membership_plans (id, name, monthly_price_lkr, ad_slots_per_month, reach_estimate, features, recommended) VALUES
  ('plan-starter', 'Local Merchant Starter', 4500, 2, '15,000+ Nearby Customers', '["2 Featured Offer Cards in City Feed", "Custom Promo Code Generator", "Verified Local Partner Badge", "Monthly Click & Redemption Report"]'::jsonb, FALSE),
  ('plan-growth', 'Restaurant & Hotel Growth', 12500, 6, '65,000+ High-Intent Users', '["Priority Home Screen Banner Placement", "6 Sponsored Offer Cards Across Sri Lanka", "Top Ranking Boost in Food Discovery", "Real-time Conversion & Order Analytics"]'::jsonb, TRUE),
  ('plan-enterprise', 'Islandwide Brand Enterprise', 29000, 20, '250,000+ Islandwide Users', '["Unlimited Promotional Campaigns", "Home Hero Carousel Sponsorship", "Dedicated Account Manager", "Co-Branded 10% Savings Boost Campaigns"]'::jsonb, FALSE)
ON CONFLICT (id) DO NOTHING;
