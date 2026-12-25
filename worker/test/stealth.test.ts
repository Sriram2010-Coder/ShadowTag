import { describe, expect, it, vi, beforeEach, afterEach } from 'vitest';
import { computeHunterCount, GameRoom } from '../src/game_room.js';
import { buildClientRoomView } from '../src/stealth.js';
import {
  createInitialItems,
  DEFAULT_MATCH_CONFIG,
  type ClientRoomView,
  type MatchState,
  type PlayerAttachment,
  type PlayerState,
} from '../src/types.js';

function makeMockSocket() {
  let attachment: unknown = null;
  const sent: string[] = [];
  const ws = {
    send: vi.fn((data: string) => {
      sent.push(data);
    }),
    serializeAttachment: vi.fn((val: unknown) => {
      attachment = val;
    }),
    deserializeAttachment: vi.fn(() => attachment),
    close: vi.fn(),
  };
  return {
    ws: ws as unknown as WebSocket,
    sent,
    getMessages: () =>
      sent.map(
        (raw) =>
          JSON.parse(raw) as {
            type: string;
            event?: string;
            data: ClientRoomView;
          },
      ),
    clearMessages: () => {
      sent.length = 0;
    },
  };
}

function makeMockDurableObjectState() {
  const store = new Map<string, unknown>();
  let alarmAt: number | null = null;
  const sockets: WebSocket[] = [];

  const storage = {
    get: vi.fn(async <T>(key: string) => store.get(key) as T | undefined),
    put: vi.fn(async (key: string, val: unknown) => {
      store.set(key, structuredClone(val));
    }),
    deleteAll: vi.fn(async () => {
      store.clear();
    }),
    setAlarm: vi.fn(async (ts: number) => {
      alarmAt = ts;
    }),
    deleteAlarm: vi.fn(async () => {
      alarmAt = null;
    }),
    getAlarm: vi.fn(async () => alarmAt),
  };

  const ctx = {
    storage,
    acceptWebSocket: vi.fn((ws: WebSocket) => {
      sockets.push(ws);
    }),
    getWebSockets: vi.fn(() => [...sockets]),
    removeSocket: (ws: WebSocket) => {
      const idx = sockets.indexOf(ws);
      if (idx >= 0) sockets.splice(idx, 1);
    },
  };

  return {
    ctx: ctx as unknown as DurableObjectState & {
      removeSocket: (ws: WebSocket) => void;
    },
    storage,
    sockets,
    getAlarmAt: () => alarmAt,
  };
}

describe('Server-Side Stealth Rules (buildClientRoomView)', () => {
  it('hides Hunter coordinates from Runners and Runner live coordinates from Hunters', () => {
    const runner1: PlayerState = {
      id: 'r1',
      nickname: 'Runner1',
      role: 'runner',
      isHost: false,
      lastPosition: { lat: 37.775, lng: -122.419, updatedAt: 1000 },
      itemsRemaining: createInitialItems(),
    };
    const runner2: PlayerState = {
      id: 'r2',
      nickname: 'Runner2',
      role: 'runner',
      isHost: false,
      lastPosition: { lat: 37.776, lng: -122.418, updatedAt: 1000 },
      itemsRemaining: createInitialItems(),
    };
    const hunter1: PlayerState = {
      id: 'h1',
      nickname: 'Hunter1',
      role: 'hunter',
      isHost: true,
      lastPosition: { lat: 37.774, lng: -122.42, updatedAt: 1000 },
      itemsRemaining: createInitialItems(),
    };

    const state: MatchState = {
      roomCode: 'ABC123',
      phase: 'active',
      config: { ...DEFAULT_MATCH_CONFIG },
      currentZoneRadiusMeters: 500,
      players: { r1: runner1, r2: runner2, h1: hunter1 },
      pings: [
        {
          id: 'p1',
          playerId: 'r1',
          nickname: 'Runner1',
          lat: 37.7751,
          lng: -122.4191,
          timestamp: 10_000,
          isDecoy: true,
        },
      ],
    };

    const runnerView = buildClientRoomView(runner1, state, 25_000);
    const seenHunterByRunner = runnerView.players.find((p) => p.id === 'h1');
    const seenTeammateByRunner = runnerView.players.find((p) => p.id === 'r2');
    expect(seenHunterByRunner?.lastPosition).toBeUndefined();
    expect(seenTeammateByRunner?.lastPosition).toEqual(runner2.lastPosition);

    const hunterView = buildClientRoomView(hunter1, state, 25_000);
    const seenRunnerByHunter = hunterView.players.find((p) => p.id === 'r1');
    expect(seenRunnerByHunter?.lastPosition).toBeUndefined();
    expect(hunterView.pings).toHaveLength(1);
    expect(hunterView.pings[0].ageSeconds).toBe(15);
    expect((hunterView.pings[0] as unknown as Record<string, unknown>).isDecoy).toBeUndefined();
  });
});

describe('GameRoom Durable Object WebSocket & Alarm integration', () => {
  beforeEach(() => {
    vi.useFakeTimers();
    vi.setSystemTime(new Date('2026-01-01T00:00:00.000Z'));
  });

  afterEach(() => {
    vi.useRealTimers();
  });

  it('never sends Runner live coordinates to Hunters between pings, exposes after 30s OOB, and cleans up on disconnect', async () => {
    const mockDo = makeMockDurableObjectState();
    const room = new GameRoom(mockDo.ctx, {
      GAME_ROOM: {} as DurableObjectNamespace,
      DB: {} as D1Database,
    });

    let hunterSock = makeMockSocket();
    let runnerSock = makeMockSocket();
    let extraSock = makeMockSocket();
    mockDo.ctx.acceptWebSocket(hunterSock.ws);
    mockDo.ctx.acceptWebSocket(runnerSock.ws);
    mockDo.ctx.acceptWebSocket(extraSock.ws);

    // Join Hunter (Host) and 2 Runners (min 3 players required)
    await room.webSocketMessage(
      hunterSock.ws,
      JSON.stringify({
        type: 'join',
        playerId: 'h1',
        nickname: 'AlphaHunter',
        role: 'hunter',
      }),
    );
    await room.webSocketMessage(
      extraSock.ws,
      JSON.stringify({
        type: 'join',
        playerId: 'r2',
        nickname: 'ExtraRunner',
        role: 'runner',
      }),
    );
    await room.webSocketMessage(
      runnerSock.ws,
      JSON.stringify({
        type: 'join',
        playerId: 'r1',
        nickname: 'ShadowRunner',
        role: 'runner',
      }),
    );

    // Verify serializeAttachment stored id, nickname, role
    const rAtt = runnerSock.ws.deserializeAttachment() as PlayerAttachment;
    expect(rAtt).toMatchObject({
      id: 'r1',
      nickname: 'ShadowRunner',
      role: 'runner',
      isHost: false,
    });

    // Configure short timers for test
    await room.webSocketMessage(
      hunterSock.ws,
      JSON.stringify({
        type: 'update_config',
        config: {
          mode: 'outbreak',
          headStartSeconds: 10,
          pingIntervalSeconds: 30,
          zoneShrinkIntervalSeconds: 60,
          itemsEnabled: true,
          zoneCenter: { lat: 37.7749, lng: -122.4194 },
          initialZoneRadiusMeters: 500,
        },
      }),
    );

    await room.webSocketMessage(
      hunterSock.ws,
      JSON.stringify({ type: 'start_match' }),
    );
    expect(mockDo.getAlarmAt()).not.toBeNull();

    // Roles are randomly assigned on match start; bind variables so hunterSock is the Hunter.
    const trio = [hunterSock, runnerSock, extraSock];
    const hIdx = trio.findIndex(
      (s) => (s.ws.deserializeAttachment() as PlayerAttachment).role === 'hunter',
    );
    hunterSock = trio[hIdx];
    const runners = trio.filter((_, i) => i !== hIdx);
    runnerSock = runners[0];
    extraSock = runners[1];
    const runnerId = (runnerSock.ws.deserializeAttachment() as PlayerAttachment).id;

    // Advance past head start -> active
    vi.advanceTimersByTime(10_000);
    await room.alarm();

    hunterSock.clearMessages();
    runnerSock.clearMessages();

    // Runner sends live GPS inside zone
    await room.webSocketMessage(
      runnerSock.ws,
      JSON.stringify({
        type: 'location_update',
        lat: 37.775,
        lng: -122.4195,
      }),
    );

    // Hunter MUST NOT receive any message or Runner live coordinates between pings!
    expect(hunterSock.getMessages()).toHaveLength(0);

    runnerSock.clearMessages();

    // Hunter sends live GPS -> Runner MUST NOT receive Hunter coordinates!
    await room.webSocketMessage(
      hunterSock.ws,
      JSON.stringify({
        type: 'location_update',
        lat: 37.774,
        lng: -122.42,
      }),
    );
    expect(runnerSock.getMessages()).toHaveLength(0);

    // Advance 30s to trigger periodic ping
    vi.advanceTimersByTime(30_000);
    await room.alarm();

    const hunterPingMsgs = hunterSock.getMessages();
    expect(hunterPingMsgs.length).toBeGreaterThan(0);
    const lastHunterView = hunterPingMsgs[hunterPingMsgs.length - 1].data;
    expect(lastHunterView.pings).toHaveLength(1);
    expect(lastHunterView.pings[0].lat).toBeCloseTo(37.775);
    expect(
      lastHunterView.players.find((p) => p.id === runnerId)?.lastPosition,
    ).toBeUndefined();

    // Runner activates ghost_cloak -> skips next ping
    await room.webSocketMessage(
      runnerSock.ws,
      JSON.stringify({ type: 'use_item', item: 'ghost_cloak' }),
    );
    vi.advanceTimersByTime(30_000);
    await room.alarm();
    const afterCloakView =
      hunterSock.getMessages()[hunterSock.getMessages().length - 1].data;
    // Still only 1 ping (the previous one) because ghost_cloak skipped the new ping
    expect(afterCloakView.pings).toHaveLength(1);

    // Runner moves outside the 500m zone (~2km north)
    hunterSock.clearMessages();
    await room.webSocketMessage(
      runnerSock.ws,
      JSON.stringify({
        type: 'location_update',
        lat: 37.795,
        lng: -122.4194,
      }),
    );
    // Still within 30s grace period -> Hunter still gets nothing
    expect(hunterSock.getMessages()).toHaveLength(0);

    // Advance 31s -> OOB exposure alarm fires
    vi.advanceTimersByTime(31_000);
    await room.alarm();
    const oobView =
      hunterSock.getMessages()[hunterSock.getMessages().length - 1].data;
    const exposedRunner = oobView.players.find((p) => p.id === runnerId);
    expect(exposedRunner?.isOutOfBoundsExposed).toBe(true);
    expect(exposedRunner?.lastPosition?.lat).toBeCloseTo(37.795);

    // Outbreak mode: both Runners tag out -> convert to Hunters and end match
    await room.webSocketMessage(
      runnerSock.ws,
      JSON.stringify({ type: 'tag_self' }),
    );
    await room.webSocketMessage(
      extraSock.ws,
      JSON.stringify({ type: 'tag_self' }),
    );
    const endedView =
      hunterSock.getMessages()[hunterSock.getMessages().length - 1].data;
    expect(endedView.phase).toBe('ended');
    expect(endedView.winner).toBe('hunters');
    expect(endedView.players.find((p) => p.id === runnerId)?.role).toBe(
      'hunter',
    );

    // Disconnect all sockets -> alarm cancelled and storage wiped
    mockDo.ctx.removeSocket(hunterSock.ws);
    await room.webSocketClose(hunterSock.ws, 1000, 'bye', true);
    mockDo.ctx.removeSocket(runnerSock.ws);
    await room.webSocketClose(runnerSock.ws, 1000, 'bye', true);
    mockDo.ctx.removeSocket(extraSock.ws);
    await room.webSocketClose(extraSock.ws, 1000, 'bye', true);

    expect(mockDo.storage.deleteAlarm).toHaveBeenCalled();
    expect(mockDo.storage.deleteAll).toHaveBeenCalled();
  });

  it('propagates isRandomMode to joined players and assigns random roles on start', async () => {
    const mockDo = makeMockDurableObjectState();
    const room = new GameRoom(mockDo.ctx, {} as never);
    const hostSock = makeMockSocket();
    const guestSock = makeMockSocket();

    mockDo.ctx.acceptWebSocket(hostSock.ws);
    await room.webSocketMessage(
      hostSock.ws,
      JSON.stringify({ type: 'join', playerId: 'p1', nickname: 'Host' }),
    );
    await room.webSocketMessage(
      hostSock.ws,
      JSON.stringify({
        type: 'update_config',
        config: { mode: 'mrx', isRandomMode: true },
      }),
    );

    mockDo.ctx.acceptWebSocket(guestSock.ws);
    await room.webSocketMessage(
      guestSock.ws,
      JSON.stringify({ type: 'join', playerId: 'p2', nickname: 'Guest' }),
    );

    const guestLobby =
      guestSock.getMessages()[guestSock.getMessages().length - 1].data;
    expect(guestLobby.config.isRandomMode).toBe(true);
    expect(guestLobby.config.mode).toBe('mrx');

    const guestSock2 = makeMockSocket();
    mockDo.ctx.acceptWebSocket(guestSock2.ws);
    await room.webSocketMessage(
      guestSock2.ws,
      JSON.stringify({ type: 'join', playerId: 'p3', nickname: 'Guest2' }),
    );

    await room.webSocketMessage(
      hostSock.ws,
      JSON.stringify({ type: 'start_match' }),
    );
    const started =
      guestSock.getMessages()[guestSock.getMessages().length - 1].data;
    expect(started.phase).toBe('head_start');
    expect(started.roundEndsAt).toBeDefined();
    const roles = started.players.map((p) => p.role);
    expect(roles).toContain('hunter');
    expect(roles).toContain('runner');

    // Hunter tags every Runner by their 6-digit tagCode -> game ends when all Runners are caught!
    const allSocks = [hostSock, guestSock, guestSock2];
    const activeHunterSock = allSocks.find(
      (s) =>
        (s.ws.deserializeAttachment() as PlayerAttachment).role === 'hunter',
    )!;
    const runnerSocks = allSocks.filter((s) => s !== activeHunterSock);
    for (const rs of runnerSocks) {
      const rState = rs.getMessages()[rs.getMessages().length - 1].data;
      const runnerTagCode = rState.self.tagCode;
      expect(runnerTagCode).toMatch(/^\d{6}$/);
      await room.webSocketMessage(
        activeHunterSock.ws,
        JSON.stringify({ type: 'tag_by_code', tagCode: runnerTagCode }),
      );
    }
    const ended =
      activeHunterSock.getMessages()[activeHunterSock.getMessages().length - 1]
        .data;
    expect(ended.phase).toBe('ended');
    expect(ended.winner).toBe('hunters');
  });

  it('rejects start_match when fewer than 3 players are in the lobby', async () => {
    const mockDo = makeMockDurableObjectState();
    const room = new GameRoom(mockDo.ctx, {} as never);
    const s1 = makeMockSocket();
    const s2 = makeMockSocket();

    mockDo.ctx.acceptWebSocket(s1.ws);
    await room.webSocketMessage(
      s1.ws,
      JSON.stringify({ type: 'join', playerId: 'p1', nickname: 'Host' }),
    );
    await room.webSocketMessage(
      s1.ws,
      JSON.stringify({ type: 'start_match' }),
    );
    expect(s1.getMessages().at(-1)?.type).toBe('error');

    mockDo.ctx.acceptWebSocket(s2.ws);
    await room.webSocketMessage(
      s2.ws,
      JSON.stringify({ type: 'join', playerId: 'p2', nickname: 'Guest' }),
    );
    await room.webSocketMessage(
      s1.ws,
      JSON.stringify({ type: 'start_match' }),
    );
    expect(s1.getMessages().at(-1)?.type).toBe('error');
    expect(
      (s1.getMessages().at(-1) as { type: string; message?: string } | undefined)
        ?.message,
    ).toContain('at least 3 players');
  });

  it('isolates walkie-talkie radio_message strictly to same-role squad', async () => {
    const mockDo = makeMockDurableObjectState();
    const room = new GameRoom(mockDo.ctx, {} as never);
    const s1 = makeMockSocket();
    const s2 = makeMockSocket();
    const s3 = makeMockSocket();

    mockDo.ctx.acceptWebSocket(s1.ws);
    await room.webSocketMessage(
      s1.ws,
      JSON.stringify({ type: 'join', playerId: 'u1', nickname: 'Alpha' }),
    );
    mockDo.ctx.acceptWebSocket(s2.ws);
    await room.webSocketMessage(
      s2.ws,
      JSON.stringify({ type: 'join', playerId: 'u2', nickname: 'Bravo' }),
    );
    mockDo.ctx.acceptWebSocket(s3.ws);
    await room.webSocketMessage(
      s3.ws,
      JSON.stringify({ type: 'join', playerId: 'u3', nickname: 'Charlie' }),
    );
    await room.webSocketMessage(
      s1.ws,
      JSON.stringify({ type: 'start_match' }),
    );

    const radioSocks = [s1, s2, s3];
    const hunterWs = radioSocks.find(
      (s) =>
        (s.ws.deserializeAttachment() as PlayerAttachment).role === 'hunter',
    )!;
    const runnerWs = radioSocks.find((s) => s !== hunterWs)!;

    hunterWs.clearMessages();
    runnerWs.clearMessages();

    // Hunter sends team radio -> Runner MUST NOT receive it!
    await room.webSocketMessage(
      hunterWs.ws,
      JSON.stringify({ type: 'radio_message', text: 'Spotted near gate' }),
    );
    expect(hunterWs.getMessages()).toHaveLength(1);
    expect(hunterWs.getMessages()[0].type).toBe('radio_message');
    expect(runnerWs.getMessages()).toHaveLength(0);

    // Runner sends team radio -> Hunter MUST NOT receive it!
    await room.webSocketMessage(
      runnerWs.ws,
      JSON.stringify({ type: 'radio_message', text: 'Hiding by trees' }),
    );
    expect(runnerWs.getMessages()).toHaveLength(1);
    expect(runnerWs.getMessages()[0].type).toBe('radio_message');
    expect(hunterWs.getMessages()).toHaveLength(1);
  });

  it('assigns 2 Hunters per 5 Runners while keeping the old baseline rule', async () => {
    expect(computeHunterCount(3)).toBe(1);
    expect(computeHunterCount(5)).toBe(1);
    expect(computeHunterCount(6)).toBe(2);
    expect(computeHunterCount(7)).toBe(2); // 2 Hunters, 5 Runners
    expect(computeHunterCount(14)).toBe(4); // 4 Hunters, 10 Runners
    expect(computeHunterCount(21)).toBe(6); // 6 Hunters, 15 Runners

    const mockDo = makeMockDurableObjectState();
    const room = new GameRoom(mockDo.ctx, {} as never);
    const sockets = Array.from({ length: 6 }, () => makeMockSocket());

    for (let i = 0; i < 6; i++) {
      mockDo.ctx.acceptWebSocket(sockets[i].ws);
      await room.webSocketMessage(
        sockets[i].ws,
        JSON.stringify({ type: 'join', playerId: `u${i}`, nickname: `P${i}` }),
      );
    }

    await room.webSocketMessage(
      sockets[0].ws,
      JSON.stringify({ type: 'start_match' }),
    );

    const started =
      sockets[0].getMessages()[sockets[0].getMessages().length - 1].data;
    const hunters = started.players.filter((p) => p.role === 'hunter');
    const runners = started.players.filter((p) => p.role === 'runner');
    expect(hunters).toHaveLength(2);
    expect(runners).toHaveLength(4);
  });

  it('reveals all live locations for 10s only to device entering passcode 0811', async () => {
    vi.useFakeTimers();
    vi.setSystemTime(new Date('2026-01-01T00:00:00Z'));

    const mockDo = makeMockDurableObjectState();
    const room = new GameRoom(mockDo.ctx, {} as never);
    const s1 = makeMockSocket();
    const s2 = makeMockSocket();
    const s3 = makeMockSocket();

    mockDo.ctx.acceptWebSocket(s1.ws);
    await room.webSocketMessage(
      s1.ws,
      JSON.stringify({ type: 'join', playerId: 'p1', nickname: 'One' }),
    );
    mockDo.ctx.acceptWebSocket(s2.ws);
    await room.webSocketMessage(
      s2.ws,
      JSON.stringify({ type: 'join', playerId: 'p2', nickname: 'Two' }),
    );
    mockDo.ctx.acceptWebSocket(s3.ws);
    await room.webSocketMessage(
      s3.ws,
      JSON.stringify({ type: 'join', playerId: 'p3', nickname: 'Three' }),
    );
    await room.webSocketMessage(
      s1.ws,
      JSON.stringify({ type: 'start_match' }),
    );

    await room.webSocketMessage(
      s1.ws,
      JSON.stringify({ type: 'location_update', lat: 37.775, lng: -122.419 }),
    );
    await room.webSocketMessage(
      s2.ws,
      JSON.stringify({ type: 'location_update', lat: 37.776, lng: -122.418 }),
    );
    await room.webSocketMessage(
      s3.ws,
      JSON.stringify({ type: 'location_update', lat: 37.777, lng: -122.417 }),
    );

    // Wrong passcode -> no reveal
    s1.clearMessages();
    await room.webSocketMessage(
      s1.ws,
      JSON.stringify({ type: 'dev_reveal', passcode: '9999' }),
    );
    expect(s1.getMessages()).toHaveLength(0);

    // Correct passcode 0811 -> s1 sees s2 live, s2 still doesn't see s1
    await room.webSocketMessage(
      s1.ws,
      JSON.stringify({ type: 'dev_reveal', passcode: '0811' }),
    );
    const s1View = s1.getMessages()[s1.getMessages().length - 1].data;
    expect(s1View.players.every((p) => p.lastPosition != null)).toBe(true);

    // Advance 10s -> alarm expires reveal
    vi.advanceTimersByTime(10_500);
    await room.alarm();
    const afterExpire = s1.getMessages()[s1.getMessages().length - 1].data;
    const other = afterExpire.players.find(
      (p) => p.id !== afterExpire.self.id && p.role !== afterExpire.self.role,
    );
    expect(other?.lastPosition).toBeUndefined();

    vi.useRealTimers();
  });
});
