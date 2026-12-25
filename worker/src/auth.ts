const PBKDF2_ITERATIONS = 100_000;
const SESSION_TTL_MS = 30 * 24 * 60 * 60 * 1000; // 30 days

export interface AuthEnv {
  DB: D1Database;
}

interface UserRow {
  id: string;
  email: string;
  nickname: string;
  password_hash: string;
  password_salt: string;
}

interface StatsRow {
  user_id: string;
  matches_played: number;
  wins: number;
  best_survival_seconds: number;
  total_distance_meters: number;
  total_calories: number;
  fitness_unlocked: number;
  fitness_enabled: number;
  updated_at: number;
}

function hexToBytes(hex: string): Uint8Array {
  const out = new Uint8Array(hex.length / 2);
  for (let i = 0; i < out.length; i++) {
    out[i] = parseInt(hex.slice(i * 2, i * 2 + 2), 16);
  }
  return out;
}

function constantTimeEqual(a: string, b: string): boolean {
  if (a.length !== b.length) return false;
  let diff = 0;
  for (let i = 0; i < a.length; i++) {
    diff |= a.charCodeAt(i) ^ b.charCodeAt(i);
  }
  return diff === 0;
}

export async function hashPassword(
  password: string,
  saltHex?: string,
): Promise<{ hashHex: string; saltHex: string }> {
  const saltBytes = saltHex
    ? hexToBytes(saltHex)
    : crypto.getRandomValues(new Uint8Array(16));
  const finalSaltHex = Array.from(saltBytes, (b) =>
    b.toString(16).padStart(2, '0'),
  ).join('');

  const keyMaterial = await crypto.subtle.importKey(
    'raw',
    new TextEncoder().encode(password),
    'PBKDF2',
    false,
    ['deriveBits'],
  );

  const derived = await crypto.subtle.deriveBits(
    {
      name: 'PBKDF2',
      salt: saltBytes,
      iterations: PBKDF2_ITERATIONS,
      hash: 'SHA-256',
    },
    keyMaterial,
    256,
  );

  const hashHex = Array.from(new Uint8Array(derived), (b) =>
    b.toString(16).padStart(2, '0'),
  ).join('');

  return { hashHex, saltHex: finalSaltHex };
}

export async function verifyPassword(
  password: string,
  storedHash: string,
  storedSalt: string,
): Promise<boolean> {
  const { hashHex } = await hashPassword(password, storedSalt);
  return constantTimeEqual(hashHex, storedHash);
}

function generateToken(): string {
  const bytes = crypto.getRandomValues(new Uint8Array(32));
  return Array.from(bytes, (b) => b.toString(16).padStart(2, '0')).join('');
}

const RECOVERY_ALPHABET = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';

export function generateRecoveryCode(): string {
  const bytes = crypto.getRandomValues(new Uint8Array(8));
  const chars = Array.from(
    bytes,
    (b) => RECOVERY_ALPHABET[b % RECOVERY_ALPHABET.length],
  ).join('');
  return `${chars.slice(0, 4)}-${chars.slice(4, 8)}`;
}

export function normalizeRecoveryCode(raw: string): string {
  return raw.trim().toUpperCase().replace(/[^A-Z0-9]/g, '');
}

async function ensureRecoveryTable(db: D1Database): Promise<void> {
  await db
    .prepare(
      `CREATE TABLE IF NOT EXISTS recovery_codes (
        user_id TEXT PRIMARY KEY,
        code_hash TEXT NOT NULL,
        code_salt TEXT NOT NULL,
        updated_at INTEGER NOT NULL,
        FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE
      )`,
    )
    .run();
}

function corsHeaders(): Record<string, string> {
  return {
    'Access-Control-Allow-Origin': '*',
    'Access-Control-Allow-Methods': 'GET, POST, PUT, OPTIONS',
    'Access-Control-Allow-Headers': 'Content-Type, Authorization',
  };
}

function jsonResponse(body: unknown, status = 200): Response {
  return Response.json(body, { status, headers: corsHeaders() });
}

function formatStats(row: StatsRow | null) {
  return {
    matchesPlayed: row?.matches_played ?? 0,
    wins: row?.wins ?? 0,
    bestSurvivalSeconds: row?.best_survival_seconds ?? 0,
    totalDistanceMeters: row?.total_distance_meters ?? 0,
    totalCalories: row?.total_calories ?? 0,
    fitnessUnlocked: Boolean(row?.fitness_unlocked),
    fitnessEnabled: Boolean(row?.fitness_enabled),
  };
}

async function getAuthenticatedUser(
  request: Request,
  db: D1Database,
): Promise<{ user: UserRow; token: string } | null> {
  const auth = request.headers.get('Authorization') ?? '';
  if (!auth.startsWith('Bearer ')) return null;
  const token = auth.slice(7).trim();
  if (!token) return null;

  const session = await db
    .prepare(
      'SELECT s.token, s.expires_at, u.id, u.email, u.nickname, u.password_hash, u.password_salt FROM sessions s JOIN users u ON u.id = s.user_id WHERE s.token = ?',
    )
    .bind(token)
    .first<UserRow & { token: string; expires_at: number }>();

  if (!session || session.expires_at < Date.now()) {
    if (session) {
      await db.prepare('DELETE FROM sessions WHERE token = ?').bind(token).run();
    }
    return null;
  }

  return {
    token: session.token,
    user: {
      id: session.id,
      email: session.email,
      nickname: session.nickname,
      password_hash: session.password_hash,
      password_salt: session.password_salt,
    },
  };
}

export async function handleAuthRequest(
  request: Request,
  env: AuthEnv,
): Promise<Response | null> {
  const url = new URL(request.url);
  const path = url.pathname;

  if (
    request.method === 'OPTIONS' &&
    (path.startsWith('/auth/') || path.startsWith('/profile'))
  ) {
    return new Response(null, { status: 204, headers: corsHeaders() });
  }

  if (path === '/auth/signup' && request.method === 'POST') {
    let body: { email?: unknown; password?: unknown; nickname?: unknown };
    try {
      const parsed: unknown = await request.json();
      if (!parsed || typeof parsed !== 'object') {
        return jsonResponse({ error: 'Invalid JSON' }, 400);
      }
      body = parsed as typeof body;
    } catch {
      return jsonResponse({ error: 'Invalid JSON' }, 400);
    }

    const email = typeof body.email === 'string' ? body.email.trim().toLowerCase() : '';
    const password = typeof body.password === 'string' ? body.password : '';
    const nickname =
      typeof body.nickname === 'string' && body.nickname.trim()
        ? body.nickname.trim().slice(0, 20)
        : 'Shadow';

    if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email) || email.length > 254) {
      return jsonResponse({ error: 'Enter a valid email address.' }, 400);
    }
    if (password.length < 6 || password.length > 128) {
      return jsonResponse(
        { error: 'Password must be between 6 and 128 characters.' },
        400,
      );
    }

    const existing = await env.DB.prepare(
      'SELECT id FROM users WHERE email = ?',
    )
      .bind(email)
      .first();
    if (existing) {
      return jsonResponse({ error: 'Email already registered.' }, 409);
    }

    const userId = crypto.randomUUID();
    const now = Date.now();
    const { hashHex, saltHex } = await hashPassword(password);
    const token = generateToken();
    const recoveryCode = generateRecoveryCode();
    const recHash = await hashPassword(normalizeRecoveryCode(recoveryCode));

    await ensureRecoveryTable(env.DB);
    try {
      await env.DB.batch([
        env.DB.prepare(
          'INSERT INTO users (id, email, nickname, password_hash, password_salt, created_at) VALUES (?, ?, ?, ?, ?, ?)',
        ).bind(userId, email, nickname, hashHex, saltHex, now),
        env.DB.prepare(
          'INSERT INTO user_stats (user_id, updated_at) VALUES (?, ?)',
        ).bind(userId, now),
        env.DB.prepare(
          'INSERT INTO recovery_codes (user_id, code_hash, code_salt, updated_at) VALUES (?, ?, ?, ?)',
        ).bind(userId, recHash.hashHex, recHash.saltHex, now),
        env.DB.prepare(
          'INSERT INTO sessions (token, user_id, created_at, expires_at) VALUES (?, ?, ?, ?)',
        ).bind(token, userId, now, now + SESSION_TTL_MS),
      ]);
    } catch (err) {
      const msg = err instanceof Error ? err.message : '';
      if (msg.includes('UNIQUE constraint failed')) {
        return jsonResponse({ error: 'Email already registered.' }, 409);
      }
      throw err;
    }

    return jsonResponse(
      {
        token,
        recoveryCode,
        user: { id: userId, email, nickname },
        stats: formatStats(null),
      },
      201,
    );
  }

  if (path === '/auth/login' && request.method === 'POST') {
    let body: { email?: unknown; password?: unknown };
    try {
      const parsed: unknown = await request.json();
      if (!parsed || typeof parsed !== 'object') {
        return jsonResponse({ error: 'Invalid JSON' }, 400);
      }
      body = parsed as typeof body;
    } catch {
      return jsonResponse({ error: 'Invalid JSON' }, 400);
    }

    const email = typeof body.email === 'string' ? body.email.trim().toLowerCase() : '';
    const password = typeof body.password === 'string' ? body.password : '';
    if (!email || !password || password.length > 128) {
      return jsonResponse({ error: 'Invalid email or password.' }, 401);
    }

    const user = await env.DB.prepare(
      'SELECT id, email, nickname, password_hash, password_salt FROM users WHERE email = ?',
    )
      .bind(email)
      .first<UserRow>();

    if (
      !user ||
      !(await verifyPassword(password, user.password_hash, user.password_salt))
    ) {
      return jsonResponse({ error: 'Invalid email or password.' }, 401);
    }

    const token = generateToken();
    const now = Date.now();
    await env.DB.prepare(
      'INSERT INTO sessions (token, user_id, created_at, expires_at) VALUES (?, ?, ?, ?)',
    )
      .bind(token, user.id, now, now + SESSION_TTL_MS)
      .run();

    const statsRow = await env.DB.prepare(
      'SELECT * FROM user_stats WHERE user_id = ?',
    )
      .bind(user.id)
      .first<StatsRow>();

    return jsonResponse({
      token,
      user: { id: user.id, email: user.email, nickname: user.nickname },
      stats: formatStats(statsRow),
    });
  }

  if (path === '/auth/recovery-code' && request.method === 'POST') {
    const auth = await getAuthenticatedUser(request, env.DB);
    if (!auth) return jsonResponse({ error: 'Unauthorized' }, 401);

    await ensureRecoveryTable(env.DB);
    const recoveryCode = generateRecoveryCode();
    const recHash = await hashPassword(normalizeRecoveryCode(recoveryCode));
    const now = Date.now();

    await env.DB.prepare(
      `INSERT INTO recovery_codes (user_id, code_hash, code_salt, updated_at)
       VALUES (?, ?, ?, ?)
       ON CONFLICT(user_id) DO UPDATE SET
         code_hash = excluded.code_hash,
         code_salt = excluded.code_salt,
         updated_at = excluded.updated_at`,
    )
      .bind(auth.user.id, recHash.hashHex, recHash.saltHex, now)
      .run();

    return jsonResponse({ recoveryCode });
  }

  if (path === '/auth/reset-password' && request.method === 'POST') {
    let body: { email?: unknown; recoveryCode?: unknown; newPassword?: unknown };
    try {
      const parsed: unknown = await request.json();
      if (!parsed || typeof parsed !== 'object') {
        return jsonResponse({ error: 'Invalid JSON' }, 400);
      }
      body = parsed as typeof body;
    } catch {
      return jsonResponse({ error: 'Invalid JSON' }, 400);
    }

    const email = typeof body.email === 'string' ? body.email.trim().toLowerCase() : '';
    const normalizedCode = normalizeRecoveryCode(
      typeof body.recoveryCode === 'string' ? body.recoveryCode : '',
    );
    const newPassword = typeof body.newPassword === 'string' ? body.newPassword : '';

    if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email) || email.length > 254) {
      return jsonResponse({ error: 'Enter a valid email address.' }, 400);
    }
    if (normalizedCode.length !== 8) {
      return jsonResponse(
        { error: 'Enter your 8-character recovery key (XXXX-XXXX).' },
        400,
      );
    }
    if (newPassword.length < 6 || newPassword.length > 128) {
      return jsonResponse(
        { error: 'New password must be between 6 and 128 characters.' },
        400,
      );
    }

    await ensureRecoveryTable(env.DB);
    const user = await env.DB.prepare(
      'SELECT id, email, nickname, password_hash, password_salt FROM users WHERE email = ?',
    )
      .bind(email)
      .first<UserRow>();

    if (!user) {
      return jsonResponse({ error: 'Invalid email or recovery key.' }, 401);
    }

    const recRow = await env.DB.prepare(
      'SELECT code_hash, code_salt FROM recovery_codes WHERE user_id = ?',
    )
      .bind(user.id)
      .first<{ code_hash: string; code_salt: string }>();

    if (
      !recRow ||
      !(await verifyPassword(normalizedCode, recRow.code_hash, recRow.code_salt))
    ) {
      return jsonResponse({ error: 'Invalid email or recovery key.' }, 401);
    }

    const now = Date.now();
    const nextPass = await hashPassword(newPassword);
    const nextRecoveryCode = generateRecoveryCode();
    const nextRecHash = await hashPassword(
      normalizeRecoveryCode(nextRecoveryCode),
    );
    const token = generateToken();

    // Atomic compare-and-swap on code_hash prevents concurrent replay of the same key.
    const results = await env.DB.batch([
      env.DB.prepare(
        'UPDATE recovery_codes SET code_hash = ?, code_salt = ?, updated_at = ? WHERE user_id = ? AND code_hash = ?',
      ).bind(nextRecHash.hashHex, nextRecHash.saltHex, now, user.id, recRow.code_hash),
      env.DB.prepare(
        'UPDATE users SET password_hash = ?, password_salt = ? WHERE id = ?',
      ).bind(nextPass.hashHex, nextPass.saltHex, user.id),
      env.DB.prepare('DELETE FROM sessions WHERE user_id = ?').bind(user.id),
      env.DB.prepare(
        'INSERT INTO sessions (token, user_id, created_at, expires_at) VALUES (?, ?, ?, ?)',
      ).bind(token, user.id, now, now + SESSION_TTL_MS),
    ]);
    if ((results[0]?.meta?.changes ?? 0) === 0) {
      return jsonResponse({ error: 'Invalid email or recovery key.' }, 401);
    }

    const statsRow = await env.DB.prepare(
      'SELECT * FROM user_stats WHERE user_id = ?',
    )
      .bind(user.id)
      .first<StatsRow>();

    return jsonResponse({
      token,
      recoveryCode: nextRecoveryCode,
      user: { id: user.id, email: user.email, nickname: user.nickname },
      stats: formatStats(statsRow),
    });
  }

  if (path === '/auth/logout' && request.method === 'POST') {
    const auth = await getAuthenticatedUser(request, env.DB);
    if (auth) {
      await env.DB.prepare('DELETE FROM sessions WHERE token = ?')
        .bind(auth.token)
        .run();
    }
    return jsonResponse({ ok: true });
  }

  if (path === '/profile' && request.method === 'GET') {
    const auth = await getAuthenticatedUser(request, env.DB);
    if (!auth) return jsonResponse({ error: 'Unauthorized' }, 401);

    const statsRow = await env.DB.prepare(
      'SELECT * FROM user_stats WHERE user_id = ?',
    )
      .bind(auth.user.id)
      .first<StatsRow>();

    return jsonResponse({
      user: {
        id: auth.user.id,
        email: auth.user.email,
        nickname: auth.user.nickname,
      },
      stats: formatStats(statsRow),
    });
  }

  if (path === '/profile/sync' && request.method === 'PUT') {
    const auth = await getAuthenticatedUser(request, env.DB);
    if (!auth) return jsonResponse({ error: 'Unauthorized' }, 401);

    let body: Record<string, unknown>;
    try {
      const parsed: unknown = await request.json();
      if (!parsed || typeof parsed !== 'object' || Array.isArray(parsed)) {
        return jsonResponse({ error: 'Invalid JSON' }, 400);
      }
      body = parsed as Record<string, unknown>;
    } catch {
      return jsonResponse({ error: 'Invalid JSON' }, 400);
    }

    const numIn = (v: unknown, max: number) =>
      typeof v === 'number' && Number.isFinite(v)
        ? Math.max(0, Math.min(max, v))
        : 0;

    const inMatches = Math.floor(numIn(body.matchesPlayed, 1_000_000));
    const inWins = Math.floor(numIn(body.wins, 1_000_000));
    const inBest = Math.floor(numIn(body.bestSurvivalSeconds, 86_400));
    const inDist = numIn(body.totalDistanceMeters, 100_000_000);
    const inCal = numIn(body.totalCalories, 10_000_000);
    const inUnlocked = body.fitnessUnlocked === true ? 1 : 0;
    const hasEnabled = typeof body.fitnessEnabled === 'boolean';
    const inEnabled = body.fitnessEnabled === true ? 1 : 0;

    const nextNickname =
      typeof body.nickname === 'string' && body.nickname.trim()
        ? body.nickname.trim().slice(0, 20)
        : auth.user.nickname;
    const now = Date.now();

    // Use SQL MAX() so concurrent sync requests can never downgrade higher stats.
    await env.DB.batch([
      env.DB.prepare('UPDATE users SET nickname = ? WHERE id = ?').bind(
        nextNickname,
        auth.user.id,
      ),
      env.DB.prepare(
        `INSERT INTO user_stats (user_id, matches_played, wins, best_survival_seconds, total_distance_meters, total_calories, fitness_unlocked, fitness_enabled, updated_at)
         VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
         ON CONFLICT(user_id) DO UPDATE SET
           matches_played = MAX(user_stats.matches_played, excluded.matches_played),
           wins = MAX(user_stats.wins, excluded.wins),
           best_survival_seconds = MAX(user_stats.best_survival_seconds, excluded.best_survival_seconds),
           total_distance_meters = MAX(user_stats.total_distance_meters, excluded.total_distance_meters),
           total_calories = MAX(user_stats.total_calories, excluded.total_calories),
           fitness_unlocked = MAX(user_stats.fitness_unlocked, excluded.fitness_unlocked),
           fitness_enabled = CASE WHEN ? = 1 THEN excluded.fitness_enabled ELSE user_stats.fitness_enabled END,
           updated_at = excluded.updated_at`,
      ).bind(
        auth.user.id,
        inMatches,
        inWins,
        inBest,
        inDist,
        inCal,
        inUnlocked,
        hasEnabled ? inEnabled : 0,
        now,
        hasEnabled ? 1 : 0,
      ),
    ]);

    const updatedRow = await env.DB.prepare(
      'SELECT * FROM user_stats WHERE user_id = ?',
    )
      .bind(auth.user.id)
      .first<StatsRow>();

    return jsonResponse({
      user: {
        id: auth.user.id,
        email: auth.user.email,
        nickname: nextNickname,
      },
      stats: formatStats(updatedRow),
    });
  }

  return null;
}
