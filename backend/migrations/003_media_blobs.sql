-- Evidence file contents, used when STORAGE_DRIVER=postgres (hosts without a persistent disk, e.g. Render free).
CREATE TABLE media_blobs (
  storage_key text NOT NULL,
  part        int  NOT NULL,
  data        bytea NOT NULL,
  PRIMARY KEY (storage_key, part)
);
ALTER TABLE media_blobs ENABLE ROW LEVEL SECURITY;
CREATE TRIGGER media_blobs_append_only BEFORE UPDATE OR DELETE ON media_blobs
  FOR EACH ROW EXECUTE FUNCTION pb_forbid_change();
