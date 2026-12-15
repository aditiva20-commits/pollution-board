-- New flow: establishment → tests → each test has its own collection points (live GPS + one photo each).
ALTER TABLE collection_points ADD COLUMN IF NOT EXISTS sub_id uuid REFERENCES sub_transactions(id);
ALTER TABLE collection_points ADD COLUMN IF NOT EXISTS photo_media_id uuid REFERENCES media(id);
ALTER TABLE collection_points ALTER COLUMN txn_id DROP NOT NULL;
ALTER TABLE collection_points DROP CONSTRAINT IF EXISTS collection_points_txn_id_seq_key;
CREATE UNIQUE INDEX IF NOT EXISTS cp_txn_seq_uq ON collection_points(txn_id, seq) WHERE sub_id IS NULL;
CREATE UNIQUE INDEX IF NOT EXISTS cp_sub_seq_uq ON collection_points(sub_id, seq) WHERE sub_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS cp_sub_idx ON collection_points(sub_id);

-- tests created from now on must have at least one collection point (with photo) before sealing
ALTER TABLE sub_transactions ADD COLUMN IF NOT EXISTS points_required boolean NOT NULL DEFAULT false;

ALTER TABLE media DROP CONSTRAINT IF EXISTS media_kind_check;
ALTER TABLE media ADD CONSTRAINT media_kind_check CHECK (kind IN ('photo','video','reprint_video','lab_video','lab_photo','point_photo'));

-- points of a sealed test cannot change
CREATE OR REPLACE FUNCTION pb_point_guard() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE st text;
BEGIN
  SELECT status INTO st FROM sub_transactions WHERE id = COALESCE(NEW.sub_id, OLD.sub_id);
  IF st = 'sealed' THEN RAISE EXCEPTION 'collection points of a sealed sample are immutable'; END IF;
  RETURN COALESCE(NEW, OLD);
END $$;
DROP TRIGGER IF EXISTS cp_sealed_guard ON collection_points;
CREATE TRIGGER cp_sealed_guard BEFORE INSERT OR UPDATE OR DELETE ON collection_points
  FOR EACH ROW EXECUTE FUNCTION pb_point_guard();
