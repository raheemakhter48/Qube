import {
  BadRequestException, ConflictException, Injectable, UnauthorizedException,
} from '@nestjs/common';
import { createHash, randomBytes, randomUUID, scrypt, timingSafeEqual } from 'node:crypto';
import { promisify } from 'node:util';
import { Database } from './database.js';

const derive = promisify(scrypt);
const tokenHash = (token: string) => createHash('sha256').update(token).digest('hex');

function credentials(body: unknown) {
  if (typeof body !== 'object' || body === null) {
    throw new BadRequestException('Email and password are required.');
  }
  const { email, password } = body as Record<string, unknown>;
  if (typeof email !== 'string' || email.length > 254 ||
      !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email.trim()) ||
      typeof password !== 'string' || password.length < 12 ||
      Buffer.byteLength(password) > 256) {
    throw new BadRequestException('Enter an email and a password of at least 12 characters.');
  }
  return { email: email.trim().toLowerCase(), password };
}

@Injectable()
export class Accounts {
  constructor(private readonly db: Database) {}

  async register(body: unknown) {
    const { email, password } = credentials(body);
    const salt = randomBytes(16).toString('hex');
    const hash = (await derive(password, salt, 64)) as Buffer;
    const id = randomUUID();
    const result = await this.db.pool.query(
      'INSERT INTO listeners(id, email, password_hash) VALUES ($1, $2, $3) ON CONFLICT (email) DO NOTHING',
      [id, email, salt + ':' + hash.toString('hex')],
    );
    if (!result.rowCount) throw new ConflictException('An account already exists.');
    return this.createSession(id);
  }

  async login(body: unknown) {
    const { email, password } = credentials(body);
    const { rows: [account] } = await this.db.pool.query<{
      id: string; password_hash: string;
    }>('SELECT id, password_hash FROM listeners WHERE email = $1', [email]);
    const [salt, expected] = account?.password_hash.split(':') ?? [
      '00000000000000000000000000000000', '0'.repeat(128),
    ];
    const hash = (await derive(password, salt, 64)) as Buffer;
    const matches = timingSafeEqual(hash, Buffer.from(expected, 'hex'));
    if (!account || !matches) {
      throw new UnauthorizedException('Email or password is incorrect.');
    }
    return this.createSession(account.id);
  }

  private async createSession(id: string) {
    const token = randomBytes(32).toString('base64url');
    const expiresAt = new Date(Date.now() + 7 * 24 * 60 * 60 * 1000);
    await this.db.pool.query(
      'INSERT INTO sessions(token_hash, listener_id, expires_at) VALUES ($1, $2, $3)',
      [tokenHash(token), id, expiresAt],
    );
    return { token, expiresAt, accountId: id };
  }

  async requireListener(header: string | undefined) {
    const { rows: [session] } = await this.db.pool.query<{ listener_id: string }>(
      'SELECT listener_id FROM sessions WHERE token_hash = $1 AND expires_at > now()',
      [this.readToken(header)],
    );
    if (!session) throw new UnauthorizedException('Sign in again.');
    return session.listener_id;
  }

  async logout(header: string | undefined) {
    await this.db.pool.query('DELETE FROM sessions WHERE token_hash = $1', [this.readToken(header)]);
    return { signedOut: true };
  }

  private readToken(header: string | undefined) {
    const token = /^Bearer ([A-Za-z0-9_-]{43})$/.exec(header ?? '')?.[1];
    if (!token) throw new UnauthorizedException('Sign in to continue.');
    return tokenHash(token);
  }
}
