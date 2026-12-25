export type PlayerRole = 'runner' | 'hunter' | 'spectator';

export type GameMode = 'classic' | 'outbreak' | 'imposter' | 'mrx' | 'curfew';

export type TacticalItemType = 'ghost_cloak' | 'decoy' | 'pulse_scan';

export type RoomPhase = 'lobby' | 'head_start' | 'active' | 'ended';

export interface LatLng {
  lat: number;
  lng: number;
}

export interface PlayerPosition extends LatLng {
  updatedAt: number;
}

export interface HealthDetails {
  distanceMeters: number;
  calories: number;
  paceKmh: number;
  staminaPercent: number;
}

export interface RadioMessage {
  id: string;
  senderId: string;
  senderNickname: string;
  channel: 'hunter' | 'runner';
  text?: string;
  audioBase64?: string;
  durationMs?: number;
  timestamp: number;
}

export interface MatchConfig {
  mode: GameMode;
  isRandomMode?: boolean;
  matchDurationLimitSeconds: number;
  headStartSeconds: number;
  pingIntervalSeconds: number;
  zoneShrinkIntervalSeconds: number;
  zoneShrinkAmountMeters: number;
  itemsEnabled: boolean;
  zoneCenter: LatLng;
  initialZoneRadiusMeters: number;
  minZoneRadiusMeters: number;
  customPolygon?: LatLng[];
}

export interface PingSnapshot {
  id: string;
  playerId: string;
  nickname: string;
  lat: number;
  lng: number;
  timestamp: number;
  /** Internal only — stripped before sending to Hunters. */
  isDecoy?: boolean;
}

export interface PlayerAttachment {
  id: string;
  nickname: string;
  role: PlayerRole;
  isHost: boolean;
}

export interface PlayerState extends PlayerAttachment {
  lastPosition?: PlayerPosition;
  outOfBoundsSince?: number | null;
  isOutOfBoundsExposed?: boolean;
  ghostCloakActive?: boolean;
  devRevealUntil?: number;
  tagCode?: string;
  /** Internal only: tracks elimination in imposter mode without changing visible role. */
  eliminated?: boolean;
  /** Internal only: disconnect grace period tracking. */
  disconnectedAt?: number | null;
  /** Internal only: timestamp when player was tagged/eliminated. */
  eliminatedAt?: number;
  /** Internal only: timestamp when player joined the match. */
  matchedAt?: number;
  healthDetails?: HealthDetails;
  itemsRemaining: Record<TacticalItemType, number>;
}

export interface MatchState {
  roomCode: string;
  phase: RoomPhase;
  config: MatchConfig;
  baseZoneCenter?: LatLng;
  initialRunnerCount?: number;
  startedAt?: number;
  headStartEndsAt?: number;
  roundEndsAt?: number;
  nextPingAt?: number;
  nextZoneShrinkAt?: number;
  nextCurfewShiftAt?: number;
  currentZoneRadiusMeters: number;
  players: Record<string, PlayerState>;
  pings: PingSnapshot[];
  winner?: 'runners' | 'hunters';
  endedReason?: string;
  matchDurationSeconds?: number;
}

export interface ClientPlayerView {
  id: string;
  nickname: string;
  role: PlayerRole;
  isHost: boolean;
  lastPosition?: PlayerPosition;
  isOutOfBoundsExposed?: boolean;
  ghostCloakActive?: boolean;
  healthDetails?: HealthDetails;
}

export interface ClientPingView {
  id: string;
  playerId: string;
  nickname: string;
  lat: number;
  lng: number;
  timestamp: number;
  ageSeconds: number;
}

export interface ClientSelfView {
  id: string;
  nickname: string;
  role: PlayerRole;
  isHost: boolean;
  lastPosition?: PlayerPosition;
  outOfBoundsSince?: number | null;
  isOutOfBoundsExposed?: boolean;
  ghostCloakActive?: boolean;
  tagCode?: string;
  eliminated?: boolean;
  healthDetails?: HealthDetails;
  itemsRemaining: Record<TacticalItemType, number>;
}

export interface ClientRoomView {
  roomCode: string;
  phase: RoomPhase;
  config: MatchConfig;
  initialRunnerCount?: number;
  startedAt?: number;
  headStartEndsAt?: number;
  roundEndsAt?: number;
  nextPingAt?: number;
  nextZoneShrinkAt?: number;
  currentZoneRadiusMeters: number;
  self: ClientSelfView;
  players: ClientPlayerView[];
  pings: ClientPingView[];
  winner?: 'runners' | 'hunters';
  endedReason?: string;
  matchDurationSeconds?: number;
}

export type ClientMessage =
  | {
      type: 'ping';
      ts?: number;
    }
  | {
      type: 'join';
      playerId: string;
      nickname: string;
      role?: PlayerRole;
    }
  | {
      type: 'update_config';
      config: Partial<MatchConfig>;
    }
  | {
      type: 'set_role';
      targetPlayerId: string;
      role: PlayerRole;
    }
  | {
      type: 'start_match';
    }
  | {
      type: 'location_update';
      lat: number;
      lng: number;
      health?: HealthDetails;
    }
  | {
      type: 'tag_self';
    }
  | {
      type: 'tag_by_code';
      tagCode: string;
    }
  | {
      type: 'use_item';
      item: TacticalItemType;
    }
  | {
      type: 'radio_message';
      text?: string;
      audioBase64?: string;
      durationMs?: number;
    }
  | {
      type: 'dev_reveal';
      passcode: string;
    }
  | {
      type: 'end_match';
    }
  | {
      type: 'play_again';
    };

export const DEFAULT_MATCH_CONFIG: MatchConfig = {
  mode: 'classic',
  isRandomMode: false,
  matchDurationLimitSeconds: 1800,
  headStartSeconds: 120,
  pingIntervalSeconds: 60,
  zoneShrinkIntervalSeconds: 120,
  zoneShrinkAmountMeters: 75,
  itemsEnabled: true,
  zoneCenter: { lat: 37.7749, lng: -122.4194 },
  initialZoneRadiusMeters: 500,
  minZoneRadiusMeters: 60,
  customPolygon: [],
};

export const VALID_GAME_MODES: ReadonlyArray<GameMode> = [
  'classic',
  'outbreak',
  'imposter',
  'mrx',
  'curfew',
];

export const VALID_ROLES: ReadonlyArray<PlayerRole> = [
  'runner',
  'hunter',
  'spectator',
];

export function createInitialItems(): Record<TacticalItemType, number> {
  return {
    ghost_cloak: 1,
    decoy: 1,
    pulse_scan: 1,
  };
}
