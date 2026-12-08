-- Category pictures (NOT sample data): generic dish photos for the 8 platform food categories.
-- Licensed CC0 / public domain (Wikimedia Commons). No business records. Idempotent.
--   psql "$DATABASE_URL" -f backend/content/category_images.sql
-- Objects must already exist in the private bucket under categories/<slug>.jpg
BEGIN;
INSERT INTO media_assets (object_path, content_type, size_bytes, width, height, sha256, source_url, license, author, is_sample) VALUES
  ('categories/rice-curry.jpg', 'image/jpeg', 73302, 960, 720, 'c9cd1b8ae55fa4f5ee9c1c392182b97c2b49eda016628dbf521a460863be06e8', 'https://commons.wikimedia.org/wiki/File:Chicken_curry_rice_-_Milk_No_Sugar.jpg', 'CC0', 'Andy Li', FALSE),
  ('categories/kottu.jpg', 'image/jpeg', 74152, 960, 720, '2658fb039d123f7aef8614a782ab91733f92b0d07c122d8dbedcf43e6cc6a0f0', 'https://commons.wikimedia.org/wiki/File:Kotthu_s_piletinom.JPG', 'Public domain', '', FALSE),
  ('categories/biriyani.jpg', 'image/jpeg', 188973, 960, 720, '1fdd7bc6c56fadedb703f16bd21feeb09ce7e9e08745ef6cc437139770b86b79', 'https://commons.wikimedia.org/wiki/File:Biryani_lahore.jpg', 'CC0', 'Tyba198', FALSE),
  ('categories/burgers.jpg', 'image/jpeg', 119200, 960, 720, 'c1e201e23340705c4b225e500f490dbe3e01404da8ecd9f68f158b3a8b76642d', 'https://commons.wikimedia.org/wiki/File:Cheeseburger_2.jpg', 'CC0', 'Kurtkaiser', FALSE),
  ('categories/hoppers.jpg', 'image/jpeg', 77942, 960, 720, '34d03bcb41e58349f0ba332e8e2de328c13a1aba029e9a766694193002060f02', 'https://commons.wikimedia.org/wiki/File:Appam_with_egg.jpg', 'CC0', 'Northwalker', FALSE),
  ('categories/fried-rice.jpg', 'image/jpeg', 111005, 960, 720, '107323ef6bcf2ddf41ad9c88501d630eddeb71ecb8b3800b0c329938a90d36eb', 'https://commons.wikimedia.org/wiki/File:Chicken_fried_rice_-_Stir_Fry_by_CK_2023-12-02.jpg', 'CC0', 'Andy Li', FALSE),
  ('categories/desserts.jpg', 'image/jpeg', 64519, 960, 720, '68973df743cc8a3921633c53cebf32eadee06dd9cd96d99cf3a29b65c6074d80', 'https://commons.wikimedia.org/wiki/File:Strawberry_sundae.jpg', 'CC0', 'Fumikas Sagisavas', FALSE),
  ('categories/beverages.jpg', 'image/jpeg', 93236, 960, 720, '25d1303c113fa204221cd7c9b3d6514feabc4a25f05a81e2a72891029fd8037a', 'https://commons.wikimedia.org/wiki/File:Iced_Coffee_20240730-135859.jpg', 'CC0', 'RegionVisitor90', FALSE)
ON CONFLICT (object_path) DO UPDATE SET
  content_type = EXCLUDED.content_type, size_bytes = EXCLUDED.size_bytes, sha256 = EXCLUDED.sha256,
  width = EXCLUDED.width, height = EXCLUDED.height, source_url = EXCLUDED.source_url,
  license = EXCLUDED.license, author = EXCLUDED.author;

UPDATE food_categories c SET image_object_path = v.path, updated_at = NOW()
FROM (VALUES
  ('cat-rice-curry', 'categories/rice-curry.jpg'),
  ('cat-kottu', 'categories/kottu.jpg'),
  ('cat-biriyani', 'categories/biriyani.jpg'),
  ('cat-burgers', 'categories/burgers.jpg'),
  ('cat-hoppers', 'categories/hoppers.jpg'),
  ('cat-fried-rice', 'categories/fried-rice.jpg'),
  ('cat-desserts', 'categories/desserts.jpg'),
  ('cat-beverages', 'categories/beverages.jpg')
) AS v(id, path) WHERE c.id = v.id;
COMMIT;
