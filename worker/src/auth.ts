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
    let body: { email?: string; password?: string; nickname?: string };
    try {
      body = (await request.json()) as typeof body;
    } catch {
      return jsonResponse({ error: 'Invalid JSON' }, 400);
    }

    const email = (body.email ?? '').trim().toLowerCase();
    const password = body.password ?? '';
    const nickname = (body.nickname ?? '').trim().slice(0, 20) || 'Shadow';

    if (!email || !email.includes('@')) {
      return jsonResponse({ error: 'Enter a valid email address.' }, 400);
    }
    if (password.length < 6) {
      return jsonResponse(
        { error: 'Password must be at least 6 characters.' },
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

    await env.DB.batch([
      env.DB.prepare(
        'INSERT INTO users (id, email, nickname, password_hash, password_salt, created_at) VALUES (?, ?, ?, ?, ?, ?)',
      ).bind(userId, email, nickname, hashHex, saltHex, now),
      env.DB.prepare(
        'INSERT INTO user_stats (user_id, updated_at) VALUES (?, ?)',
      ).bind(userId, now),
      env.DB.prepare(
        'INSERT INTO sessions (token, user_id, created_at, expires_at) VALUES (?, ?, ?, ?)',
      ).bind(token, userId, now, now + SESSION_TTL_MS),
    ]);

    return jsonResponse(
      {
        token,
        user: { id: userId, email, nickname },
        stats: formatStats(null),
      },
      201,
    );
  }

  if (path === '/auth/login' && request.method === 'POST') {
    let body: { email?: string; password?: string };
    try {
      body = (await request.json()) as typeof body;
    } catch {
      return jsonResponse({ error: 'Invalid JSON' }, 400);
    }

    const email = (body.email ?? '').trim().toLowerCase();
    const password = body.password ?? '';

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

    let body: {
      nickname?: string;
      matchesPlayed?: number;
      wins?: number;
      bestSurvivalSeconds?: number;
      totalDistanceMeters?: number;
      totalCalories?: number;
      fitnessUnlocked?: boolean;
      fitnessEnabled?: boolean;
    };
    try {
      body = (await request.json()) as typeof body;
    } catch {
      return jsonResponse({ error: 'Invalid JSON' }, 400);
    }

    const current = await env.DB.prepare(
      'SELECT * FROM user_stats WHERE user_id = ?',
    )
      .bind(auth.user.id)
      .first<StatsRow>();

    const nextMatches = Math.max(
      current?.matches_played ?? 0,
      Math.max(0, Math.floor(body.matchesPlayed ?? 0)),
    );
    const nextWins = Math.max(
      current?.wins ?? 0,
      Math.max(0, Math.floor(body.wins ?? 0)),
    );
    const nextBest = Math.max(
      current?.best_survival_seconds ?? 0,
      Math.max(0, Math.floor(body.bestSurvivalSeconds ?? 0)),
    );
    const nextDist = Math.max(
      current?.total_distance_meters ?? 0,
      Math.max(0, body.totalDistanceMeters ?? 0),
    );
    const nextCal = Math.max(
      current?.total_calories ?? 0,
      Math.max(0, body.totalCalories ?? 0),
    );
    const nextUnlocked =
      (current?.fitness_unlocked ?? 0) === 1 || body.fitnessUnlocked ? 1 : 0;
    const nextEnabled =
      body.fitnessEnabled !== undefined
        ? body.fitnessEnabled
          ? 1
          : 0
        : (current?.fitness_enabled ?? 0);

    const nextNickname = body.nickname
      ? body.nickname.trim().slice(0, 20) || auth.user.nickname
      : auth.user.nickname;
    const now = Date.now();

    await env.DB.batch([
      env.DB.prepare('UPDATE users SET nickname = ? WHERE id = ?').bind(
        nextNickname,
        auth.user.id,
      ),
      env.DB.prepare(
        `INSERT INTO user_stats (user_id, matches_played, wins, best_survival_seconds, total_distance_meters, total_calories, fitness_unlocked, fitness_enabled, updated_at)
         VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
         ON CONFLICT(user_id) DO UPDATE SET
           matches_played = excluded.matches_played,
           wins = excluded.wins,
           best_survival_seconds = excluded.best_survival_seconds,
           total_distance_meters = excluded.total_distance_meters,
           total_calories = excluded.total_calories,
           fitness_unlocked = excluded.fitness_unlocked,
           fitness_enabled = excluded.fitness_enabled,
           updated_at = excluded.updated_at`,
      ).bind(
        auth.user.id,
        nextMatches,
        nextWins,
        nextBest,
        nextDist,
        nextCal,
        nextUnlocked,
        nextEnabled,
        now,
      ),
    ]);

    return jsonResponse({
      user: {
        id: auth.user.id,
        email: auth.user.email,
        nickname: nextNickname,
      },
      stats: {
        matchesPlayed: nextMatches,
        wins: nextWins,
        bestSurvivalSeconds: nextBest,
        totalDistanceMeters: nextDist,
        totalCalories: nextCal,
        fitnessUnlocked: Boolean(nextUnlocked),
        fitnessEnabled: Boolean(nextEnabled),
      },
    });
  }

  return null;
}
