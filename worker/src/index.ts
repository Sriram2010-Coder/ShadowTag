import { handleAuthRequest } from './auth.js';
import { GameRoom, type Env } from './game_room.js';
import { SITE_HTML } from './site.js';

export { GameRoom };

const ROOM_WS_REGEX = /^\/room\/([A-Z0-9]{6})\/ws$/i;

const HEALTH_CORS_HEADERS = {
  'access-control-allow-origin': '*',
  'access-control-allow-methods': 'GET, HEAD, OPTIONS',
  'access-control-allow-headers': 'content-type',
};

export default {
  async fetch(request: Request, env: Env): Promise<Response> {
    const url = new URL(request.url);

    if (
      (request.method === 'GET' || request.method === 'HEAD') &&
      (url.pathname === '/' || url.pathname === '/index.html')
    ) {
      return new Response(request.method === 'HEAD' ? null : SITE_HTML, {
        headers: {
          'content-type': 'text/html; charset=utf-8',
          'cache-control': 'public, max-age=300',
          'x-content-type-options': 'nosniff',
          'x-frame-options': 'DENY',
          'referrer-policy': 'strict-origin-when-cross-origin',
        },
      });
    }

    if (url.pathname === '/health') {
      if (request.method === 'OPTIONS') {
        return new Response(null, { status: 204, headers: HEALTH_CORS_HEADERS });
      }
      return Response.json(
        { ok: true, service: 'shadowtag-worker' },
        { headers: HEALTH_CORS_HEADERS },
      );
    }

    const authResponse = await handleAuthRequest(request, env);
    if (authResponse) {
      return authResponse;
    }

    const match = url.pathname.match(ROOM_WS_REGEX);
    if (match) {
      const code = match[1].toUpperCase();
      const id = env.GAME_ROOM.idFromName(code);
      const stub = env.GAME_ROOM.get(id);
      return stub.fetch(request);
    }

    return new Response('Not found', { status: 404 });
  },
};
