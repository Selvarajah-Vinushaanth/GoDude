-- App-level imagery (NOT sample data): home screen service tiles and welcome heroes.
-- No business records. Idempotent. Run against the production database:
--   psql "$DATABASE_URL" -f backend/content/home_images.sql
-- Objects must already exist in the private bucket:
--   app/home/tile-{food,parcel,ride,savings}.png   (transparent artwork supplied by the team)
--   app/auth/welcome-{customer,partner}.jpg        (Wikimedia Commons, CC0)
BEGIN;
INSERT INTO media_assets (object_path, content_type, size_bytes, width, height, sha256, source_url, license, author, is_sample) VALUES
  ('app/home/tile-food.png', 'image/png', 140255, 480, 446, 'a2e34f3ecf248b299122831609c9ce2b8ac880ce4f7f3cbd9f8d7bca0d7d153f', 'Provided by the GO dUDe team for the app home screen', 'Supplied by owner (own/licensed artwork)', 'GO dUDe', FALSE),
  ('app/home/tile-parcel.png', 'image/png', 73867, 479, 392, 'a1b4b79ad5b9f31fdeac9a8d0a43c5d8ee9a8e9a248d2dab8f6e8fd24071ebaa', 'Provided by the GO dUDe team for the app home screen', 'Supplied by owner (own/licensed artwork)', 'GO dUDe', FALSE),
  ('app/home/tile-ride.png', 'image/png', 172874, 372, 380, '389958695d272310f9a5309d903d5ddb1995110f424e882bfa79a820e1aa2a94', 'Provided by the GO dUDe team for the app home screen', 'Supplied by owner (own/licensed artwork)', 'GO dUDe', FALSE),
  ('app/home/tile-savings.png', 'image/png', 231688, 480, 451, 'a013ccff3f7b138c4c4c00adf8a1736118f9415cadc61743f6c41852ed2414ea', 'Provided by the GO dUDe team for the app home screen', 'Supplied by owner (own/licensed artwork)', 'GO dUDe', FALSE),
  ('app/auth/welcome-customer.jpg', 'image/jpeg', 197970, 1200, 900, '0948d46b1e7a0541f14eacca3b7725f07edcbd3ec336abc2be5610acda603896', 'https://commons.wikimedia.org/wiki/File:Colombo_skyline_2024.jpg', 'CC0', 'T Chamika', FALSE),
  ('app/auth/welcome-partner.jpg', 'image/jpeg', 133301, 1200, 900, 'b0b49c71711b943950d5e4abe9c5f0450562edfa1c1c344e4f936ddc30c7648f', 'https://commons.wikimedia.org/wiki/File:A_view_of_Colombo%27s_dramatic_skyline_at_dusk.jpg', 'CC0', 'Thilina Alagiyawanna', FALSE)
ON CONFLICT (object_path) DO UPDATE SET
  content_type = EXCLUDED.content_type, size_bytes = EXCLUDED.size_bytes, sha256 = EXCLUDED.sha256,
  width = EXCLUDED.width, height = EXCLUDED.height, source_url = EXCLUDED.source_url,
  license = EXCLUDED.license, author = EXCLUDED.author;

INSERT INTO app_images (slot, image_object_path) VALUES
  ('home.service.food',    'app/home/tile-food.png'),
  ('home.service.parcel',  'app/home/tile-parcel.png'),
  ('home.service.ride',    'app/home/tile-ride.png'),
  ('home.service.savings', 'app/home/tile-savings.png'),
  ('auth.welcome.customer', 'app/auth/welcome-customer.jpg'),
  ('auth.welcome.partner',  'app/auth/welcome-partner.jpg')
ON CONFLICT (slot) DO UPDATE SET image_object_path = EXCLUDED.image_object_path, is_active = TRUE, updated_at = NOW();

-- Replaced earlier home photos (biriyani / coin jar): remove their registry rows.
DELETE FROM media_assets WHERE object_path IN ('app/home/service-food.jpg', 'app/home/service-savings.jpg');
COMMIT;
