-- One-time cleanup requested by the owner on 2 Dec 2026: remove a TEST groundwater sample
-- uploaded by mistake at the "Jindal" site. Runs once. Deletes only if exactly one sample matches.
CREATE TABLE IF NOT EXISTS maintenance_log (id serial PRIMARY KEY, at timestamptz NOT NULL DEFAULT now(), note text NOT NULL);
ALTER TABLE maintenance_log ENABLE ROW LEVEL SECURITY;

DO $$
DECLARE n int; sid uuid; code text;
BEGIN
  SELECT count(*) INTO n FROM sub_transactions s JOIN transactions t ON t.id = s.txn_id
   WHERE s.test_code = 'GROUND_WATER' AND (t.site_name ILIKE '%jindal%' OR coalesce(t.owner_name,'') ILIKE '%jindal%');
  IF n <> 1 THEN
    INSERT INTO maintenance_log (note) VALUES (format('Jindal groundwater cleanup skipped: %s matching samples', n));
    RAISE NOTICE 'Jindal groundwater cleanup skipped: % matching samples', n;
    RETURN;
  END IF;
  SELECT s.id, s.sample_code INTO sid, code FROM sub_transactions s JOIN transactions t ON t.id = s.txn_id
   WHERE s.test_code = 'GROUND_WATER' AND (t.site_name ILIKE '%jindal%' OR coalesce(t.owner_name,'') ILIKE '%jindal%');

  ALTER TABLE media_blobs DISABLE TRIGGER USER;   ALTER TABLE media DISABLE TRIGGER USER;
  ALTER TABLE label_prints DISABLE TRIGGER USER;  ALTER TABLE custody_events DISABLE TRIGGER USER;
  ALTER TABLE lab_receipts DISABLE TRIGGER USER;  ALTER TABLE sub_transactions DISABLE TRIGGER USER;

  DELETE FROM media_blobs WHERE storage_key IN (SELECT storage_key FROM media WHERE sub_id = sid);
  DELETE FROM media WHERE sub_id = sid;
  DELETE FROM label_prints WHERE sub_id = sid;
  DELETE FROM custody_events WHERE sub_id = sid;
  DELETE FROM lab_receipts WHERE sub_id = sid;
  DELETE FROM reprint_requests WHERE sub_id = sid;
  DELETE FROM sub_transactions WHERE id = sid;

  ALTER TABLE media_blobs ENABLE TRIGGER USER;    ALTER TABLE media ENABLE TRIGGER USER;
  ALTER TABLE label_prints ENABLE TRIGGER USER;   ALTER TABLE custody_events ENABLE TRIGGER USER;
  ALTER TABLE lab_receipts ENABLE TRIGGER USER;   ALTER TABLE sub_transactions ENABLE TRIGGER USER;

  INSERT INTO maintenance_log (note) VALUES (format('Deleted test sample %s (groundwater, Jindal) at owner request', code));
  RAISE NOTICE 'Deleted test sample %', code;
END $$;
