// W0 Baseline Smoke Test — run with: node backend/test/w0_smoke.mjs
// Optional env vars: QUBE_API_ORIGIN, QUBE_WEB_ORIGIN

const api = (process.env.QUBE_API_ORIGIN ?? 'https://137-23-40-141.sslip.io').replace(/\/$/, '');
const web = (process.env.QUBE_WEB_ORIGIN ?? 'https://qube-three.vercel.app').replace(/\/$/, '');

const checks = [];

async function check(name, fn) {
  const started = Date.now();
  try {
    const detail = await fn();
    const ms = Date.now() - started;
    checks.push({ name, ok: true, ms, detail });
    console.log(`PASS  ${name} (${ms}ms) ${detail ?? ''}`);
  } catch (err) {
    const ms = Date.now() - started;
    checks.push({ name, ok: false, ms, detail: err.message });
    console.error(`FAIL  ${name} (${ms}ms) — ${err.message}`);
  }
}

function assert(cond, msg) {
  if (!cond) throw new Error(msg);
}

await check('Vercel frontend reachable', async () => {
  const res = await fetch(`${web}/`);
  assert(res.status === 200, `expected 200, got ${res.status}`);
  return `HTTP ${res.status}`;
});

await check('API /api/health', async () => {
  const res = await fetch(`${api}/api/health`, { headers: { Origin: web } });
  assert(res.status === 200, `expected 200, got ${res.status}`);
  const data = await res.json();
  assert(data.status === 'ok', `unexpected body: ${JSON.stringify(data)}`);
  return `ACAO=${res.headers.get('access-control-allow-origin') || 'MISSING'}`;
});

let firstTrackId = null;

await check('API /api/trending', async () => {
  const res = await fetch(`${api}/api/trending`, { headers: { Origin: web } });
  assert(res.status === 200, `expected 200, got ${res.status}`);
  const data = await res.json();
  assert(Array.isArray(data.tracks) && data.tracks.length > 0, 'no trending tracks');
  firstTrackId = data.tracks.find((t) => t.streamable)?.id ?? null;
  return `${data.tracks.length} tracks`;
});

await check('API /api/search?q=Atif+Aslam', async () => {
  const res = await fetch(`${api}/api/search?q=Atif+Aslam`, { headers: { Origin: web } });
  assert(res.status === 200, `expected 200, got ${res.status}`);
  const data = await res.json();
  assert(Array.isArray(data.tracks), 'missing tracks array');
  return `${data.tracks.length} tracks`;
});

await check('API /api/home', async () => {
  const res = await fetch(`${api}/api/home`, { headers: { Origin: web } });
  assert(res.status === 200, `expected 200, got ${res.status}`);
  const data = await res.json();
  assert(Array.isArray(data.recommendations), 'missing recommendations');
  return `${data.recommendations.length} recs, server ${data.latencyMs ?? '?'}ms`;
});

await check('API /api/playback/:id', async () => {
  assert(firstTrackId, 'no streamable track from /api/trending');
  const res = await fetch(`${api}/api/playback/${encodeURIComponent(firstTrackId)}`);
  assert(res.status === 200, `expected 200, got ${res.status}`);
  const data = await res.json();
  assert(Array.isArray(data.sources) && data.sources[0]?.url?.startsWith('https://'), 'invalid stream URL');
  return firstTrackId;
});

for (const route of ['/api/library', '/api/profile/taste']) {
  await check(`Auth boundary ${route} (unauth -> 401)`, async () => {
    const res = await fetch(`${api}${route}`);
    assert(res.status === 401, `expected 401, got ${res.status}`);
    return 'HTTP 401';
  });
}

await check('CORS preflight DELETE /api/events', async () => {
  const res = await fetch(`${api}/api/events`, {
    method: 'OPTIONS',
    headers: {
      Origin: web,
      'Access-Control-Request-Method': 'DELETE',
      'Access-Control-Request-Headers': 'Authorization,Content-Type',
    },
  });
  const acao = res.headers.get('access-control-allow-origin');
  const acam = res.headers.get('access-control-allow-methods') ?? '';
  const acac = res.headers.get('access-control-allow-credentials');
  assert(acao === web, `ACAO=${acao ?? 'MISSING'} (expected ${web})`);
  assert(acam.includes('DELETE'), `DELETE missing from ACAM=${acam}`);
  assert(acac === 'true', `ACAC=${acac ?? 'MISSING'} (expected true)`);
  return `ACAO=${acao} ACAM=${acam} ACAC=${acac}`;
});

const failed = checks.filter((c) => !c.ok);
console.log(`\nSummary: ${checks.length - failed.length}/${checks.length} passed.`);
process.exit(failed.length > 0 ? 1 : 0);
