use serde::{Deserialize, Serialize};
use std::collections::HashMap;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum PlayerRole {
    Runner,
    Hunter,
    Spectator,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum GameMode {
    Classic,
    Outbreak,
    Imposter,
    Mrx,
    Curfew,
}

pub const VALID_GAME_MODES: [GameMode; 5] = [
    GameMode::Classic,
    GameMode::Outbreak,
    GameMode::Imposter,
    GameMode::Mrx,
    GameMode::Curfew,
];

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum TacticalItemType {
    GhostCloak,
    Decoy,
    PulseScan,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum RoomPhase {
    Lobby,
    HeadStart,
    Active,
    Ended,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum WinnerSide {
    Runners,
    Hunters,
}

#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
pub struct LatLng {
    pub lat: f64,
    pub lng: f64,
}

#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PlayerPosition {
    pub lat: f64,
    pub lng: f64,
    pub updated_at: i64,
}

#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct HealthDetails {
    pub distance_meters: f64,
    pub calories: f64,
    pub pace_kmh: f64,
    pub stamina_percent: f64,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct RadioMessage {
    pub id: String,
    pub sender_id: String,
    pub sender_nickname: String,
    pub channel: PlayerRole,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub text: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub audio_base64: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub duration_ms: Option<i64>,
    pub timestamp: i64,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct MatchConfig {
    pub mode: GameMode,
    #[serde(default)]
    pub is_random_mode: bool,
    pub match_duration_limit_seconds: f64,
    pub head_start_seconds: f64,
    pub ping_interval_seconds: f64,
    pub zone_shrink_interval_seconds: f64,
    pub zone_shrink_amount_meters: f64,
    pub items_enabled: bool,
    pub zone_center: LatLng,
    pub initial_zone_radius_meters: f64,
    pub min_zone_radius_meters: f64,
    #[serde(default)]
    pub custom_polygon: Vec<LatLng>,
}

impl Default for MatchConfig {
    fn default() -> Self {
        Self {
            mode: GameMode::Classic,
            is_random_mode: false,
            match_duration_limit_seconds: 1800.0,
            head_start_seconds: 120.0,
            ping_interval_seconds: 60.0,
            zone_shrink_interval_seconds: 120.0,
            zone_shrink_amount_meters: 75.0,
            items_enabled: true,
            zone_center: LatLng {
                lat: 37.7749,
                lng: -122.4194,
            },
            initial_zone_radius_meters: 500.0,
            min_zone_radius_meters: 60.0,
            custom_polygon: Vec::new(),
        }
    }
}

#[derive(Debug, Clone, Default, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct MatchConfigPatch {
    pub mode: Option<GameMode>,
    pub is_random_mode: Option<bool>,
    pub match_duration_limit_seconds: Option<f64>,
    pub head_start_seconds: Option<f64>,
    pub ping_interval_seconds: Option<f64>,
    pub zone_shrink_interval_seconds: Option<f64>,
    pub zone_shrink_amount_meters: Option<f64>,
    pub items_enabled: Option<bool>,
    pub zone_center: Option<LatLng>,
    pub initial_zone_radius_meters: Option<f64>,
    pub min_zone_radius_meters: Option<f64>,
    pub custom_polygon: Option<Vec<serde_json::Value>>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PingSnapshot {
    pub id: String,
    pub player_id: String,
    pub nickname: String,
    pub lat: f64,
    pub lng: f64,
    pub timestamp: i64,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub is_decoy: Option<bool>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PlayerAttachment {
    pub id: String,
    pub nickname: String,
    pub role: PlayerRole,
    pub is_host: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ItemsRemaining {
    pub ghost_cloak: i32,
    pub decoy: i32,
    pub pulse_scan: i32,
}

impl Default for ItemsRemaining {
    fn default() -> Self {
        Self {
            ghost_cloak: 1,
            decoy: 1,
            pulse_scan: 1,
        }
    }
}

impl ItemsRemaining {
    pub fn get(&self, item: TacticalItemType) -> i32 {
        match item {
            TacticalItemType::GhostCloak => self.ghost_cloak,
            TacticalItemType::Decoy => self.decoy,
            TacticalItemType::PulseScan => self.pulse_scan,
        }
    }

    pub fn dec(&mut self, item: TacticalItemType) {
        match item {
            TacticalItemType::GhostCloak => self.ghost_cloak -= 1,
            TacticalItemType::Decoy => self.decoy -= 1,
            TacticalItemType::PulseScan => self.pulse_scan -= 1,
        }
    }
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PendingTagClaim {
    pub claim_id: String,
    pub hunter_id: String,
    pub hunter_nickname: String,
    pub runner_id: String,
    pub runner_nickname: String,
    pub distance_meters: f64,
    pub ble_verified: bool,
    pub created_at: i64,
    pub expires_at: i64,
    #[serde(default)]
    pub disputed: bool,
    #[serde(default)]
    pub runner_disputes_used: u32,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PlayerState {
    pub id: String,
    pub nickname: String,
    pub role: PlayerRole,
    pub is_host: bool,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub last_position: Option<PlayerPosition>,
    #[serde(default)]
    pub out_of_bounds_since: Option<i64>,
    #[serde(default)]
    pub is_out_of_bounds_exposed: bool,
    #[serde(default)]
    pub ghost_cloak_active: bool,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub dev_reveal_until: Option<i64>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub tag_code: Option<String>,
    #[serde(default)]
    pub eliminated: bool,
    #[serde(default)]
    pub disconnected_at: Option<i64>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub eliminated_at: Option<i64>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub matched_at: Option<i64>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub health_details: Option<HealthDetails>,
    #[serde(default)]
    pub items_remaining: ItemsRemaining,
    #[serde(default)]
    pub disputes_used: u32,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub contested_ping_until: Option<i64>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct MatchState {
    pub room_code: String,
    pub phase: RoomPhase,
    pub config: MatchConfig,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub base_zone_center: Option<LatLng>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub initial_runner_count: Option<usize>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub started_at: Option<i64>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub head_start_ends_at: Option<i64>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub round_ends_at: Option<i64>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub next_ping_at: Option<i64>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub next_zone_shrink_at: Option<i64>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub next_curfew_shift_at: Option<i64>,
    pub current_zone_radius_meters: f64,
    pub players: HashMap<String, PlayerState>,
    pub pings: Vec<PingSnapshot>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub winner: Option<WinnerSide>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub ended_reason: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub match_duration_seconds: Option<i64>,
    #[serde(default)]
    pub pending_claims: HashMap<String, PendingTagClaim>,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct ClientPlayerView {
    pub id: String,
    pub nickname: String,
    pub role: PlayerRole,
    pub is_host: bool,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub last_position: Option<PlayerPosition>,
    pub is_out_of_bounds_exposed: bool,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub ghost_cloak_active: Option<bool>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub health_details: Option<HealthDetails>,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct ClientPingView {
    pub id: String,
    pub player_id: String,
    pub nickname: String,
    pub lat: f64,
    pub lng: f64,
    pub timestamp: i64,
    pub age_seconds: i64,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct ClientSelfView {
    pub id: String,
    pub nickname: String,
    pub role: PlayerRole,
    pub is_host: bool,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub last_position: Option<PlayerPosition>,
    pub out_of_bounds_since: Option<i64>,
    pub is_out_of_bounds_exposed: bool,
    pub ghost_cloak_active: bool,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub tag_code: Option<String>,
    pub eliminated: bool,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub health_details: Option<HealthDetails>,
    pub items_remaining: ItemsRemaining,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct ClientRoomView {
    pub room_code: String,
    pub phase: RoomPhase,
    pub config: MatchConfig,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub initial_runner_count: Option<usize>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub started_at: Option<i64>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub head_start_ends_at: Option<i64>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub round_ends_at: Option<i64>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub next_ping_at: Option<i64>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub next_zone_shrink_at: Option<i64>,
    pub current_zone_radius_meters: f64,
    #[serde(rename = "self")]
    pub self_view: ClientSelfView,
    pub players: Vec<ClientPlayerView>,
    pub pings: Vec<ClientPingView>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub winner: Option<WinnerSide>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub ended_reason: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub match_duration_seconds: Option<i64>,
    #[serde(default)]
    pub pending_claims: Vec<PendingTagClaim>,
}

#[derive(Debug, Deserialize)]
#[serde(tag = "type", rename_all = "snake_case")]
pub enum ClientMessage {
    Ping {
        ts: Option<f64>,
    },
    Join {
        #[serde(rename = "playerId")]
        player_id: Option<String>,
        nickname: Option<String>,
        role: Option<PlayerRole>,
    },
    UpdateConfig {
        config: Option<MatchConfigPatch>,
    },
    SetRole {
        #[serde(rename = "targetPlayerId")]
        target_player_id: String,
        role: PlayerRole,
    },
    StartMatch,
    LocationUpdate {
        lat: f64,
        lng: f64,
        health: Option<HealthDetails>,
    },
    TagSelf,
    TagByCode {
        #[serde(rename = "tagCode")]
        tag_code: String,
    },
    ClaimTag {
        #[serde(rename = "targetRunnerId")]
        target_runner_id: Option<String>,
        #[serde(rename = "bleVerified")]
        ble_verified: Option<bool>,
    },
    RespondTagClaim {
        #[serde(rename = "claimId")]
        claim_id: String,
        action: String,
    },
    ResolveTagClaim {
        #[serde(rename = "claimId")]
        claim_id: String,
        decision: String,
    },
    HostForceTag {
        #[serde(rename = "targetRunnerId")]
        target_runner_id: String,
    },
    UseItem {
        item: TacticalItemType,
    },
    RadioMessage {
        text: Option<String>,
        #[serde(rename = "audioBase64")]
        audio_base64: Option<String>,
        #[serde(rename = "durationMs")]
        duration_ms: Option<i64>,
    },
    DevReveal {
        passcode: String,
    },
    EndMatch,
    PlayAgain,
}
