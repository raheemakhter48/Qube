import { NextResponse } from 'next/server';
import { apiOrigin } from '../../../config.js';

const cookieName = 'qube_session';
const tokenPattern = /^[A-Za-z0-9_-]{43}$/;
const allowed = {
  GET: /^(?:auth\/session|library|web-vault|home|trending|search|queue|profile\/taste|mixes\/(?:daily|discover)|radio\/[^/]+|lyrics\/[^/]+|playback\/[^/]+)$/,
  POST: /^(?:auth\/(?:login|register|logout)|events|likes|feedback|profile\/reset|recommendations\/next|library\/import(?:-link)?)$/,
  PUT: /^(?:web-vault|queue|profile\/preferences|library\/imported-likes)$/,
  DELETE: /^(?:events)$/,
};

function json(data, status = 200) {
  return NextResponse.json(data, {
    status, headers: { 'Cache-Control': 'private, no-store' },
  });
}

function cookieOptions(request) {
  const local = /^(?:localhost|127\.0\.0\.1)(?::\d+)?$/.test(request.headers.get('host') ?? '');
  return {
    httpOnly: true, sameSite: 'lax', path: '/',
    secure: request.nextUrl.protocol === 'https:' || !local,
  };
}

function clearCookie(request, response) {
  response.cookies.set(cookieName, '', { ...cookieOptions(request), maxAge: 0 });
  return response;
}

function readSession(request) {
  const raw = request.cookies.get(cookieName)?.value;
  if (!raw || raw.length > 2048) return null;
  try {
    const session = JSON.parse(Buffer.from(raw, 'base64url').toString('utf8'));
    return typeof session.email === 'string' && tokenPattern.test(session.token) ? session : null;
  } catch {
    return null;
  }
}

function sameOrigin(request) {
  const origin = request.headers.get('origin');
  const site = request.headers.get('sec-fetch-site');
  if (!origin || (site && site !== 'same-origin')) return false;
  try {
    return new URL(origin).host === request.headers.get('host');
  } catch {
    return false;
  }
}

async function readBody(request) {
  if (!request.body) return undefined;
  const chunks = [];
  let length = 0;
  for await (const chunk of request.body) {
    length += chunk.byteLength;
    if (length > 256 * 1024) return null;
    chunks.push(chunk);
  }
  return Buffer.concat(chunks);
}

async function forward(request, { params }) {
  const { path: parts } = await params;
  if (parts.some((part) => part === '.' || part === '..' || part.includes('/'))) {
    return json({ message: 'Unknown Qube endpoint.' }, 404);
  }
  const path = parts.join('/');
  const method = request.method;
  if (!allowed[method]?.test(path)) return json({ message: 'Unknown Qube endpoint.' }, 404);
  if (method !== 'GET' && !sameOrigin(request)) {
    return json({ message: 'Open the Qube web player to continue.' }, 403);
  }

  const session = readSession(request);
  const restoring = path === 'auth/session';
  const loggingOut = path === 'auth/logout';
  const authenticating = path === 'auth/login' || path === 'auth/register';
  if (!session && restoring) return json({ account: null });
  if (!session && loggingOut) return clearCookie(request, json({ signedOut: true }));

  const apiPath = restoring ? 'library' : parts.map(encodeURIComponent).join('/');
  const url = new URL(`/api/${apiPath}`, apiOrigin);
  url.search = request.nextUrl.search;
  try {
    const body = await readBody(request);
    if (body === null) return json({ message: 'This request exceeds the size limit.' }, 413);
    const headers = {};
    if (session && !authenticating) headers.Authorization = `Bearer ${session.token}`;
    if (body !== undefined) headers['Content-Type'] = 'application/json';
    const upstream = await fetch(url, {
      method, body, headers, cache: 'no-store', redirect: 'error',
      signal: AbortSignal.timeout(path === 'library/import-link' ? 65_000 : 15_000),
    });
    if (loggingOut) return clearCookie(request, json({ signedOut: true }));
    if (upstream.status === 401 && !authenticating) {
      return restoring
        ? clearCookie(request, json({ account: null }))
        : json({ message: 'This request needs a valid Qube session.' }, 401);
    }
    const data = await upstream.json();
    if (!upstream.ok) return json(data, upstream.status);
    if (restoring) return json({ account: { email: session.email }, library: data });
    if (authenticating) {
      const { email } = JSON.parse(body.toString('utf8'));
      const normalizedEmail = email.trim().toLowerCase();
      const expiry = new Date(data.expiresAt);
      if (!tokenPattern.test(data.token) || !Number.isFinite(expiry.getTime()) || expiry <= new Date()) {
        return json({ message: 'The Qube API returned an invalid session.' }, 502);
      }
      const response = json({ email: normalizedEmail });
      const value = Buffer.from(JSON.stringify({ email: normalizedEmail, token: data.token })).toString('base64url');
      response.cookies.set(cookieName, value, { ...cookieOptions(request), expires: expiry });
      return response;
    }
    return json(data);
  } catch {
    if (loggingOut) return clearCookie(request, json({ signedOut: true }));
    return json({ message: 'Cannot reach the Qube API. Check that the backend is running.' }, 502);
  }
}

export const GET = forward;
export const POST = forward;
export const PUT = forward;
export const DELETE = forward;
