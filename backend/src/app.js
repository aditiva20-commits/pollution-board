import express from 'express';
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

export function createApp() {
  const app = express();
  app.set('trust proxy', 1);
  app.use(helmet({ crossOriginResourcePolicy: false }));
  app.use(cors({ origin: config.corsOrigin === '*' ? true : config.corsOrigin.split(',') }));
  app.use(express.json({ limit: '1mb' }));

  app.get('/health', (_req, res) => res.json({ ok: true, service: 'pollution-board-api' }));

  const api = express.Router();
  api.use(authRoutes);                 // /regions, /auth/login are public; /me is protected inside
  api.use(requireAuth);
  api.use(txnRoutes);
  api.use(subRoutes);
  api.use(reprintRoutes);
  api.use(sampleRoutes);
  api.use(userRoutes);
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
