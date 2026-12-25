import {
  haversineDistanceMeters,
  isPointInPolygon,
  isValidLatLng,
  polygonCentroid,
  scalePolygon,
} from './geo.js';
import { buildClientRoomView } from './stealth.js';
import {
  createInitialItems,
  DEFAULT_MATCH_CONFIG,
  VALID_GAME_MODES,
  VALID_ROLES,
  type ClientMessage,
  type GameMode,
  type MatchConfig,
  type MatchState,
  type PingSnapshot,
  type PlayerAttachment,
  type PlayerRole,
  type PlayerState,
  type RadioMessage,
} from './types.js';

export interface Env {
  GAME_ROOM: DurableObjectNamespace;
  DB: D1Database;
}

const OUT_OF_BOUNDS_GRACE_MS = 30_000;
const DISCONNECT_GRACE_MS = 45_000;
const MAX_STORED_PINGS = 30;
const MAX_PLAYERS_PER_ROOM = 50;
const MAX_CUSTOM_POLYGON_POINTS = 200;
const MAX_TAG_FAILS_WINDOW = 5;
const TAG_FAIL_WINDOW_MS = 10_000;
const OOB_TICK_MS = 15_000;
const STORAGE_KEY_STATE = 'matchState';
const STORAGE_KEY_ROOM_CODE = 'roomCode';
const PLAYER_ID_REGEX = /^[a-zA-Z0-9_-]{1,64}$/;

export class GameRoom {
  private ctx: DurableObjectState;
  private env: Env;
  private state: MatchState | null = null;
  private tagFailHistory = new Map<string, number[]>();
  private lastOobTickAt = 0;

  constructor(ctx: DurableObjectState, env: Env) {
    this.ctx = ctx;
    this.env = env;
  }

  async fetch(request: Request): Promise<Response> {
    const url = new URL(request.url);
    const match = url.pathname.match(/^\/room\/([A-Z0-9]{6})\/ws$/i);
    if (!match) {
      return new Response('Not found', { status: 404 });
    }

    if (request.headers.get('Upgrade')?.toLowerCase() !== 'websocket') {
      return new Response('Expected WebSocket upgrade', { status: 426 });
    }

    const roomCode = match[1].toUpperCase();
    await this.ensureState(roomCode);

    const pair = new WebSocketPair();
    const [client, server] = Object.values(pair);

    this.ctx.acceptWebSocket(server);

    const initialAttachment: PlayerAttachment = {
      id: '',
      nickname: '',
      role: 'runner',
      isHost: false,
    };
    server.serializeAttachment(initialAttachment);

    return new Response(null, { status: 101, webSocket: client });
  }

  async webSocketMessage(
    ws: WebSocket,
    message: string | ArrayBuffer,
  ): Promise<void> {
    if (typeof message !== 'string') return;

    let parsed: ClientMessage;
    try {
      const rawParsed: unknown = JSON.parse(message);
      if (!rawParsed || typeof rawParsed !== 'object' || Array.isArray(rawParsed)) {
        this.sendError(ws, 'Invalid JSON payload');
        return;
      }
      parsed = rawParsed as ClientMessage;
    } catch {
      this.sendError(ws, 'Invalid JSON payload');
      return;
    }

    // Ultra-lightweight keepalive heartbeat (zero storage/broadcast cost).
    if (parsed.type === 'ping') {
      try {
        const ts = typeof parsed.ts === 'number' && Number.isFinite(parsed.ts)
          ? parsed.ts
          : Date.now();
        ws.send(JSON.stringify({ type: 'pong', ts }));
      } catch {
        // Ignore closed socket.
      }
      return;
    }

    const state = await this.ensureState();
    const attachment = ws.deserializeAttachment() as PlayerAttachment | null;
    const now = Date.now();

    switch (parsed.type) {
      case 'join': {
        await this.handleJoin(ws, state, parsed, now);
        break;
      }
      case 'update_config': {
        if (!attachment?.id) return;
        const player = state.players[attachment.id];
        if (!player?.isHost || state.phase !== 'lobby') return;
        this.applyConfigUpdate(state, parsed.config);
        await this.saveState();
        this.broadcastRoomState(state, now);
        break;
      }
      case 'set_role': {
        if (!attachment?.id) return;
        const actor = state.players[attachment.id];
        if (!actor || state.phase !== 'lobby') return;
        if (!VALID_ROLES.includes(parsed.role)) return;
        if (!actor.isHost && actor.id !== parsed.targetPlayerId) return;
        const target = state.players[parsed.targetPlayerId];
        if (!target) return;
        target.role = parsed.role;
        this.syncAttachmentForPlayer(target);
        await this.saveState();
        this.broadcastRoomState(state, now);
        break;
      }
      case 'start_match': {
        if (!attachment?.id) return;
        const actor = state.players[attachment.id];
        if (!actor?.isHost || state.phase !== 'lobby') return;
        const playerCount = Object.keys(state.players).length;
        if (playerCount < 3) {
          this.sendError(
            ws,
            `Need at least 3 players to start a match (${playerCount}/3 ready).`,
          );
          return;
        }
        await this.startMatch(state, now);
        break;
      }
      case 'location_update': {
        if (!attachment?.id) return;
        await this.handleLocationUpdate(
          state,
          attachment.id,
          parsed.lat,
          parsed.lng,
          now,
          parsed.health,
        );
        break;
      }
      case 'tag_self': {
        if (!attachment?.id) return;
        await this.handleTagSelf(state, attachment.id, now);
        break;
      }
      case 'tag_by_code': {
        if (!attachment?.id) return;
        await this.handleTagByCode(ws, state, attachment.id, parsed.tagCode, now);
        break;
      }
      case 'use_item': {
        if (!attachment?.id) return;
        await this.handleUseItem(ws, state, attachment.id, parsed.item, now);
        break;
      }
      case 'radio_message': {
        if (!attachment?.id) return;
        this.handleRadioMessage(ws, state, attachment.id, parsed, now);
        break;
      }
      case 'dev_reveal': {
        if (!attachment?.id) return;
        await this.handleDevReveal(ws, state, attachment.id, parsed.passcode, now);
        break;
      }
      case 'end_match': {
        if (!attachment?.id) return;
        const actor = state.players[attachment.id];
        if (!actor?.isHost) return;
        if (state.phase !== 'head_start' && state.phase !== 'active') return;
        await this.endMatch(state, 'runners', 'Host ended the match.', now);
        break;
      }
      case 'play_again': {
        if (!attachment?.id) return;
        const actor = state.players[attachment.id];
        if (!actor?.isHost) return;
        if (state.phase !== 'ended') return;
        await this.resetToLobby(state, now);
        break;
      }
    }
  }

  async webSocketClose(
    ws: WebSocket,
    _code: number,
    _reason: string,
    _wasClean: boolean,
  ): Promise<void> {
    await this.handleDisconnect(ws);
  }

  async webSocketError(ws: WebSocket, _error: unknown): Promise<void> {
    await this.handleDisconnect(ws);
  }

  async alarm(): Promise<void> {
    const sockets = this.ctx.getWebSockets();
    if (sockets.length === 0) {
      await this.cleanupRoom();
      return;
    }

    const state = await this.ensureState();
    if (state.phase !== 'head_start' && state.phase !== 'active') {
      await this.ctx.storage.deleteAlarm();
      return;
    }

    const now = Date.now();
    let changed = false;
    let eventToBroadcast: string | undefined;

    // 0. Full round timer expired -> Runners survive and win!
    if (
      (state.phase === 'head_start' || state.phase === 'active') &&
      state.roundEndsAt &&
      now >= state.roundEndsAt
    ) {
      await this.endMatch(
        state,
        'runners',
        'Time expired — Runners survived!',
        now,
      );
      return;
    }

    // 1. Head start -> Active transition
    if (
      state.phase === 'head_start' &&
      state.headStartEndsAt &&
      now >= state.headStartEndsAt
    ) {
      state.phase = 'active';
      state.nextPingAt = now + state.config.pingIntervalSeconds * 1000;
      const activeMs = Math.max(
        60_000,
        (state.roundEndsAt ?? now + 600_000) - now,
      );
      const reserveMs = Math.min(300_000, Math.floor(activeMs * 0.15));
      const shrinkWindowMs = Math.max(30_000, activeMs - reserveMs);
      state.nextZoneShrinkAt = now + shrinkWindowMs;
      changed = true;
      eventToBroadcast = 'hunt_started';
    }

    // 2. Periodic Runner ping
    if (
      state.phase === 'active' &&
      state.nextPingAt &&
      now >= state.nextPingAt
    ) {
      this.generatePingSnapshot(state, now, true);
      state.nextPingAt = now + state.config.pingIntervalSeconds * 1000;
      changed = true;
      eventToBroadcast = 'ping_drop';
    }

    // 3. Continuous Safe Zone shrink over the full timer down to minZoneRadiusMeters
    if (
      state.phase === 'active' &&
      state.headStartEndsAt &&
      state.nextZoneShrinkAt
    ) {
      this.updateContinuousZoneRadius(state, now);
      if (state.config.mode === 'curfew' && state.nextCurfewShiftAt && now >= state.nextCurfewShiftAt) {
        const baseCenter = state.baseZoneCenter ?? state.config.zoneCenter;
        const shiftMeters = Math.min(80, state.currentZoneRadiusMeters * 0.25);
        const angle = Math.random() * 2 * Math.PI;
        const dLat = (Math.cos(angle) * shiftMeters) / 6_371_000;
        const cosLat = Math.max(0.01, Math.cos((baseCenter.lat * Math.PI) / 180));
        const dLng = (Math.sin(angle) * shiftMeters) / (6_371_000 * cosLat);
        let nextLng = baseCenter.lng + (dLng * 180) / Math.PI;
        while (nextLng > 180) nextLng -= 360;
        while (nextLng < -180) nextLng += 360;
        state.config.zoneCenter = {
          lat: clamp(baseCenter.lat + (dLat * 180) / Math.PI, -90, 90),
          lng: nextLng,
        };
        state.nextCurfewShiftAt = now + 90_000;
        eventToBroadcast = eventToBroadcast ?? 'zone_shrink';
      }
      if (now >= state.nextZoneShrinkAt) {
        state.currentZoneRadiusMeters = state.config.minZoneRadiusMeters;
        state.nextZoneShrinkAt = undefined;
        eventToBroadcast = eventToBroadcast ?? 'zone_shrink';
      }
      this.reevaluateAllOutOfBounds(state, now);
      this.lastOobTickAt = now;
      changed = true;
    }

    // 4. Out-of-bounds 30s exposure check
    for (const player of Object.values(state.players)) {
      if (
        player.role === 'runner' &&
        !player.eliminated &&
        player.outOfBoundsSince != null &&
        !player.isOutOfBoundsExposed &&
        now - player.outOfBoundsSince >= OUT_OF_BOUNDS_GRACE_MS
      ) {
        player.isOutOfBoundsExposed = true;
        changed = true;
        eventToBroadcast = eventToBroadcast ?? 'oob_exposed';
      }
    }

    // 5. Clear expired developer reveal windows
    for (const player of Object.values(state.players)) {
      if (player.devRevealUntil != null && now >= player.devRevealUntil) {
        player.devRevealUntil = undefined;
        changed = true;
      }
    }

    // 6. Prune players disconnected past grace period
    for (const [id, player] of Object.entries(state.players)) {
      if (
        player.disconnectedAt != null &&
        now - player.disconnectedAt >= DISCONNECT_GRACE_MS
      ) {
        const wasHost = player.isHost;
        delete state.players[id];
        if (wasHost) {
          const nextHost = Object.values(state.players)[0];
          if (nextHost) {
            nextHost.isHost = true;
            this.syncAttachmentForPlayer(nextHost);
          }
        }
        changed = true;
      }
    }

    if (
      (state.phase === 'head_start' || state.phase === 'active') &&
      this.countActiveRunners(state) === 0
    ) {
      await this.endMatch(state, 'hunters', 'All runners left or were tagged!', now);
      return;
    }

    if (changed) {
      await this.saveState();
      this.broadcastRoomState(state, now, eventToBroadcast);
    }

    await this.scheduleNextAlarm(state);
  }

  private async ensureState(roomCodeHint?: string): Promise<MatchState> {
    if (this.state) return this.state;

    const stored = await this.ctx.storage.get<MatchState>(STORAGE_KEY_STATE);
    if (stored) {
      this.state = stored;
      return stored;
    }

    const storedCode =
      roomCodeHint ??
      (await this.ctx.storage.get<string>(STORAGE_KEY_ROOM_CODE)) ??
      'SHADOW';

    const fresh: MatchState = {
      roomCode: storedCode,
      phase: 'lobby',
      config: { ...DEFAULT_MATCH_CONFIG },
      currentZoneRadiusMeters: DEFAULT_MATCH_CONFIG.initialZoneRadiusMeters,
      players: {},
      pings: [],
    };
    this.state = fresh;
    await this.ctx.storage.put(STORAGE_KEY_ROOM_CODE, storedCode);
    await this.saveState();
    return fresh;
  }

  private async saveState(): Promise<void> {
    if (this.state) {
      await this.ctx.storage.put(STORAGE_KEY_STATE, this.state);
    }
  }

  private async handleJoin(
    ws: WebSocket,
    state: MatchState,
    msg: Extract<ClientMessage, { type: 'join' }>,
    now: number,
  ): Promise<void> {
    if (typeof msg.playerId !== 'string') {
      this.sendError(ws, 'Missing playerId');
      return;
    }
    const cleanId = msg.playerId.trim();
    const rawNick = typeof msg.nickname === 'string' ? msg.nickname.trim() : '';
    const cleanName = rawNick.slice(0, 20) || 'Player';
    if (!PLAYER_ID_REGEX.test(cleanId)) {
      this.sendError(ws, 'Invalid playerId');
      return;
    }

    // If this socket previously joined as another ID, clean up that orphaned record.
    const prevAtt = ws.deserializeAttachment() as PlayerAttachment | null;
    if (prevAtt?.id && prevAtt.id !== cleanId) {
      const stillOwned = this.ctx
        .getWebSockets()
        .some((s) => s !== ws && (s.deserializeAttachment() as PlayerAttachment | null)?.id === prevAtt.id);
      if (!stillOwned) {
        delete state.players[prevAtt.id];
      }
    }

    const existing = state.players[cleanId];
    const hasAnyHost = Object.values(state.players).some((p) => p.isHost);

    let player: PlayerState;
    if (existing) {
      existing.nickname = cleanName;
      existing.disconnectedAt = null;
      player = existing;
    } else {
      if (Object.keys(state.players).length >= MAX_PLAYERS_PER_ROOM) {
        this.sendError(ws, 'Room is full (max 50 players).');
        return;
      }
      const requestedRole: PlayerRole | undefined =
        msg.role && VALID_ROLES.includes(msg.role) ? msg.role : undefined;
      const assignedRole: PlayerRole =
        state.phase === 'lobby'
          ? (requestedRole ?? (hasAnyHost ? 'runner' : 'hunter'))
          : 'spectator';

      player = {
        id: cleanId,
        nickname: cleanName,
        role: assignedRole,
        isHost: !hasAnyHost,
        disconnectedAt: null,
        itemsRemaining: createInitialItems(),
      };
      state.players[cleanId] = player;
    }

    const attachment: PlayerAttachment = {
      id: player.id,
      nickname: player.nickname,
      role: player.role,
      isHost: player.isHost,
    };
    ws.serializeAttachment(attachment);

    await this.saveState();
    this.broadcastRoomState(state, now);
  }

  private applyConfigUpdate(
    state: MatchState,
    rawPatch: Partial<MatchConfig>,
  ): void {
    if (!rawPatch || typeof rawPatch !== 'object') return;
    const patch = rawPatch as Partial<MatchConfig>;
    const nextMode: GameMode =
      patch.mode && VALID_GAME_MODES.includes(patch.mode)
        ? patch.mode
        : state.config.mode;
    const nextIsRandom =
      typeof patch.isRandomMode === 'boolean'
        ? patch.isRandomMode
        : Boolean(state.config.isRandomMode);
    const nextInitialR = clamp(
      patch.initialZoneRadiusMeters ?? state.config.initialZoneRadiusMeters,
      100,
      2000,
      state.config.initialZoneRadiusMeters,
    );
    const nextMinR = clamp(
      patch.minZoneRadiusMeters ?? state.config.minZoneRadiusMeters,
      10,
      nextInitialR,
      Math.min(60, nextInitialR),
    );
    let nextPoly = state.config.customPolygon ?? [];
    let nextCenter = isValidLatLng(patch.zoneCenter)
      ? { lat: patch.zoneCenter.lat, lng: patch.zoneCenter.lng }
      : state.config.zoneCenter;

    if (Array.isArray(patch.customPolygon)) {
      const sanitized = patch.customPolygon
        .filter(isValidLatLng)
        .slice(0, MAX_CUSTOM_POLYGON_POINTS)
        .map((p) => ({ lat: p.lat, lng: p.lng }));
      nextPoly = sanitized.length >= 3 ? sanitized : [];
      if (nextPoly.length >= 3) {
        nextCenter = polygonCentroid(nextPoly);
      }
    }

    state.config = {
      mode: nextMode,
      isRandomMode: nextIsRandom,
      matchDurationLimitSeconds: clamp(
        patch.matchDurationLimitSeconds ?? state.config.matchDurationLimitSeconds ?? 1800,
        300,
        3600,
        1800,
      ),
      headStartSeconds: clamp(
        patch.headStartSeconds ?? state.config.headStartSeconds,
        10,
        600,
        120,
      ),
      pingIntervalSeconds: clamp(
        patch.pingIntervalSeconds ?? state.config.pingIntervalSeconds,
        10,
        300,
        60,
      ),
      zoneShrinkIntervalSeconds: clamp(
        patch.zoneShrinkIntervalSeconds ?? state.config.zoneShrinkIntervalSeconds,
        15,
        1800,
        120,
      ),
      zoneShrinkAmountMeters: clamp(
        patch.zoneShrinkAmountMeters ?? state.config.zoneShrinkAmountMeters,
        0,
        1000,
        75,
      ),
      itemsEnabled:
        typeof patch.itemsEnabled === 'boolean'
          ? patch.itemsEnabled
          : state.config.itemsEnabled,
      zoneCenter: nextCenter,
      initialZoneRadiusMeters: nextInitialR,
      minZoneRadiusMeters: nextMinR,
      customPolygon: nextPoly,
    };
    state.currentZoneRadiusMeters = state.config.initialZoneRadiusMeters;
  }

  private async startMatch(state: MatchState, now: number): Promise<void> {
    if (state.config.isRandomMode) {
      const pick =
        VALID_GAME_MODES[
          crypto.getRandomValues(new Uint32Array(1))[0] % VALID_GAME_MODES.length
        ];
      state.config.mode = pick;
    }

    state.baseZoneCenter = { ...state.config.zoneCenter };
    state.phase = 'head_start';
    state.startedAt = now;
    state.headStartEndsAt = now + state.config.headStartSeconds * 1000;
    const totalMs =
      Math.max(
        state.config.headStartSeconds + 60,
        state.config.matchDurationLimitSeconds ?? 1800,
      ) * 1000;
    state.roundEndsAt = now + totalMs;
    state.nextPingAt = undefined;
    state.nextZoneShrinkAt = undefined;
    state.nextCurfewShiftAt =
      state.config.mode === 'curfew' ? state.headStartEndsAt + 90_000 : undefined;
    state.currentZoneRadiusMeters = state.config.initialZoneRadiusMeters;
    state.pings = [];
    state.winner = undefined;
    state.endedReason = undefined;
    state.matchDurationSeconds = undefined;

    // Randomly assign Hunter(s) and Runners on match start so nobody picks in lobby.
    const playerList = Object.values(state.players);
    for (let i = playerList.length - 1; i > 0; i--) {
      const j = crypto.getRandomValues(new Uint32Array(1))[0] % (i + 1);
      [playerList[i], playerList[j]] = [playerList[j], playerList[i]];
    }
    // 1-5 players: 1 Hunter; 6-10 players: 2 Hunters; +1 Hunter every 5 players.
    const hunterCount = Math.max(1, Math.ceil(playerList.length / 5));
    state.initialRunnerCount = Math.max(0, playerList.length - hunterCount);

    playerList.forEach((player, idx) => {
      player.role = idx < hunterCount ? 'hunter' : 'runner';
      player.outOfBoundsSince = null;
      player.isOutOfBoundsExposed = false;
      player.ghostCloakActive = false;
      player.devRevealUntil = undefined;
      player.eliminated = false;
      player.eliminatedAt = undefined;
      player.matchedAt = now;
      player.disconnectedAt = null;
      player.lastPosition = undefined;
      player.tagCode = String(
        100000 +
          (crypto.getRandomValues(new Uint32Array(1))[0] % 900000),
      );
      player.healthDetails = {
        distanceMeters: 0,
        calories: 0,
        paceKmh: 0,
        staminaPercent: 100,
      };
      player.itemsRemaining = createInitialItems();
      this.syncAttachmentForPlayer(player);
    });

    this.tagFailHistory.clear();
    await this.saveState();
    this.broadcastRoomState(state, now, 'match_started');
    await this.scheduleNextAlarm(state);
  }

  private async handleLocationUpdate(
    state: MatchState,
    playerId: string,
    lat: number,
    lng: number,
    now: number,
    health?: PlayerState['healthDetails'],
  ): Promise<void> {
    const player = state.players[playerId];
    if (!player) return;
    if (
      typeof lat !== 'number' ||
      typeof lng !== 'number' ||
      !Number.isFinite(lat) ||
      !Number.isFinite(lng) ||
      lat < -90 ||
      lat > 90 ||
      lng < -180 ||
      lng > 180
    ) {
      return;
    }

    if (health && typeof health === 'object') {
      player.healthDetails = {
        distanceMeters: clamp(health.distanceMeters, 0, 1_000_000, 0),
        calories: clamp(health.calories, 0, 100_000, 0),
        paceKmh: clamp(health.paceKmh, 0, 120, 0),
        staminaPercent: clamp(health.staminaPercent, 0, 100, 100),
      };
    }
    player.lastPosition = { lat, lng, updatedAt: now };

    const wasExposed = Boolean(player.isOutOfBoundsExposed);

    if (
      player.role === 'runner' &&
      !player.eliminated &&
      (state.phase === 'head_start' || state.phase === 'active')
    ) {
      this.updateContinuousZoneRadius(state, now);
      this.updateRunnerBounds(state, player, now);
    }

    await this.saveState();

    const isNowExposed = Boolean(player.isOutOfBoundsExposed);
    const exposureChanged = wasExposed !== isNowExposed;

    // Strictly enforce Server-Side Stealth Rules on broadcast:
    // - If a Runner moved, NEVER send their live coords to Hunters unless exposed (>30s OOB).
    // - If a Hunter moved, NEVER send their live coords to Runners.
    if (player.role === 'runner') {
      this.broadcastRoomStateFiltered(state, now, (viewer) => {
        if (viewer.devRevealUntil != null && now < viewer.devRevealUntil) {
          return true;
        }
        if (viewer.role === 'hunter') {
          return isNowExposed || exposureChanged;
        }
        return true;
      });
    } else if (player.role === 'hunter') {
      this.broadcastRoomStateFiltered(state, now, (viewer) => {
        if (viewer.devRevealUntil != null && now < viewer.devRevealUntil) {
          return true;
        }
        return state.config.mode === 'mrx' || viewer.role !== 'runner';
      });
    } else {
      this.broadcastRoomStateFiltered(state, now, (viewer) => {
        if (viewer.devRevealUntil != null && now < viewer.devRevealUntil) {
          return true;
        }
        return viewer.role === 'spectator';
      });
    }

    if (
      player.role === 'runner' &&
      (state.phase === 'head_start' || state.phase === 'active')
    ) {
      await this.scheduleNextAlarm(state);
    }
  }

  private updateContinuousZoneRadius(state: MatchState, now: number): void {
    if (
      state.phase !== 'active' ||
      !state.headStartEndsAt ||
      !state.nextZoneShrinkAt
    ) {
      return;
    }
    const totalMs = Math.max(1000, state.nextZoneShrinkAt - state.headStartEndsAt);
    const elapsed = Math.max(0, Math.min(totalMs, now - state.headStartEndsAt));
    const fraction = elapsed / totalMs;
    const startR = state.config.initialZoneRadiusMeters;
    const minR = state.config.minZoneRadiusMeters;
    state.currentZoneRadiusMeters = startR - (startR - minR) * fraction;
  }

  private updateRunnerBounds(
    state: MatchState,
    player: PlayerState,
    now: number,
  ): void {
    if (!player.lastPosition || player.eliminated) return;
    let outside: boolean;
    const poly = state.config.customPolygon;
    if (poly && poly.length >= 3) {
      const initR = Math.max(1, state.config.initialZoneRadiusMeters);
      const factor = clamp(state.currentZoneRadiusMeters / initR, 0.05, 1, 1);
      const scaled = scalePolygon(poly, factor);
      outside = !isPointInPolygon(player.lastPosition, scaled);
    } else {
      const distance = haversineDistanceMeters(
        player.lastPosition,
        state.config.zoneCenter,
      );
      outside = distance > state.currentZoneRadiusMeters;
    }
    if (outside) {
      if (player.outOfBoundsSince == null) {
        player.outOfBoundsSince = now;
      }
      if (now - player.outOfBoundsSince >= OUT_OF_BOUNDS_GRACE_MS) {
        player.isOutOfBoundsExposed = true;
      }
    } else {
      player.outOfBoundsSince = null;
      player.isOutOfBoundsExposed = false;
    }
  }

  private countActiveRunners(state: MatchState): number {
    return Object.values(state.players).filter(
      (p) => p.role === 'runner' && !p.eliminated,
    ).length;
  }

  private reevaluateAllOutOfBounds(state: MatchState, now: number): void {
    for (const player of Object.values(state.players)) {
      if (player.role === 'runner' && !player.eliminated) {
        this.updateRunnerBounds(state, player, now);
      }
    }
  }

  private generatePingSnapshot(
    state: MatchState,
    now: number,
    consumeGhostCloak: boolean,
  ): void {
    for (const player of Object.values(state.players)) {
      if (player.role !== 'runner' || player.eliminated || !player.lastPosition) continue;

      if (player.ghostCloakActive) {
        if (consumeGhostCloak) {
          player.ghostCloakActive = false;
        }
        continue;
      }

      const snapshot: PingSnapshot = {
        id: crypto.randomUUID(),
        playerId: player.id,
        nickname: player.nickname,
        lat: player.lastPosition.lat,
        lng: player.lastPosition.lng,
        timestamp: now,
      };
      state.pings.push(snapshot);
    }

    if (state.pings.length > MAX_STORED_PINGS) {
      state.pings = state.pings.slice(-MAX_STORED_PINGS);
    }
  }

  private async handleTagSelf(
    state: MatchState,
    playerId: string,
    now: number,
  ): Promise<void> {
    if (state.phase !== 'head_start' && state.phase !== 'active') return;
    const player = state.players[playerId];
    if (!player || player.role !== 'runner' || player.eliminated) return;

    player.eliminatedAt = now;
    player.outOfBoundsSince = null;
    player.isOutOfBoundsExposed = false;
    player.ghostCloakActive = false;
    if (state.config.mode === 'outbreak') {
      player.role = 'hunter';
      player.eliminated = true;
    } else if (state.config.mode === 'imposter') {
      player.role = 'spectator';
      player.eliminated = true;
    } else {
      player.role = 'spectator';
      player.eliminated = true;
    }
    this.syncAttachmentForPlayer(player);

    if (this.countActiveRunners(state) === 0) {
      await this.endMatch(
        state,
        'hunters',
        'All runners have been tagged!',
        now,
      );
      return;
    }

    await this.saveState();
    this.broadcastRoomState(
      state,
      now,
      state.config.mode === 'imposter' ? undefined : 'player_tagged',
    );
  }

  private async handleTagByCode(
    ws: WebSocket,
    state: MatchState,
    hunterId: string,
    rawCode: string,
    now: number,
  ): Promise<void> {
    if (state.phase !== 'head_start' && state.phase !== 'active') return;
    const hunter = state.players[hunterId];
    if (!hunter || hunter.role !== 'hunter') return;
    if (typeof rawCode !== 'string') return;

    const fails = (this.tagFailHistory.get(hunterId) ?? []).filter(
      (ts) => now - ts < TAG_FAIL_WINDOW_MS,
    );
    if (fails.length >= MAX_TAG_FAILS_WINDOW) {
      this.sendError(ws, 'Too many wrong codes — wait a few seconds.');
      return;
    }

    const cleanCode = rawCode.trim();
    const target = Object.values(state.players).find(
      (p) => p.role === 'runner' && !p.eliminated && p.tagCode === cleanCode,
    );
    if (!target) {
      fails.push(now);
      this.tagFailHistory.set(hunterId, fails);
      this.sendError(ws, 'Invalid or inactive Runner Tag Code.');
      return;
    }

    this.tagFailHistory.delete(hunterId);
    await this.handleTagSelf(state, target.id, now);
  }

  private async handleDevReveal(
    ws: WebSocket,
    state: MatchState,
    playerId: string,
    passcode: string,
    now: number,
  ): Promise<void> {
    if (typeof passcode !== 'string' || passcode.trim() !== '0811') return;
    const player = state.players[playerId];
    if (!player) return;

    player.devRevealUntil = now + 10_000;
    await this.saveState();

    // Send full live positions ONLY to the requesting device.
    ws.send(
      JSON.stringify({
        type: 'room_state',
        data: buildClientRoomView(player, state, now),
      }),
    );

    await this.scheduleNextAlarm(state);
  }

  private async handleUseItem(
    ws: WebSocket,
    state: MatchState,
    playerId: string,
    item: 'ghost_cloak' | 'decoy' | 'pulse_scan',
    now: number,
  ): Promise<void> {
    if (!state.config.itemsEnabled) {
      this.sendError(ws, 'Tactical items are disabled in this match');
      return;
    }
    if (state.phase !== 'active' && state.phase !== 'head_start') return;

    const player = state.players[playerId];
    if (!player) return;
    if ((player.itemsRemaining[item] ?? 0) <= 0) {
      this.sendError(ws, `No ${item} remaining`);
      return;
    }

    if (item === 'ghost_cloak') {
      if (player.role !== 'runner') return;
      player.itemsRemaining.ghost_cloak -= 1;
      player.ghostCloakActive = true;
      await this.saveState();
      this.broadcastRoomStateFiltered(
        state,
        now,
        (v) => v.id === player.id,
        'item_used',
      );
      return;
    }

    if (item === 'decoy') {
      if (player.role !== 'runner' || !player.lastPosition) return;
      player.itemsRemaining.decoy -= 1;
      state.pings.push({
        id: crypto.randomUUID(),
        playerId: player.id,
        nickname: player.nickname,
        lat: player.lastPosition.lat,
        lng: player.lastPosition.lng,
        timestamp: now,
        isDecoy: true,
      });
      if (state.pings.length > MAX_STORED_PINGS) {
        state.pings = state.pings.slice(-MAX_STORED_PINGS);
      }
      await this.saveState();
      this.broadcastRoomState(state, now, 'ping_drop');
      return;
    }

    if (item === 'pulse_scan') {
      if (player.role !== 'hunter') return;
      player.itemsRemaining.pulse_scan -= 1;
      this.generatePingSnapshot(state, now, false);
      await this.saveState();
      this.broadcastRoomState(state, now, 'ping_drop');
    }
  }

  private handleRadioMessage(
    ws: WebSocket,
    state: MatchState,
    senderId: string,
    msg: Extract<ClientMessage, { type: 'radio_message' }>,
    now: number,
  ): void {
    const sender = state.players[senderId];
    if (!sender) return;
    if (sender.role !== 'hunter' && sender.role !== 'runner') {
      this.sendError(ws, 'Spectators cannot transmit on team radio.');
      return;
    }

    const cleanText =
      typeof msg.text === 'string' ? msg.text.trim().slice(0, 160) : undefined;
    const cleanAudio =
      typeof msg.audioBase64 === 'string' && msg.audioBase64.length <= 260_000
        ? msg.audioBase64
        : undefined;
    if (!cleanText && !cleanAudio) return;

    const payload: RadioMessage = {
      id: `${sender.id}-${now}`,
      senderId: sender.id,
      senderNickname: sender.nickname,
      channel: sender.role,
      ...(cleanText ? { text: cleanText } : {}),
      ...(cleanAudio ? { audioBase64: cleanAudio } : {}),
      ...(msg.durationMs ? { durationMs: msg.durationMs } : {}),
      timestamp: now,
    };

    const serialized = JSON.stringify({
      type: 'radio_message',
      data: payload,
    });

    for (const sock of this.ctx.getWebSockets()) {
      const att = sock.deserializeAttachment() as PlayerAttachment | null;
      if (!att?.id) continue;
      const viewer = state.players[att.id];
      if (!viewer || viewer.role !== sender.role) continue;
      try {
        sock.send(serialized);
      } catch {
        // Ignore closed socket; handled in webSocketClose.
      }
    }
  }

  private async endMatch(
    state: MatchState,
    winner: 'runners' | 'hunters',
    reason: string,
    now: number,
  ): Promise<void> {
    state.phase = 'ended';
    state.winner = winner;
    state.endedReason = reason;
    state.matchDurationSeconds = state.startedAt
      ? Math.max(0, Math.floor((now - state.startedAt) / 1000))
      : 0;
    state.nextPingAt = undefined;
    state.nextZoneShrinkAt = undefined;
    state.headStartEndsAt = undefined;
    state.roundEndsAt = undefined;

    await this.ctx.storage.deleteAlarm();
    await this.saveState();
    this.broadcastRoomState(state, now, 'match_ended');
  }

  private async resetToLobby(state: MatchState, now: number): Promise<void> {
    state.phase = 'lobby';
    if (state.baseZoneCenter) {
      state.config.zoneCenter = { ...state.baseZoneCenter };
      state.baseZoneCenter = undefined;
    }
    state.startedAt = undefined;
    state.headStartEndsAt = undefined;
    state.roundEndsAt = undefined;
    state.nextPingAt = undefined;
    state.nextZoneShrinkAt = undefined;
    state.nextCurfewShiftAt = undefined;
    state.initialRunnerCount = undefined;
    state.currentZoneRadiusMeters = state.config.initialZoneRadiusMeters;
    state.pings = [];
    state.winner = undefined;
    state.endedReason = undefined;
    state.matchDurationSeconds = undefined;

    for (const player of Object.values(state.players)) {
      if (player.role === 'spectator') {
        player.role = 'runner';
      }
      player.outOfBoundsSince = null;
      player.isOutOfBoundsExposed = false;
      player.ghostCloakActive = false;
      player.devRevealUntil = undefined;
      player.tagCode = undefined;
      player.eliminated = false;
      player.eliminatedAt = undefined;
      player.matchedAt = undefined;
      player.lastPosition = undefined;
      player.healthDetails = undefined;
      player.itemsRemaining = createInitialItems();
      this.syncAttachmentForPlayer(player);
    }

    this.tagFailHistory.clear();
    await this.ctx.storage.deleteAlarm();
    await this.saveState();
    this.broadcastRoomState(state, now);
  }

  private async handleDisconnect(ws: WebSocket): Promise<void> {
    const attachment = ws.deserializeAttachment() as PlayerAttachment | null;
    const otherSockets = this.ctx.getWebSockets().filter((s) => s !== ws);

    // Safety guard: when all players disconnect, cancel alarms and wipe storage.
    if (otherSockets.length === 0) {
      await this.cleanupRoom();
      return;
    }

    if (!attachment?.id) return;
    const state = await this.ensureState();
    const player = state.players[attachment.id];
    if (!player) return;

    const stillConnected = otherSockets.some((s) => {
      const att = s.deserializeAttachment() as PlayerAttachment | null;
      return att?.id === attachment.id;
    });

    if (!stillConnected) {
      if (state.phase === 'head_start' || state.phase === 'active') {
        // Keep player alive during a short grace period so brief cellular drops
        // do not wipe tagCode/items/role or demote them to spectator.
        player.disconnectedAt = Date.now();
        await this.saveState();
        await this.scheduleNextAlarm(state);
        return;
      }

      const wasHost = player.isHost;
      delete state.players[attachment.id];

      if (wasHost) {
        const nextHost = Object.values(state.players)[0];
        if (nextHost) {
          nextHost.isHost = true;
          this.syncAttachmentForPlayer(nextHost);
        }
      }

      await this.saveState();
      this.broadcastRoomState(state, Date.now());
    }
  }

  private async cleanupRoom(): Promise<void> {
    await this.ctx.storage.deleteAlarm();
    await this.ctx.storage.deleteAll();
    this.state = null;
    this.tagFailHistory.clear();
  }

  private async scheduleNextAlarm(state: MatchState): Promise<void> {
    const sockets = this.ctx.getWebSockets();
    // Safety guard: only schedule an alarm when match is actively running AND >= 1 socket connected.
    if (
      sockets.length === 0 ||
      (state.phase !== 'head_start' && state.phase !== 'active')
    ) {
      await this.ctx.storage.deleteAlarm();
      if (sockets.length === 0) {
        await this.cleanupRoom();
      }
      return;
    }

    const candidates: number[] = [];

    if (state.roundEndsAt) {
      candidates.push(state.roundEndsAt);
    }
    if (state.phase === 'head_start' && state.headStartEndsAt) {
      candidates.push(state.headStartEndsAt);
    }
    if (state.phase === 'active') {
      if (state.nextPingAt) candidates.push(state.nextPingAt);
      if (state.nextZoneShrinkAt) candidates.push(state.nextZoneShrinkAt);
      if (state.nextCurfewShiftAt) candidates.push(state.nextCurfewShiftAt);
      candidates.push(Math.max(Date.now(), this.lastOobTickAt) + OOB_TICK_MS);
    }

    for (const player of Object.values(state.players)) {
      if (player.devRevealUntil != null) {
        candidates.push(player.devRevealUntil);
      }
      if (player.disconnectedAt != null) {
        candidates.push(player.disconnectedAt + DISCONNECT_GRACE_MS);
      }
      if (
        player.role === 'runner' &&
        !player.eliminated &&
        player.outOfBoundsSince != null &&
        !player.isOutOfBoundsExposed
      ) {
        candidates.push(player.outOfBoundsSince + OUT_OF_BOUNDS_GRACE_MS);
      }
    }

    if (candidates.length === 0) {
      await this.ctx.storage.deleteAlarm();
      return;
    }

    const nextAt = Math.max(Date.now() + 50, Math.min(...candidates));
    await this.ctx.storage.setAlarm(nextAt);
  }

  private syncAttachmentForPlayer(player: PlayerState): void {
    for (const ws of this.ctx.getWebSockets()) {
      const att = ws.deserializeAttachment() as PlayerAttachment | null;
      if (att?.id === player.id) {
        ws.serializeAttachment({
          id: player.id,
          nickname: player.nickname,
          role: player.role,
          isHost: player.isHost,
        } satisfies PlayerAttachment);
      }
    }
  }

  private broadcastRoomState(
    state: MatchState,
    now: number,
    event?: string,
  ): void {
    this.broadcastRoomStateFiltered(state, now, () => true, event);
  }

  private broadcastRoomStateFiltered(
    state: MatchState,
    now: number,
    predicate: (viewer: PlayerState) => boolean,
    event?: string,
  ): void {
    for (const ws of this.ctx.getWebSockets()) {
      const att = ws.deserializeAttachment() as PlayerAttachment | null;
      if (!att?.id) continue;
      const viewer = state.players[att.id];
      if (!viewer || !predicate(viewer)) continue;

      const payload = {
        type: 'room_state',
        event,
        data: buildClientRoomView(viewer, state, now),
      };
      try {
        ws.send(JSON.stringify(payload));
      } catch {
        // Ignore closed socket; webSocketClose handles cleanup.
      }
    }
  }

  private sendError(ws: WebSocket, message: string): void {
    try {
      ws.send(JSON.stringify({ type: 'error', message }));
    } catch {
      // Ignore closed socket.
    }
  }
}

function clamp(val: number, min: number, max: number, fallback = min): number {
  if (typeof val !== 'number' || !Number.isFinite(val)) return fallback;
  return Math.max(min, Math.min(max, val));
}
