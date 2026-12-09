-- Photo-only edition: each collection records whether its evidence is a video (default) or staged photos.
ALTER TABLE transactions ADD COLUMN IF NOT EXISTS evidence_mode text NOT NULL DEFAULT 'video'
  CHECK (evidence_mode IN ('video', 'photo'));

-- Physical tamper-evident seal number and the witness who saw the sealing (photo mode)
ALTER TABLE sub_transactions ADD COLUMN IF NOT EXISTS seal_no text;
ALTER TABLE sub_transactions ADD COLUMN IF NOT EXISTS witness jsonb;

-- Lab re-enters the seal number it finds on the packet
ALTER TABLE lab_receipts ADD COLUMN IF NOT EXISTS seal_no_checked text;
ALTER TABLE lab_receipts ADD COLUMN IF NOT EXISTS seal_no_match boolean;

ALTER TABLE media DROP CONSTRAINT IF EXISTS media_kind_check;
ALTER TABLE media ADD CONSTRAINT media_kind_check CHECK (kind IN ('photo','video','reprint_video','lab_video','lab_photo'));

-- Seal number, witness and evidence mode cannot change once sealed
CREATE OR REPLACE FUNCTION pb_sealed_extra_guard() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF OLD.status = 'sealed' AND (NEW.seal_no IS DISTINCT FROM OLD.seal_no OR NEW.witness IS DISTINCT FROM OLD.witness) THEN
    RAISE EXCEPTION 'sealed sample % is immutable', OLD.sample_code;
  END IF;
  RETURN NEW;
END $$;
DROP TRIGGER IF EXISTS sub_sealed_extra_guard ON sub_transactions;
CREATE TRIGGER sub_sealed_extra_guard BEFORE UPDATE ON sub_transactions
  FOR EACH ROW EXECUTE FUNCTION pb_sealed_extra_guard();

CREATE OR REPLACE FUNCTION pb_txn_mode_guard() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF NEW.evidence_mode IS DISTINCT FROM OLD.evidence_mode THEN
    RAISE EXCEPTION 'evidence mode of a collection cannot change';
  END IF;
  RETURN NEW;
END $$;
DROP TRIGGER IF EXISTS txn_mode_guard ON transactions;
CREATE TRIGGER txn_mode_guard BEFORE UPDATE ON transactions
  FOR EACH ROW EXECUTE FUNCTION pb_txn_mode_guard();
