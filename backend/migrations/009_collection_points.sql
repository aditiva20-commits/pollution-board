-- A collection (establishment visit) now has one or more collection points; each point has its own
-- location and the tests taken there. Older tests without a point keep point_id NULL.
CREATE TABLE IF NOT EXISTS collection_points (
  id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  txn_id      uuid NOT NULL REFERENCES transactions(id),
  seq         int NOT NULL,
  name        text NOT NULL,
  description text,
  lat         double precision NOT NULL,
  lng         double precision NOT NULL,
  accuracy    double precision,
  mocked      boolean NOT NULL DEFAULT false,
  created_by  int NOT NULL REFERENCES users(id),
  created_at  timestamptz NOT NULL DEFAULT now(),
  UNIQUE (txn_id, seq)
);
ALTER TABLE collection_points ENABLE ROW LEVEL SECURITY;
ALTER TABLE sub_transactions ADD COLUMN IF NOT EXISTS point_id uuid REFERENCES collection_points(id);
CREATE INDEX IF NOT EXISTS sub_point_idx ON sub_transactions(point_id);
CREATE INDEX IF NOT EXISTS txn_district_idx ON transactions(lower(district));
