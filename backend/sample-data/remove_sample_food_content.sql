-- Removes everything inserted by 001_sample_food_content.sql (and only that).
-- Real data is never flagged is_sample, so it is untouched.
BEGIN;
DELETE FROM food_items  WHERE is_sample;
DELETE FROM restaurants WHERE is_sample;
DELETE FROM food_categories WHERE is_sample;
-- Reference categories that were given a sample photo go back to "no photo".
UPDATE food_categories SET image_object_path = NULL, updated_at = NOW()
 WHERE image_object_path IN (SELECT object_path FROM media_assets WHERE is_sample);
DELETE FROM media_assets WHERE is_sample;
COMMIT;
-- Objects under gs://<bucket>/sample/ can be deleted with:
--   gcloud storage rm -r gs://<bucket>/sample/
