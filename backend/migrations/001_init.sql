-- Pollution Board – sample custody database (PostgreSQL 13+)
-- Design goals: every custody action is recorded, sealed samples are immutable,
-- original labels print once (enforced by the database), reprints need approval.

CREATE TYPE user_role      AS ENUM ('officer','supervisor','lab','admin');
CREATE TYPE sub_status     AS ENUM ('open','in_progress','sealed');
CREATE TYPE reprint_status AS ENUM ('pending','approved','rejected','printed');

CREATE TABLE regions (
  code    text PRIMARY KEY,
  name    text NOT NULL,
  lat     double precision,
  lng     double precision,
  active  boolean NOT NULL DEFAULT true
);

CREATE TABLE users (
  id             serial PRIMARY KEY,
  emp_code       text NOT NULL UNIQUE,
  name           text NOT NULL,
  email          text NOT NULL,
  mobile         text NOT NULL,
  password_hash  text NOT NULL,
  region_code    text NOT NULL REFERENCES regions(code),
  role           user_role NOT NULL,
  active         boolean NOT NULL DEFAULT true,
  failed_logins  int NOT NULL DEFAULT 0,
  locked_until   timestamptz,
  created_at     timestamptz NOT NULL DEFAULT now()
);
CREATE UNIQUE INDEX users_email_uq ON users (lower(email));

-- Sub-transaction catalogue (soil, water, …). fields = form definition used by the app.
CREATE TABLE test_types (
  code         text PRIMARY KEY,
  short        text NOT NULL UNIQUE,
  name         text NOT NULL,
  description  text,
  fields       jsonb NOT NULL DEFAULT '[]',
  sort         int NOT NULL DEFAULT 0,
  active       boolean NOT NULL DEFAULT true
);

CREATE TABLE txn_counters (
  region_code text NOT NULL,
  yymm        text NOT NULL,
  last        int  NOT NULL,
  PRIMARY KEY (region_code, yymm)
);

CREATE TABLE transactions (
  id            uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  txn_no        text NOT NULL UNIQUE,
  region_code   text NOT NULL REFERENCES regions(code),
  purpose       text NOT NULL,
  site_name     text NOT NULL,
  owner_name    text,
  owner_mobile  text,
  village       text NOT NULL,
  district      text NOT NULL,
  address       text,
  created_by    int  NOT NULL REFERENCES users(id),
  created_at    timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX transactions_region_idx ON transactions (region_code, created_at DESC);

CREATE TABLE sub_transactions (
  id                 uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  txn_id             uuid NOT NULL REFERENCES transactions(id),
  test_code          text NOT NULL REFERENCES test_types(code),
  sample_code        text NOT NULL UNIQUE,
  status             sub_status NOT NULL DEFAULT 'open',
  step               smallint NOT NULL DEFAULT 1,
  officer_id         int REFERENCES users(id),
  started_at         timestamptz,
  fields             jsonb NOT NULL DEFAULT '{}',
  remarks            text,
  gps_lat            double precision,
  gps_lng            double precision,
  gps_accuracy       real,
  gps_captured_at    timestamptz,
  gps_mocked         boolean,
  video_gps_lat      double precision,
  video_gps_lng      double precision,
  video_gps_accuracy real,
  video_distance_m   real,
  checklist          jsonb,
  sealed_at          timestamptz,
  seal_hash          text,
  created_at         timestamptz NOT NULL DEFAULT now(),
  updated_at         timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX sub_txn_idx ON sub_transactions (txn_id);

CREATE TABLE reprint_requests (
  id               uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  sub_id           uuid NOT NULL REFERENCES sub_transactions(id),
  seq_no           int  NOT NULL,
  copies           text[] NOT NULL,
  reason           text NOT NULL,
  requested_by     int  NOT NULL REFERENCES users(id),
  requested_at     timestamptz NOT NULL DEFAULT now(),
  status           reprint_status NOT NULL DEFAULT 'pending',
  decided_by       int REFERENCES users(id),
  decided_at       timestamptz,
  decision_remark  text,
  completed_at     timestamptz,
  UNIQUE (sub_id, seq_no)
);
CREATE INDEX reprint_status_idx ON reprint_requests (status);

CREATE TABLE media (
  id           uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  sub_id       uuid NOT NULL REFERENCES sub_transactions(id),
  reprint_id   uuid REFERENCES reprint_requests(id),
  kind         text NOT NULL CHECK (kind IN ('photo','video','reprint_video')),
  sha256       text NOT NULL,
  size_bytes   bigint NOT NULL,
  mime         text,
  storage_key  text NOT NULL,
  captured_at  timestamptz,
  duration_ms  int,
  source       text,            -- in_app_camera | device_picker
  meta         jsonb NOT NULL DEFAULT '{}',
  uploaded_by  int NOT NULL REFERENCES users(id),
  uploaded_at  timestamptz NOT NULL DEFAULT now(),
  deleted_at   timestamptz
);
CREATE INDEX media_sub_idx ON media (sub_id);

CREATE TABLE label_prints (
  id               bigserial PRIMARY KEY,
  sub_id           uuid NOT NULL REFERENCES sub_transactions(id),
  copy             char(1) NOT NULL CHECK (copy IN ('H','V')),
  reprint_id       uuid REFERENCES reprint_requests(id),
  reprint_no       int NOT NULL DEFAULT 0,
  status           text NOT NULL DEFAULT 'sent' CHECK (status IN ('sent','failed')),
  printed_by       int NOT NULL REFERENCES users(id),
  printed_at       timestamptz NOT NULL DEFAULT now(),
  printer          text,
  video_offset_ms  int
);
-- An original label (H or V) can be issued only once; a failed attempt does not count.
CREATE UNIQUE INDEX label_original_once ON label_prints (sub_id, copy) WHERE reprint_no = 0 AND status = 'sent';
-- Each approved reprint issues each of its copies only once.
CREATE UNIQUE INDEX label_reprint_once  ON label_prints (reprint_id, copy) WHERE reprint_id IS NOT NULL AND status = 'sent';

-- Hash-chained, append-only custody log
CREATE TABLE custody_events (
  id               bigserial PRIMARY KEY,
  sub_id           uuid NOT NULL REFERENCES sub_transactions(id),
  at               timestamptz NOT NULL,
  client_at        timestamptz,
  actor_id         int REFERENCES users(id),
  type             text NOT NULL,
  message          text NOT NULL,
  video_offset_ms  int,
  data             jsonb,
  prev_hash        text,
  hash             text NOT NULL
);
CREATE INDEX custody_sub_idx ON custody_events (sub_id, id);

CREATE TABLE lab_receipts (
  sub_id            uuid PRIMARY KEY REFERENCES sub_transactions(id),
  received_by       int NOT NULL REFERENCES users(id),
  received_at       timestamptz NOT NULL DEFAULT now(),
  seal_condition    text NOT NULL CHECK (seal_condition IN ('intact','damaged')),
  remark            text,
  integrity_ok      boolean,
  integrity_report  jsonb
);

-- ---------- tamper protection inside the database ----------
CREATE FUNCTION pb_forbid_change() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN RAISE EXCEPTION 'table % is append-only', TG_TABLE_NAME; END $$;

CREATE TRIGGER custody_events_append_only BEFORE UPDATE OR DELETE ON custody_events
  FOR EACH ROW EXECUTE FUNCTION pb_forbid_change();
CREATE TRIGGER lab_receipts_append_only BEFORE UPDATE OR DELETE ON lab_receipts
  FOR EACH ROW EXECUTE FUNCTION pb_forbid_change();

-- label_prints: only allowed change is sent -> failed (printer jam), nothing else, no deletes
CREATE FUNCTION pb_label_guard() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF TG_OP = 'DELETE' THEN RAISE EXCEPTION 'label prints cannot be deleted'; END IF;
  IF OLD.status = 'sent' AND NEW.status = 'failed'
     AND NEW.sub_id = OLD.sub_id AND NEW.copy = OLD.copy AND NEW.printed_at = OLD.printed_at
     AND NEW.reprint_no = OLD.reprint_no AND NEW.printed_by = OLD.printed_by THEN
    RETURN NEW;
  END IF;
  RAISE EXCEPTION 'label prints are immutable';
END $$;
CREATE TRIGGER label_prints_guard BEFORE UPDATE OR DELETE ON label_prints
  FOR EACH ROW EXECUTE FUNCTION pb_label_guard();

-- sealed samples: evidence columns frozen
CREATE FUNCTION pb_sealed_guard() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF TG_OP = 'DELETE' THEN RAISE EXCEPTION 'samples cannot be deleted'; END IF;
  IF OLD.status = 'sealed' AND (
       NEW.status IS DISTINCT FROM OLD.status OR NEW.fields IS DISTINCT FROM OLD.fields
    OR NEW.remarks IS DISTINCT FROM OLD.remarks OR NEW.gps_lat IS DISTINCT FROM OLD.gps_lat
    OR NEW.gps_lng IS DISTINCT FROM OLD.gps_lng OR NEW.officer_id IS DISTINCT FROM OLD.officer_id
    OR NEW.sealed_at IS DISTINCT FROM OLD.sealed_at OR NEW.seal_hash IS DISTINCT FROM OLD.seal_hash
    OR NEW.checklist IS DISTINCT FROM OLD.checklist OR NEW.sample_code IS DISTINCT FROM OLD.sample_code) THEN
    RAISE EXCEPTION 'sealed sample % is immutable', OLD.sample_code;
  END IF;
  NEW.updated_at := now();
  RETURN NEW;
END $$;
CREATE TRIGGER sub_sealed_guard BEFORE UPDATE OR DELETE ON sub_transactions
  FOR EACH ROW EXECUTE FUNCTION pb_sealed_guard();

-- media: hashes and file keys never change; no hard deletes
CREATE FUNCTION pb_media_guard() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF TG_OP = 'DELETE' THEN RAISE EXCEPTION 'media cannot be deleted'; END IF;
  IF NEW.sha256 IS DISTINCT FROM OLD.sha256 OR NEW.storage_key IS DISTINCT FROM OLD.storage_key
     OR NEW.sub_id IS DISTINCT FROM OLD.sub_id OR NEW.kind IS DISTINCT FROM OLD.kind THEN
    RAISE EXCEPTION 'media evidence is immutable';
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER media_guard BEFORE UPDATE OR DELETE ON media
  FOR EACH ROW EXECUTE FUNCTION pb_media_guard();

