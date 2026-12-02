// Local stand-in for the part of Supabase's API this app uses: calling database
// functions at /rest/v1/rpc/<name>. DEVELOPMENT ONLY.
//
// It runs each call the way Supabase does: inside a transaction, as the role the key
// maps to (publishable key -> anon, secret key -> service_role), with the request's
// JWT claims set, so row-level security and grants apply exactly as in production.
//
//   DEV_DB=nwtk_dev node scripts/dev-api.mjs
import http from 'node:http';
import pg from 'pg';

const PORT = Number(process.env.DEV_API_PORT ?? 54321);
const DB = process.env.DEV_DB ?? 'nwtk_dev';
const KEYS = {
  [process.env.DEV_PUBLISHABLE_KEY ?? 'sb_publishable_local_dev']: 'anon',
  [process.env.DEV_SECRET_KEY ?? 'sb_secret_local_dev']: 'service_role',
};

const pool = new pg.Pool({
  host: process.env.PGHOST ?? '/var/run/postgresql',
  user: process.env.PGUSER ?? 'root',
  database: DB,
  max: 10,
});
const NAME = /^[a-z_][a-z0-9_]{0,62}$/;

// PostgREST-style status codes for the SQLSTATEs our functions raise.
function statusFor(code, role) {
  if (code === '42501') return role === 'anon' ? 401 : 403;
  if (code === 'P0002') return 404;
  if (code?.startsWith('22') || code?.startsWith('23')) return 400;
  if (code === '42883') return 404; // function does not exist
  return 500;
}

function send(res, status, body) {
  res.writeHead(status, { 'content-type': 'application/json' });
  res.end(body === undefined ? '' : JSON.stringify(body));
}

function roleFor(req) {
  const apikey = req.headers.apikey;
  const bearer = (req.headers.authorization ?? '').replace(/^Bearer\s+/i, '');
  return KEYS[apikey] ?? KEYS[bearer] ?? null;
}

async function readBody(req) {
  const chunks = [];
  for await (const chunk of req) chunks.push(chunk);
  const text = Buffer.concat(chunks).toString('utf8');
  return text ? JSON.parse(text) : {};
}

async function callFunction(fn, args, role) {
  const client = await pool.connect();
  try {
    await client.query('begin');
    await client.query(`set local role ${role}`);
    await client.query("select set_config('request.jwt.claims', $1, true)", [JSON.stringify({ role })]);

    const meta = await client.query(
      `select p.proretset as set, p.prorettype = 'void'::regtype as void
       from pg_proc p join pg_namespace n on n.oid = p.pronamespace
       where n.nspname = 'public' and p.proname = $1 limit 1`,
      [fn],
    );
    if (meta.rowCount === 0) {
      const error = new Error(`Could not find the function public.${fn}`);
      error.code = '42883';
      throw error;
    }

    const names = Object.keys(args);
    for (const name of names) {
      if (!NAME.test(name)) throw Object.assign(new Error(`Bad argument name ${name}`), { code: '22023' });
    }
    const values = names.map((name) => {
      const value = args[name];
      if (value === null || value === undefined) return null;
      if (Array.isArray(value)) return `{${value.join(',')}}`;
      if (typeof value === 'object') return JSON.stringify(value);
      return String(value);
    });
    const call = `public.${fn}(${names.map((name, i) => `${name} => $${i + 1}`).join(', ')})`;
    const { set, void: isVoid } = meta.rows[0];
    const sql = set
      ? `select coalesce(json_agg(t), '[]'::json) as result from ${call} t`
      : isVoid
        ? `select ${call}, null::json as result`
        : `select to_json(${call}) as result`;

    const result = await client.query(sql, values);
    await client.query('commit');
    return result.rows[0]?.result ?? null;
  } catch (error) {
    await client.query('rollback').catch(() => {});
    throw error;
  } finally {
    client.release();
  }
}

const server = http.createServer(async (req, res) => {
  const url = new URL(req.url, `http://${req.headers.host}`);
  const match = url.pathname.match(/^\/rest\/v1\/rpc\/([a-z_][a-z0-9_]*)$/);
  if (!match) return send(res, 404, { code: 'PGRST', message: 'Only /rest/v1/rpc/<function> is supported locally' });

  const role = roleFor(req);
  if (!role) return send(res, 401, { code: 'PGRST301', message: 'Invalid API key' });

  try {
    const args = req.method === 'GET' ? Object.fromEntries(url.searchParams) : await readBody(req);
    const result = await callFunction(match[1], args, role);
    return send(res, 200, result);
  } catch (error) {
    const status = statusFor(error.code, role);
    return send(res, status, { code: error.code ?? 'XX000', message: error.message, details: null, hint: null });
  }
});

server.listen(PORT, '127.0.0.1', () => {
  console.log(`Local API on http://127.0.0.1:${PORT} (database ${DB})`);
});

// Stand-in for Supabase Cron (see the cron_schedules migration).
function every(seconds, sql) {
  setInterval(() => {
    pool.query(sql).catch((error) => console.error(`${sql}: ${error.message}`));
  }, seconds * 1000);
}
every(10, 'select private.refresh_counts()');
every(60, 'select private.refresh_state_counts()');
every(60, 'select private.integrity_scan()');
