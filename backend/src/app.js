import fs from 'node:fs';
import express from 'express';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import cors from 'cors';
import helmet from 'helmet';
import multer from 'multer';
import { config } from './config.js';
import { requireAuth } from './auth.js';
import { HttpError } from './util.js';
import authRoutes from './routes/auth.js';
import txnRoutes from './routes/transactions.js';
import subRoutes from './routes/subs.js';
import reprintRoutes from './routes/reprints.js';
import sampleRoutes from './routes/samples.js';
import userRoutes from './routes/users.js';
import reportRoutes from './routes/reports.js';
import uploadRoutes from './routes/uploads.js';
import placeRoutes from './routes/places.js';

// Web portal files: PORTAL_DIR if set, else backend/public, else ../web (repo with frontend/backend/web folders).
const here = path.dirname(fileURLToPath(import.meta.url));
const publicDir = [process.env.PORTAL_DIR, path.join(here, '..', 'public'), path.join(here, '..', '..', 'web')]
  .find((d) => d && fs.existsSync(path.join(d, 'index.html'))) || path.join(here, '..', 'public');

export function createApp() {
  const app = express();
  app.set('trust proxy', 1);
  app.use(helmet({
    crossOriginResourcePolicy: false,
    contentSecurityPolicy: {
      directives: {
        defaultSrc: ["'self'"], scriptSrc: ["'self'"], styleSrc: ["'self'"], styleSrcAttr: ["'unsafe-inline'"],
        imgSrc: ["'self'", 'data:', 'blob:'], mediaSrc: ["'self'", 'blob:'], connectSrc: ["'self'"],
        fontSrc: ["'self'"], objectSrc: ["'none'"], frameAncestors: ["'none'"], baseUri: ["'self'"], formAction: ["'self'"],
      },
    },
  }));
  app.use(cors({ origin: config.corsOrigin === '*' ? true : config.corsOrigin.split(',') }));
  app.use(express.json({ limit: '1mb' }));

  // Web portal (static files): https://<server>/
  app.use(express.static(publicDir, { maxAge: '5m', index: 'index.html' }));

  app.get('/health', (_req, res) => res.json({ ok: true, service: 'pollution-board-api' }));

  const api = express.Router();
  api.use(authRoutes);                 // /regions, /auth/login are public; /me is protected inside
  api.use(requireAuth);
  api.use(txnRoutes);
  api.use(subRoutes);
  api.use(reprintRoutes);
  api.use(sampleRoutes);
  api.use(userRoutes);
  api.use(reportRoutes);
  api.use(uploadRoutes);
  api.use(placeRoutes);
  app.use('/api', api);

  app.use((_req, _res, next) => next(new HttpError(404, 'Not found', 'not_found')));
  // eslint-disable-next-line no-unused-vars
  app.use((err, _req, res, _next) => {
    if (err instanceof multer.MulterError) {
      return res.status(err.code === 'LIMIT_FILE_SIZE' ? 413 : 400).json({ error: err.message, code: err.code });
    }
    if (err.type === 'entity.parse.failed') return res.status(400).json({ error: 'Invalid JSON', code: 'bad_json' });
    if (err instanceof HttpError) return res.status(err.status).json({ error: err.message, code: err.code });
    if (err.code === '22P02') return res.status(400).json({ error: 'Invalid identifier', code: 'bad_id' });
    if (/immutable|append-only|cannot be deleted/.test(err.message || '')) return res.status(409).json({ error: err.message, code: 'immutable' });
    console.error(err);
    res.status(500).json({ error: 'Server error', code: 'server_error' });
  });
  return app;
}
