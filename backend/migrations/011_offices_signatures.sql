-- Regional office address (printed on the proforma) and officer details
ALTER TABLE regions ADD COLUMN IF NOT EXISTS address text;
ALTER TABLE regions ADD COLUMN IF NOT EXISTS officer_name text;
ALTER TABLE regions ADD COLUMN IF NOT EXISTS phone text;
ALTER TABLE regions ADD COLUMN IF NOT EXISTS email text;

-- Signatures of the witness and of the sample collector (photo process)
ALTER TABLE media DROP CONSTRAINT IF EXISTS media_kind_check;
ALTER TABLE media ADD CONSTRAINT media_kind_check
  CHECK (kind IN ('photo','video','reprint_video','lab_video','lab_photo','point_photo','signature'));
