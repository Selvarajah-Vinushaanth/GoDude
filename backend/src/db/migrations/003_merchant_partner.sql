-- Add restaurant ownership link for Restaurant Partner App
ALTER TABLE restaurants
  ADD COLUMN IF NOT EXISTS owner_user_id UUID REFERENCES users(id) ON DELETE SET NULL;

CREATE INDEX IF NOT EXISTS idx_restaurants_owner ON restaurants (owner_user_id);
