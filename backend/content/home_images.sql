-- App-level home screen imagery (NOT sample data): generic brand art, no business records.
-- Safe to run on any environment whose bucket already contains the app/home/ objects
-- (gs://<bucket>/app/home/service-food.jpg and service-savings.jpg). Idempotent.
-- Run manually:  psql "$DATABASE_URL" -f backend/content/home_images.sql
-- Optional slots the apps also read (no picture yet, so the icon is shown):
--   home.service.parcel, home.service.ride
BEGIN;
INSERT INTO media_assets (object_path, content_type, size_bytes, width, height, sha256, source_url, license, author, is_sample) VALUES
  ('app/home/service-food.jpg', 'image/jpeg', 188973, 960, 720, '1fdd7bc6c56fadedb703f16bd21feeb09ce7e9e08745ef6cc437139770b86b79', 'https://commons.wikimedia.org/wiki/File:Biryani_lahore.jpg', 'CC0', 'Tyba198', FALSE),
  ('app/home/service-savings.jpg', 'image/jpeg', 121428, 960, 720, 'cbe83e5a8edb51ebe209eb6836166af9d6472f9a9671fd0216051f4aa5808f32', 'https://commons.wikimedia.org/wiki/File:Piggy-bank-968302.jpg', 'CC0', 'stevepb', FALSE)
ON CONFLICT (object_path) DO UPDATE SET
  size_bytes = EXCLUDED.size_bytes, sha256 = EXCLUDED.sha256, width = EXCLUDED.width, height = EXCLUDED.height,
  source_url = EXCLUDED.source_url, license = EXCLUDED.license, author = EXCLUDED.author;

INSERT INTO app_images (slot, image_object_path) VALUES
  ('home.service.food',    'app/home/service-food.jpg'),
  ('home.service.savings', 'app/home/service-savings.jpg')
ON CONFLICT (slot) DO NOTHING;
COMMIT;
