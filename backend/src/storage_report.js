// Writes database usage to the server log at start-up (Render dashboard → Logs), so space can be watched
// without opening the database to outside connections.
import { query } from './db.js';

const LIMIT_MB = Number(process.env.DB_LIMIT_MB || 1024); // Render free Postgres = 1 GB

export async function storageReport() {
  const r = (await query(`SELECT pg_database_size(current_database()) AS db,
      (SELECT coalesce(sum(size_bytes),0) FROM media WHERE deleted_at IS NULL) AS media_active,
      (SELECT coalesce(sum(size_bytes),0) FROM media) AS media_all,
      (SELECT count(*) FROM transactions) AS txns, (SELECT count(*) FROM sub_transactions) AS subs,
      (SELECT count(*) FROM media) AS files`)).rows[0];
  const mb = (b) => (Number(b) / 1048576).toFixed(1);
  const pct = ((Number(r.db) / 1048576 / LIMIT_MB) * 100).toFixed(1);
  console.log(`storage: database ${mb(r.db)} MB of ${LIMIT_MB} MB (${pct}% used) · evidence files ${mb(r.media_all)} MB in ${r.files} files · ${r.txns} collections, ${r.subs} tests`);
  const t = (await query(`SELECT t.txn_no, t.site_name, t.evidence_mode, u.name AS by, t.created_at,
      (SELECT count(*) FROM sub_transactions s WHERE s.txn_id=t.id) AS subs,
      (SELECT coalesce(sum(m.size_bytes),0) FROM media m JOIN sub_transactions s ON s.id=m.sub_id WHERE s.txn_id=t.id) AS bytes
    FROM transactions t LEFT JOIN users u ON u.id=t.created_by ORDER BY t.created_at`)).rows;
  for (const x of t) console.log(`storage: ${x.txn_no} · ${x.site_name} · ${x.evidence_mode} · by ${x.by} · ${new Date(x.created_at).toISOString().slice(0, 10)} · ${x.subs} tests · ${mb(x.bytes)} MB`);
}
