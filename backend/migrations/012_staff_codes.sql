-- Field staff with a personal (static) sign-in code until SMS is connected, and the Lucknow head office.
ALTER TABLE users ADD COLUMN IF NOT EXISTS designation text;
ALTER TABLE users ADD COLUMN IF NOT EXISTS static_otp_hash text;
INSERT INTO regions (code, name, address, lat, lng, active)
VALUES ('LHO', 'Head Office – Lucknow', 'Building No. TC-12V, Vibhuti Khand, Gomti Nagar, Lucknow-226010', 26.8597, 81.0060, true)
ON CONFLICT (code) DO NOTHING;
