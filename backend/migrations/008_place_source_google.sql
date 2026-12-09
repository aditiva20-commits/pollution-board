-- Establishments can also come from Google Places (when a key is configured)
ALTER TABLE transactions DROP CONSTRAINT IF EXISTS transactions_site_place_source_check;
ALTER TABLE transactions ADD CONSTRAINT transactions_site_place_source_check CHECK (site_place_source IN ('osm','google','manual'));
