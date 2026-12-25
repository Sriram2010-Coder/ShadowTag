import type {
  ClientPingView,
  ClientPlayerView,
  ClientRoomView,
  ClientSelfView,
  MatchState,
  PlayerState,
} from './types.js';

/**
 * Projects the authoritative MatchState into a role-filtered ClientRoomView.
 *
 * Strictly enforces ShadowTag Server-Side Stealth Rules:
 * - Runners receive teammate live positions and zone info, and NEVER receive Hunter coordinates
 *   (except in Mr. X mode).
 * - Hunters receive teammate live positions and periodic Runner ping snapshots (with ageSeconds),
 *   and NEVER receive Runner live coordinates UNLESS the Runner has been out-of-bounds > 30s
 *   (`isOutOfBoundsExposed === true`).
 * - Spectators receive all live positions and ping snapshots.
 * - Secret `isRandomMode` mode is hidden during lobby until the match begins.
 * - Imposter mode keeps eliminated Runners masked as active Runners to other players.
 */
export function buildClientRoomView(
  viewer: PlayerState,
  state: MatchState,
  now: number = Date.now(),
): ClientRoomView {
  const devRevealActive =
    viewer.devRevealUntil != null && now < viewer.devRevealUntil;
  const isImposterActive =
    state.config.mode === 'imposter' &&
    (state.phase === 'head_start' || state.phase === 'active');

  const players: ClientPlayerView[] = Object.values(state.players).map(
    (player) => {
      const base: ClientPlayerView = {
        id: player.id,
        nickname: player.nickname,
        role: player.role,
        isHost: player.isHost,
        isOutOfBoundsExposed: player.isOutOfBoundsExposed,
        healthDetails: player.healthDetails,
      };

      if (player.id === viewer.id) {
        base.lastPosition = player.lastPosition;
        base.ghostCloakActive = player.ghostCloakActive;
        return base;
      }

      if (devRevealActive) {
        base.lastPosition = player.lastPosition;
        return base;
      }

      if (viewer.role === 'spectator') {
        base.lastPosition = player.lastPosition;
        return base;
      }

      if (viewer.role === 'runner') {
        // Mr. X mode: Runners can see all Hunters live.
        if (player.role === 'runner' || state.config.mode === 'mrx') {
          base.lastPosition = player.lastPosition;
        }
        // Imposter mode: mask eliminated teammates as runners (and keep showing their dot).
        if (isImposterActive && player.role === 'spectator') {
          base.role = 'runner';
          base.lastPosition = player.lastPosition;
        }
        return base;
      }

      // viewer.role === 'hunter'
      if (player.role === 'hunter') {
        base.lastPosition = player.lastPosition;
        return base;
      }

      if (isImposterActive && player.role === 'spectator') {
        base.role = 'runner';
      }

      // Out-of-Bounds Rule: Hunters only see live Runner coords if exposed (>30s outside zone).
      if (player.role === 'runner' && player.isOutOfBoundsExposed) {
        base.lastPosition = player.lastPosition;
      }

      return base;
    },
  );

  const pings: ClientPingView[] = state.pings.map((ping) => ({
    id: ping.id,
    playerId: ping.playerId,
    nickname: ping.nickname,
    lat: ping.lat,
    lng: ping.lng,
    timestamp: ping.timestamp,
    ageSeconds: Math.max(0, Math.floor((now - ping.timestamp) / 1000)),
  }));

  // Hide secret random mode during lobby so inspecting WebSocket traffic cannot spoil it.
  const configView =
    state.phase === 'lobby' && state.config.isRandomMode
      ? { ...state.config, mode: 'classic' as const }
      : state.config;

  const selfView: ClientSelfView = {
    id: viewer.id,
    nickname: viewer.nickname,
    role: viewer.role,
    isHost: viewer.isHost,
    lastPosition: viewer.lastPosition,
    outOfBoundsSince: viewer.outOfBoundsSince,
    isOutOfBoundsExposed: viewer.isOutOfBoundsExposed,
    ghostCloakActive: viewer.ghostCloakActive,
    tagCode: viewer.tagCode,
    eliminated: viewer.eliminated,
    healthDetails: viewer.healthDetails,
    itemsRemaining: viewer.itemsRemaining,
  };

  return {
    roomCode: state.roomCode,
    phase: state.phase,
    config: configView,
    initialRunnerCount: state.initialRunnerCount,
    startedAt: state.startedAt,
    headStartEndsAt: state.headStartEndsAt,
    roundEndsAt: state.roundEndsAt,
    nextPingAt: state.nextPingAt,
    nextZoneShrinkAt: state.nextZoneShrinkAt,
    currentZoneRadiusMeters: state.currentZoneRadiusMeters,
    self: selfView,
    players,
    pings,
    winner: state.winner,
    endedReason: state.endedReason,
    matchDurationSeconds: state.matchDurationSeconds,
  };
}
