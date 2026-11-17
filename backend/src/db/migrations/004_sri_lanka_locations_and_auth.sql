-- Islandwide Sri Lanka Locations (incl. Jaffna, Kurunegala, Batticaloa, Anuradhapura, Matara)
-- and Google OAuth identity support on users.

INSERT INTO locations_catalog (id, name, area, city, address, lat, lng) VALUES
  ('loc-jaffna', 'Jaffna Town · Hospital St', 'Jaffna Central', 'Jaffna', '128 Hospital Rd, Jaffna 40000', 9.6615, 80.0255),
  ('loc-nallur', 'Nallur Kandaswamy Kovil', 'Nallur', 'Jaffna', 'Point Pedro Rd, Nallur, Jaffna 40000', 9.6742, 80.0294),
  ('loc-kurunegala', 'Kurunegala Clock Tower', 'Town Centre', 'Kurunegala', 'Colombo Rd, Kurunegala 60000', 7.4863, 80.3647),
  ('loc-batticaloa', 'Batticaloa Gandhi Park', 'Puliyanthivu', 'Batticaloa', 'Station Rd, Batticaloa 30000', 7.7170, 81.7010),
  ('loc-anuradhapura', 'Anuradhapura New Town', 'Maithripala Senanayake Mw', 'Anuradhapura', 'Bank Town, Anuradhapura 50000', 8.3114, 80.4037),
  ('loc-matara', 'Matara Beach Fort', 'Uyanwatta', 'Matara', 'Beach Rd, Matara 81000', 5.9485, 80.5353)
ON CONFLICT (id) DO NOTHING;

INSERT INTO restaurants (id, name, tagline, city, address, lat, lng, rating, review_count, delivery_time_mins, delivery_fee_lkr, distance_km, is_open, featured_promo, cuisine_tags, banner_color, illustration_type) VALUES
  ('rest-jaffna-mangos', 'Mangos Jaffna Curry & Dosai', 'Authentic Jaffna Crab Curry, Ghee Dosai, Pittu & Mutton Kottu', 'Jaffna', '359 Point Pedro Rd, Nallur, Jaffna 40000', 9.6725, 80.0310, 4.9, 1420, 22, 120, 1.5, TRUE, 'Free Payasam on Orders > LKR 2,000', '["Jaffna", "Dosai", "Kottu", "Vegetarian"]'::jsonb, '#0f766e', 'kottu')
ON CONFLICT (id) DO NOTHING;

INSERT INTO food_items (id, restaurant_id, name, category, description, price_lkr, large_price_delta_lkr, is_popular, is_spicy, prep_time_mins, calories, illustration_type) VALUES
  ('food-jaf-1', 'rest-jaffna-mangos', 'Jaffna Special Roast Crab & Mutton Kottu', 'Kottu & Roti', 'Traditional Northern spice-roasted crab or mutton kottu served with fennel curry gravy.', 1490, 450, TRUE, TRUE, 16, 860, 'kottu'),
  ('food-jaf-2', 'rest-jaffna-mangos', 'Crispy Paper Ghee Dosai Platter', 'Northern Classics', 'Golden Mysore-style ghee roast dosai with 3 chutneys and Jaffna sambar.', 780, 250, TRUE, FALSE, 12, 520, 'hoppers')
ON CONFLICT (id) DO NOTHING;

ALTER TABLE users ALTER COLUMN phone DROP NOT NULL;
ALTER TABLE users ADD COLUMN IF NOT EXISTS google_id TEXT UNIQUE;
ALTER TABLE users ADD COLUMN IF NOT EXISTS avatar_url TEXT NOT NULL DEFAULT '';
