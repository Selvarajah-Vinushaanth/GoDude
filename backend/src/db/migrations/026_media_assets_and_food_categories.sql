-- Database-driven food content + private media (Google Cloud Storage) references.
--
-- * media_assets      : registry of objects that live in the private GCS bucket.
--                       Only registered paths can be served by GET /api/media/*.
--                       Stores provenance (source / licence / author) and a
--                       sample flag. NEVER stores image bytes.
-- * food_categories   : categories shown in the apps (previously hard-coded in Flutter).
-- * *_object_path     : GCS object path columns next to the existing legacy
--                       image_url / logo_url / cover_url text columns (which keep
--                       working for external URLs entered by merchants).
-- * is_sample         : marks demo rows so they can never be confused with, or
--                       leak into, real business data (see ALLOW_SAMPLE_CONTENT).
--
-- This migration contains schema + platform reference data only. It does NOT
-- insert any sample restaurants, food items or images.

CREATE TABLE IF NOT EXISTS media_assets (
  object_path   TEXT PRIMARY KEY,
  content_type  TEXT NOT NULL,
  size_bytes    INTEGER,
  width         INTEGER,
  height        INTEGER,
  sha256        TEXT,
  source_url    TEXT NOT NULL DEFAULT '',
  license       TEXT NOT NULL DEFAULT '',
  author        TEXT NOT NULL DEFAULT '',
  is_sample     BOOLEAN NOT NULL DEFAULT FALSE,
  created_at    TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  CONSTRAINT media_assets_path_chk CHECK (
    object_path ~ '^[A-Za-z0-9][A-Za-z0-9._/-]*$' AND object_path NOT LIKE '%..%'
  )
);

CREATE TABLE IF NOT EXISTS food_categories (
  id                 TEXT PRIMARY KEY,
  name               TEXT NOT NULL,
  search_query       TEXT NOT NULL DEFAULT '',
  illustration_type  TEXT NOT NULL DEFAULT 'kottu',
  image_object_path  TEXT REFERENCES media_assets(object_path)
                       ON UPDATE CASCADE ON DELETE SET NULL,
  sort_order         INTEGER NOT NULL DEFAULT 100,
  is_active          BOOLEAN NOT NULL DEFAULT TRUE,
  is_sample          BOOLEAN NOT NULL DEFAULT FALSE,
  created_at         TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at         TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_food_categories_active_order
  ON food_categories (is_active, sort_order, name);

ALTER TABLE food_items
  ADD COLUMN IF NOT EXISTS image_object_path TEXT
    REFERENCES media_assets(object_path) ON UPDATE CASCADE ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS is_sample BOOLEAN NOT NULL DEFAULT FALSE;

ALTER TABLE restaurants
  ADD COLUMN IF NOT EXISTS logo_object_path TEXT
    REFERENCES media_assets(object_path) ON UPDATE CASCADE ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS cover_object_path TEXT
    REFERENCES media_assets(object_path) ON UPDATE CASCADE ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS is_sample BOOLEAN NOT NULL DEFAULT FALSE;

CREATE INDEX IF NOT EXISTS idx_food_items_sample ON food_items (is_sample) WHERE is_sample;
CREATE INDEX IF NOT EXISTS idx_restaurants_sample ON restaurants (is_sample) WHERE is_sample;

-- Platform reference categories: exactly the eight the apps previously
-- hard-coded, so nothing changes for users until categories are edited in the DB.
INSERT INTO food_categories (id, name, search_query, illustration_type, sort_order) VALUES
  ('cat-rice-curry', 'Rice & Curry', 'Rice',        'lamprais',    10),
  ('cat-kottu',      'Kottu',        'Kottu',       'kottu',       20),
  ('cat-biriyani',   'Biriyani',     'Biriyani',    'biriyani',    30),
  ('cat-burgers',    'Burgers',      'Burger',      'burger',      40),
  ('cat-hoppers',    'Hoppers',      'Hopper',      'hoppers',     50),
  ('cat-fried-rice', 'Fried Rice',   'Fried Rice',  'fried_rice',  60),
  ('cat-desserts',   'Desserts',     'Wattalappan', 'wattalappan', 70),
  ('cat-beverages',  'Beverages',    'Faluda',      'faluda',      80)
ON CONFLICT (id) DO NOTHING;
