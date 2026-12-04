import 'dotenv/config';

const required = (k, fallback) => {
  const v = process.env[k] ?? fallback;
  if (v === undefined) throw new Error(`Missing environment variable ${k}`);
  return v;
};

export const config = {
  port: Number(process.env.PORT || 8080),
  databaseUrl: required('DATABASE_URL', 'postgres://pb:pb@localhost:5432/pollution_board'),
  jwtSecret: required('JWT_SECRET', process.env.NODE_ENV === 'production' ? undefined : 'dev-only-change-me'),
  jwtTtl: process.env.JWT_TTL || '12h',
  storageDir: process.env.STORAGE_DIR || './storage',
  maxUploadMb: Number(process.env.MAX_UPLOAD_MB || 600),
  minPhotos: Number(process.env.MIN_PHOTOS || 2),
  maxPhotos: Number(process.env.MAX_PHOTOS || 15),
  gpsMaxAccuracyM: Number(process.env.GPS_MAX_ACCURACY_M || 100),
  locationMismatchM: Number(process.env.LOCATION_MISMATCH_M || 150),
  printFailWindowMin: Number(process.env.PRINT_FAIL_WINDOW_MIN || 5),
  corsOrigin: process.env.CORS_ORIGIN || '*',
};
