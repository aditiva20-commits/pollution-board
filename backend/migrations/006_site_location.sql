-- Where a collection takes place: live GPS of the site and the establishment chosen from nearby places
-- (OpenStreetMap) or typed in by the officer.
ALTER TABLE transactions
  ADD COLUMN site_lat          double precision,
  ADD COLUMN site_lng          double precision,
  ADD COLUMN site_accuracy     real,
  ADD COLUMN site_mocked       boolean,
  ADD COLUMN site_place_source text CHECK (site_place_source IN ('osm','manual')),
  ADD COLUMN site_place_ref    text,
  ADD COLUMN site_category     text,
  ADD COLUMN site_place_distance_m real;
