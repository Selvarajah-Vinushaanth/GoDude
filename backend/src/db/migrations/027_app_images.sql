-- Named image slots for app-level imagery (e.g. the Home screen service tiles).
-- Slot keys are defined by the apps ('home.service.food', ...); which picture
-- fills a slot is data: change image_object_path (an object registered in
-- media_assets) and the apps pick it up without a release. Schema only.
CREATE TABLE IF NOT EXISTS app_images (
  slot               TEXT PRIMARY KEY,
  image_object_path  TEXT NOT NULL REFERENCES media_assets(object_path)
                       ON UPDATE CASCADE ON DELETE CASCADE,
  is_active          BOOLEAN NOT NULL DEFAULT TRUE,
  updated_at         TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  CONSTRAINT app_images_slot_chk CHECK (slot ~ '^[a-z0-9][a-z0-9._-]*$')
);
