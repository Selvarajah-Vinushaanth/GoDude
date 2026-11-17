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

ALTER TABLE users ALTER COLUMN phone DROP NOT NULL;
ALTER TABLE users ADD COLUMN IF NOT EXISTS google_id TEXT UNIQUE;
ALTER TABLE users ADD COLUMN IF NOT EXISTS avatar_url TEXT NOT NULL DEFAULT '';
