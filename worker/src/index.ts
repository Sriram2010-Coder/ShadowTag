import { handleAuthRequest } from './auth.js';
import { GameRoom, type Env } from './game_room.js';

export { GameRoom };

const ROOM_WS_REGEX = /^\/room\/([A-Z0-9]{6})\/ws$/i;

export default {
  async fetch(request: Request, env: Env): Promise<Response> {
    const url = new URL(request.url);

    if (url.pathname === '/health') {
      return Response.json({ ok: true, service: 'shadowtag-worker' });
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
