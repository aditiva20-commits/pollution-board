-- OTP login (no passwords), revocable sessions, resumable uploads, lab receiving video.

ALTER TABLE users ALTER COLUMN password_hash DROP NOT NULL;
UPDATE users SET password_hash = NULL;   -- passwords are no longer used anywhere
CREATE UNIQUE INDEX IF NOT EXISTS users_mobile_region_uq ON users (region_code, mobile) WHERE active;

-- One-time passwords: only a salted hash is stored; single use; 5 tries; short expiry.
CREATE TABLE otp_codes (
  id           uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id      int  NOT NULL REFERENCES users(id),
  code_hash    text NOT NULL,
  channel      text NOT NULL,            -- sms | email | test
  sent_to      text NOT NULL,            -- masked destination, for audit
  created_at   timestamptz NOT NULL DEFAULT now(),
  expires_at   timestamptz NOT NULL,
  attempts     int NOT NULL DEFAULT 0,
  used_at      timestamptz,
  ip           text
);
CREATE INDEX otp_user_idx ON otp_codes (user_id, created_at DESC);

-- Server-side sessions: every access token carries a session id that is checked on each request,
-- so signing out, disabling a user or "sign out everywhere" takes effect immediately.
CREATE TABLE sessions (
  id           uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id      int  NOT NULL REFERENCES users(id),
  created_at   timestamptz NOT NULL DEFAULT now(),
  last_seen_at timestamptz NOT NULL DEFAULT now(),
  expires_at   timestamptz NOT NULL,
  revoked_at   timestamptz,
  client       text,                     -- app / portal
  user_agent   text,
  ip           text
);
CREATE INDEX sessions_user_idx ON sessions (user_id);

-- Resumable (chunked) uploads for large videos over unreliable field networks.
CREATE TABLE upload_sessions (
  id           uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  sub_id       uuid NOT NULL REFERENCES sub_transactions(id),
  user_id      int  NOT NULL REFERENCES users(id),
  kind         text NOT NULL,
  size_bytes   bigint NOT NULL,
  chunk_bytes  int NOT NULL,
  sha256       text NOT NULL,
  mime         text,
  fields       jsonb NOT NULL DEFAULT '{}',
  created_at   timestamptz NOT NULL DEFAULT now(),
  completed_at timestamptz,
  media_id     uuid
);
CREATE TABLE upload_parts (
  upload_id uuid NOT NULL REFERENCES upload_sessions(id) ON DELETE CASCADE,
  idx       int  NOT NULL,
  data      bytea NOT NULL,
  PRIMARY KEY (upload_id, idx)
);

-- Lab receiving video
ALTER TABLE media DROP CONSTRAINT IF EXISTS media_kind_check;
ALTER TABLE media ADD CONSTRAINT media_kind_check CHECK (kind IN ('photo','video','reprint_video','lab_video'));

DO $$
DECLARE t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['otp_codes','sessions','upload_sessions','upload_parts'] LOOP
    EXECUTE format('ALTER TABLE %I ENABLE ROW LEVEL SECURITY', t);
  END LOOP;
END $$;
